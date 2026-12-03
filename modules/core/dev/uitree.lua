-- The program's interface as the agent reads it: every control of the last drawn frame, as data.
--
-- Behind `program_ui` and `program_act`. It is a view over what the toolkit already knows (the zones
-- a frame registered and `inspect.semantics`): ids, roles, labels, values, rects, focus, hover,
-- the accessibility actions, and the layers (menus, dialogs) with the one on top. Nothing here
-- reads pixels, and nothing here changes the Ui.
--
--   local tree = UiTree.describe(ui, { id = "settings", depth = 2, roles = { "button", "checkbox" } })
--   local node, why = UiTree.find(ui, "label=Save")     -- why lists close matches
--   local before = UiTree.values(ui)  ...  UiTree.diff(before, UiTree.values(ui))
--
-- Output is compact because it goes into a model's context: empty and false fields are left out,
-- a rect is `[x, y, w, h]` in window pixels (the screenshot's pixels), a checkbox or switch says
-- `checked`, a row, tab or radio says `selected`, and a secret (password) field never has a value.
-- Children nest under the group they belong to (a tab under its tablist, a row under its list:
-- `focus_target`); a layer's controls sit under that layer in `layers`.
local automation = require("modules.core.automation")
local inspect = require("modules.core.inspect")

local UiTree = {}

--- The zones and layers of the last frame that was drawn to the end. Between frames that is
--- `ui.zones`; inside a frame (a program that begins its frame in `love.update`, before the dev
--- layer's update) it is the previous frame's.
function UiTree.frame_of(ui)
  if ui.in_frame then return ui.prev_zones or {}, ui.prev_layers or {}, ui.frame - 1 end
  return ui.zones or {}, ui.layers or {}, ui.frame
end

--- The semantic nodes of the last drawn frame (`inspect.semantics` over `frame_of`).
function UiTree.semantics(ui)
  local zones = UiTree.frame_of(ui)
  return inspect.semantics(ui, zones)
end

local CHECKED = { checkbox = true, switch = true }
local SELECTABLE = { row = true, tab = true, radio = true, treeitem = true, option = true }

local function round(n) return math.floor((n or 0) + 0.5) end

local function primitive(value)
  local kind = type(value)
  if kind == "string" then
    if #value > 160 then return value:sub(1, 157) .. "..." end
    return value
  end
  if kind == "number" or kind == "boolean" then return value end
  return nil
end

-- Every node with a role, in draw order, deduplicated by id (the first registration wins), with
-- the zone it came from, its layer and its parent id.
local function collect(ui)
  local zones, layers, frame = UiTree.frame_of(ui)
  local semantic = inspect.semantics(ui, zones)
  local layer_of = {}
  for _, layer in ipairs(layers) do
    for _, zone in ipairs(layer.zones or {}) do layer_of[zone] = layer.id end
  end
  local nodes, by_id = {}, {}
  local index = 0
  for _, zone in ipairs(zones) do
    if zone.role then
      index = index + 1
      local sem = semantic[index]
      if sem and by_id[zone.id] == nil then
        local node = { zone = zone, sem = sem, id = zone.id, role = zone.role, layer = layer_of[zone] }
        if zone.focus_target ~= nil and by_id[zone.focus_target] then node.parent = zone.focus_target end
        nodes[#nodes + 1] = node
        by_id[zone.id] = node
      end
    end
  end
  return nodes, by_id, layers, frame
end

-- A node's state, compact: the fields an agent reads and a diff compares.
local function state_of(ui, node)
  local zone, sem = node.zone, node.sem
  local out = { id = zone.id, role = zone.role }
  if zone.label ~= nil and tostring(zone.label) ~= tostring(zone.id) then out.label = tostring(zone.label) end
  local value = nil
  if not zone.secret then value = primitive(zone.value) end
  if CHECKED[zone.role] and type(value) == "boolean" then
    out.checked = value
  elseif SELECTABLE[zone.role] and type(value) == "boolean" then
    out.selected = value or nil
  elseif value ~= nil then
    out.value = value
  end
  if zone.selected then out.selected = true end
  if zone.secret then out.secret = true end
  if zone.disabled then out.disabled = true end
  if zone.readonly then out.readonly = true end
  if zone.id == ui.focus then out.focused = true end
  if zone.id == ui.hover_id then out.hovered = true end
  if zone.haspopup then out.haspopup = true end
  local r = zone.rect
  out.rect = { round(r.x), round(r.y), round(r.w), round(r.h) }
  local actions = {}
  for _, name in ipairs(sem.actions or {}) do
    if name ~= "focus" then actions[#actions + 1] = name end
  end
  if #actions > 0 then out.actions = actions end
  return out
end

local function on_screen(ui, rect)
  if not rect or rect.w <= 0 or rect.h <= 0 then return false end
  return rect.x < ui.width and rect.y < ui.height and rect.x + rect.w > 0 and rect.y + rect.h > 0
end

local function role_set(roles)
  if roles == nil then return nil end
  local set = {}
  if type(roles) == "string" then
    for role in roles:gmatch("[^,%s]+") do set[role] = true end
  else
    for _, role in ipairs(roles) do set[tostring(role)] = true end
  end
  return next(set) and set or nil
end

--- The interface as data. opts:
---   id            only this control and what is under it
---   depth         how many levels of children (default 6; 1 = no children)
---   visible_only  leave out controls with no area or off the window (default true)
---   roles         only these roles (a list, or "button,checkbox"); others are skipped and their
---                 children lifted to where they were
---   max_nodes     the most nodes returned (default 400); past it `truncated` counts the rest
--- Returns { frame, screen = { w, h }, scale, focus?, hover?, top_layer?, modal?, layers = [...],
--- nodes = [...], count, truncated? }, or nil and why (an `id` that is not on screen).
function UiTree.describe(ui, opts)
  opts = opts or {}
  local nodes, by_id, layers, frame = collect(ui)
  local visible_only = opts.visible_only ~= false
  local roles = role_set(opts.roles)
  local depth_limit = math.max(1, tonumber(opts.depth) or 6)
  local max_nodes = math.max(1, tonumber(opts.max_nodes) or 400)
  local children = {}
  for _, node in ipairs(nodes) do
    if node.parent then
      local list = children[node.parent] or {}
      list[#list + 1] = node
      children[node.parent] = list
    end
  end
  local count, dropped = 0, 0
  local function emit(node, depth, out, force)
    if visible_only and not force and not on_screen(ui, node.zone.rect) then return end
    local keep = roles == nil or roles[node.role]
    local target = out
    local record
    if keep then
      if count >= max_nodes then dropped = dropped + 1 return end
      count = count + 1
      record = state_of(ui, node)
      out[#out + 1] = record
    end
    local kids = children[node.id]
    if kids and (depth < depth_limit or not keep) then
      if keep then
        record.children = {}
        target = record.children
      end
      for _, kid in ipairs(kids) do emit(kid, keep and depth + 1 or depth, target) end
      if record and #record.children == 0 then record.children = nil end
    elseif kids and keep then
      record.more = #kids
    end
  end

  local result = {
    frame = frame, screen = { w = ui.width, h = ui.height }, scale = ui.scale,
    focus = ui.focus, hover = ui.hover_id,
  }
  if opts.id ~= nil then
    local root = by_id[opts.id]
    if not root then
      local found, why = UiTree.find(ui, opts.id)
      root = found and by_id[found.id]
      if not root then return nil, why end
    end
    result.nodes = {}
    emit(root, 1, result.nodes, true)          -- the caller named it: shown even if scrolled out
    if result.nodes[1] and result.nodes[1].id == root.id and root.layer ~= nil then
      result.nodes[1].layer = root.layer
    end
  else
    -- The base layer, then each layer bottom to top with its own controls.
    local base, by_layer = {}, {}
    for _, node in ipairs(nodes) do
      if not node.parent then
        if node.layer == nil then
          emit(node, 1, base)
        else
          by_layer[node.layer] = by_layer[node.layer] or {}
          emit(node, 1, by_layer[node.layer])
        end
      end
    end
    result.nodes = base
    result.layers = {}
    for _, layer in ipairs(layers) do
      local entry = { id = layer.id }
      if layer.modal then entry.modal = true end
      if layer.capture then entry.capture = true end
      if by_layer[layer.id] and #by_layer[layer.id] > 0 then entry.nodes = by_layer[layer.id] end
      result.layers[#result.layers + 1] = entry
    end
    if #result.layers == 0 then result.layers = nil end
  end
  local top = layers[#layers]
  if top then result.top_layer = top.id end
  for index = #layers, 1, -1 do
    if layers[index].capture then result.modal = layers[index].id break end
  end
  result.count = count
  if dropped > 0 then result.truncated = dropped end
  return result
end

--- Every control's state by id (all of them, on screen or not): what `diff` compares.
function UiTree.values(ui)
  local nodes = collect(ui)
  local out = {}
  for _, node in ipairs(nodes) do
    local state = state_of(ui, node)
    out[node.id] = { value = state.value, checked = state.checked, selected = state.selected or false,
      disabled = state.disabled or false, label = state.label, layer = node.layer }
  end
  return { nodes = out, focus = ui.focus }
end

--- What changed between two `values`: { changed = [{ id, field, from, to }], appeared = [ids],
--- gone = [ids], focus = { from, to }? }. Lists are capped at `limit` (default 30) with a count.
function UiTree.diff(before, after, limit)
  limit = limit or 30
  local changed, appeared, gone = {}, {}, {}
  local counts = { changed = 0, appeared = 0, gone = 0 }
  local function add(list, kind, item)
    counts[kind] = counts[kind] + 1
    if #list < limit then list[#list + 1] = item end
  end
  local ids = {}
  for id in pairs(after.nodes) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
  for _, id in ipairs(ids) do
    local now, was = after.nodes[id], before.nodes[id]
    if not was then
      add(appeared, "appeared", id)
    else
      for _, field in ipairs({ "value", "checked", "selected", "disabled", "label" }) do
        if now[field] ~= was[field] then add(changed, "changed", { id = id, field = field, from = was[field], to = now[field] }) end
      end
    end
  end
  local old = {}
  for id in pairs(before.nodes) do if not after.nodes[id] then old[#old + 1] = id end end
  table.sort(old, function(a, b) return tostring(a) < tostring(b) end)
  for _, id in ipairs(old) do add(gone, "gone", id) end
  local out = { changed = changed }
  if #appeared > 0 then out.appeared = appeared end
  if #gone > 0 then out.gone = gone end
  if counts.changed > #changed then out.changed_count = counts.changed end
  if counts.appeared > #appeared then out.appeared_count = counts.appeared end
  if counts.gone > #gone then out.gone_count = counts.gone end
  if before.focus ~= after.focus then out.focus = { from = before.focus, to = after.focus } end
  return out
end

-- Edit distance with swaps, capped: enough to say `svae` is close to `save`.
local function distance(a, b)
  if math.abs(#a - #b) > 3 then return 99 end
  local rows = { [0] = {} }
  for j = 0, #b do rows[0][j] = j end
  for i = 1, #a do
    rows[i] = { [0] = i }
    for j = 1, #b do
      local cost = a:sub(i, i) == b:sub(j, j) and 0 or 1
      local d = math.min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + cost)
      -- two letters swapped ("svae") is one slip, not two
      if i > 1 and j > 1 and a:sub(i, i) == b:sub(j - 1, j - 1) and a:sub(i - 1, i - 1) == b:sub(j, j) then
        d = math.min(d, rows[i - 2][j - 2] + 1)
      end
      rows[i][j] = d
    end
  end
  return rows[#a][#b]
end

--- Controls whose id or label is close to `needle`: "id (label)" strings, best first.
function UiTree.close_matches(nodes, needle, limit)
  needle = tostring(needle):lower():gsub("^#", ""):gsub("^[%w_]+=", "")
  local scored = {}
  for _, node in ipairs(nodes) do
    local best = 99
    for _, text in ipairs({ tostring(node.id), node.label and tostring(node.label) or nil }) do
      local lower = text:lower()
      local score
      if lower == needle then score = 0
      elseif needle ~= "" and (lower:find(needle, 1, true) or needle:find(lower, 1, true)) then score = 1
      else
        local d = distance(lower, needle)
        if d <= math.max(1, math.floor(#needle / 3)) then score = 1 + d end
      end
      if score and score < best then best = score end
    end
    if best < 99 then scored[#scored + 1] = { node = node, score = best } end
  end
  table.sort(scored, function(a, b)
    if a.score ~= b.score then return a.score < b.score end
    return tostring(a.node.id) < tostring(b.node.id)
  end)
  local out = {}
  for index = 1, math.min(limit or 6, #scored) do
    local node = scored[index].node
    out[#out + 1] = node.label and (tostring(node.id) .. " (" .. tostring(node.label) .. ")") or tostring(node.id)
  end
  return out
end

--- One control by a target: an exact id; or a selector `automation.find_in` reads ("#id",
--- "role=button", "label=Save", "text=Sav", a plain label, or { role =, label = }); later layers win
--- a label tie, as the top one is what a person sees. Returns the semantic node (id, role, label,
--- value, rect, ...), or nil and a sentence listing close matches.
function UiTree.find(ui, target)
  local nodes = UiTree.semantics(ui)
  if target == nil then return nil, "no target given" end
  for index = #nodes, 1, -1 do
    if nodes[index].id == target then return nodes[index] end
  end
  local reversed = {}
  for index = #nodes, 1, -1 do reversed[#reversed + 1] = nodes[index] end
  local ok, found = pcall(automation.find_in, reversed, target)
  if ok and found then return found end
  local shown = type(target) == "table" and (target.label or target.id or target.role or "that selector") or target
  local close = UiTree.close_matches(nodes, shown)
  local why = "no control matches " .. tostring(shown)
  if #close > 0 then
    why = why .. ". Close matches: " .. table.concat(close, ", ")
  else
    why = why .. ". On screen: " .. automation.candidates(nodes, 15)
  end
  return nil, why .. ". Read program_ui for every id."
end

return UiTree
