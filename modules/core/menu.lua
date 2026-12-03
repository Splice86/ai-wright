-- Menus: a bar, its dropdowns (with submenus), and right-click menus. All one item model.
--
--   { label = "Save", key = "mod+s", action = fn, enabled = false, checked = fn }
--   { separator = true }
--   { label = "Theme", items = { ... } }        -- a submenu
--
-- The bar owns which menu is open; `state.path` owns which submenu is open inside it. Every
-- open dropdown is a capturing layer drawn through `ui:defer`, so a menu opened at the top of
-- the screen paints over the panes drawn after it. Hover crosses a submenu's edge, which is
-- why the router has a hover rule separate from its click rule.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local input = require("modules.core.input")
local scroll = require("modules.core.scroll")

local menu = {}

local function fill(ui, r, color, radius)
  ui.backend.set_color(color)
  ui.backend.rect("fill", r.x, r.y, r.w, r.h, radius or 0)
end

local function stroke(ui, r, color, radius)
  ui.backend.set_color(color)
  ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, radius or 0)
end

local function enabled(entry)
  return entry.separator ~= true and entry.enabled ~= false and (not entry.when or entry.when())
end

--- "mod+shift+s" -> "Ctrl+Shift+S" (or the cmd spelling on macOS).
function menu.pretty_key(binding, mod_key)
  local out = {}
  for part in tostring(binding):gmatch("[^+]+") do
    local name = input.key_name(part)
    if name == "mod" then
      out[#out + 1] = (mod_key == "cmd") and "Cmd" or "Ctrl"
    elseif name == "shift" then
      out[#out + 1] = "Shift"
    elseif name == "alt" then
      out[#out + 1] = (mod_key == "cmd") and "Opt" or "Alt"
    elseif name == "cmd" then
      out[#out + 1] = "Cmd"
    elseif name == "ctrl" then
      out[#out + 1] = "Ctrl"
    elseif name == "esc" then
      out[#out + 1] = "Esc"
    elseif name == "enter" then
      out[#out + 1] = "Enter"
    elseif #name == 1 then
      out[#out + 1] = name:upper()
    else
      out[#out + 1] = name:sub(1, 1):upper() .. name:sub(2)
    end
  end
  return table.concat(out, "+")
end

local function separator_height(ui)
  return math.max(7, math.floor(ui.theme.space.sm + 1))
end

local function menu_width(ui, items)
  local t = ui.theme
  local widest = 0
  local keys = 0
  for _, entry in ipairs(items) do
    if not entry.separator then
      widest = math.max(widest, t.font.body:getWidth(entry.label or ""))
      if entry.key and not entry.items then
        keys = math.max(keys, t.font.small:getWidth(menu.pretty_key(entry.key, ui.mod_key)))
      end
    end
  end
  return math.max(180, widest + keys + t.space.xl * 2 + (keys > 0 and t.space.lg or 0) + t.space.lg)
end

local function menu_height(ui, items)
  local t = ui.theme
  -- Equal breathing room above and below. A dropdown whose last item touches the bottom
  -- border reads as clipped, not as a panel.
  local height = t.space.sm
  for _, entry in ipairs(items) do
    height = height + (entry.separator and separator_height(ui) or t.row)
  end
  return height + t.space.sm
end

local function activate(entry)
  if not enabled(entry) then return false end
  if entry.action then entry.action() end
  return true
end

--- The top of row `index` in a panel starting at `panel_y`. **One formula, two callers.**
---
--- The submenu is anchored to the top of the row that opened it. Both `draw_items` (from the row it is
--- drawing) and `dropdown`'s fallback (from the panel and the separator heights, for the frames where the
--- pointer is over the submenu rather than the row) need that anchor. Two formulas that disagree by a few
--- pixels would make the submenu jitter as the mouse moves along the parent row, so there is only this one.
local function row_top(ui, items, panel_y, index)
  local t = ui.theme
  local y = panel_y + t.space.sm
  for at = 1, index - 1 do
    y = y + ((items[at] and items[at].separator) and separator_height(ui) or t.row)
  end
  return y
end

--- Draw one panel's items. Returns hovered index, hovered row, and the activated entry.
--- `view` (optional) is the visible part of a panel taller than the screen: rows outside it
--- are not drawn and register no zone, and a row cut by its edge is hit only inside it.
local function draw_items(ui, items, panel, state, id_prefix, level, hot_index, view)
  local t = ui.theme
  local y = panel.y + t.space.sm
  local hovered, hovered_row = nil, nil
  local activated = nil

  for index, entry in ipairs(items) do
    if entry.separator then
      local h = separator_height(ui)
      fill(ui, rect.new(panel.x + t.space.sm, y + math.floor(h / 2), panel.w - t.space.sm * 2, 1),
        t.color.line)
      y = y + h
    elseif view and (y + t.row <= view.y or y >= view.y + view.h) then
      y = y + t.row
    else
      local row = rect.new(panel.x, y, panel.w, t.row)
      local zone_id = id_prefix .. ":" .. index
      local on = enabled(entry)
      -- Two different questions, which must not be conflated.
      --
      -- `pointed` is *the pointer is on this row*: it is what decides which submenu belongs on screen, so it must
      -- come from the pointer alone. `hot` is *draw this row highlighted*, which the keyboard also sets (arrow keys
      -- move `hot_index`). With one flag for both, `hot_index` would keep marking the row the keyboard was last on,
      -- two rows would be `hot` at once, and the submenu path would stop following the mouse.
      local pointed = ui:is_hovered(zone_id)
      local hot = pointed or hot_index == index
      if hot then
        -- Inset from the panel border, like the menubar pill. A full-width row fill paints over
        -- the dropdown's rounded left and right border, which reads as the overlay escaping it.
        local highlight = rect.new(row.x + t.space.xs, row.y,
          math.max(0, row.w - t.space.xs * 2), row.h)
        fill(ui, highlight, on and t.color.hover or t.color.panel2, t.radius_sm)
      end
      -- The first row actually under the pointer wins. A keyboard highlight never claims the pointer.
      if pointed and hovered == nil then
        hovered, hovered_row = index, row
      end
      local color = on and (hot and t.color.ink or t.color.ink_dim) or t.color.faint
      if entry.checked and entry.checked() then
        local cx, cy = row.x + t.space.md, row.y + row.h / 2
        ui.backend.set_color(t.color.accent)
        ui.backend.line(cx - 3, cy, cx - 1, cy + 2.5)
        ui.backend.line(cx - 1, cy + 2.5, cx + 3.5, cy - 3)
      end
      text.draw(ui.backend, entry.label or "", row.x + t.space.lg + t.space.sm,
        text.middle(row.y, row.h, t.font.body),
        { font = t.font.body, color = color })
      if entry.key and not entry.items then
        text.draw(ui.backend, menu.pretty_key(entry.key, ui.mod_key),
          row.x, text.middle(row.y, row.h, t.font.small),
          { font = t.font.small, color = t.color.faint, align = "right", width = row.w - t.space.md })
      elseif entry.items then
        local ax = row.x + row.w - t.space.md
        local ay = row.y + row.h / 2
        ui.backend.set_color(on and t.color.mute or t.color.faint)
        ui.backend.line(ax - 2, ay - 3, ax + 2, ay)
        ui.backend.line(ax + 2, ay, ax - 2, ay + 3)
      end
      ui:zone({ id = zone_id, rect = view and rect.intersect(row, view) or row, role = "menuitem", label = entry.label,
        disabled = not on, value = entry.value, cursor = on and "hand" or nil,
        haspopup = entry.items ~= nil or nil })
      if on and ui:clicked(zone_id) then
        if entry.items then
          state.path[level + 1] = index
          for deeper = level + 2, #state.path do state.path[deeper] = nil end
          state.hot_level = level + 1
          state.hot = 1
        else
          activated = entry
        end
      end
      y = y + t.row
    end
  end
  return hovered, hovered_row, activated
end

-- -- the bar -------------------------------------------------------------

--- o: id, rect, items = { { label = "File", items = {...} }, ... }
function menu.bar(ui, o)
  local t = ui.theme
  local id = "menubar:" .. tostring(o.id)
  local state = ui:state(id)
  state.titles = {}
  state.path = state.path or {}

  -- F10 is the key that reaches a menubar without a pointer. It opens the first menu; the
  -- dropdown already owns arrows, Enter and Escape from there.
  ui:shortcut("f10", function()
    state.open = state.open or 1
    state.path = {}
    state.hot = 1
    state.hot_level = 0
  end)

  -- Accelerators exist exactly while their menu does; re-registering updates the closure to
  -- this frame's record, which is what a closure over changing data needs.
  for _, top in ipairs(o.items or {}) do
    for _, entry in ipairs(top.items or {}) do
      if entry.key and not entry.separator and not entry.items then
        ui:shortcut(entry.key, function()
          if not enabled(entry) then return end
          if entry.action then entry.action() end
        end)
      end
    end
  end

  -- Mnemonics: Alt plus the first letter of a title opens it, the way every desktop
  -- menubar works. They exist while the bar does, exactly like the accelerators below.
  for index, top in ipairs(o.items or {}) do
    local letter = (top.label or ""):sub(1, 1):lower()
    if letter:match("[a-z]") then
      ui:shortcut("alt+" .. letter, function()
        state.open = index
        state.path = {}
        state.hot = 1
        state.hot_level = 0
      end)
    end
  end

  local x = o.rect.x
  for index, top in ipairs(o.items or {}) do
    local label = top.label or ""
    local width = t.font.body:getWidth(label) + t.space.md * 2
    local title = rect.new(x, o.rect.y, width, o.rect.h)
    state.titles[index] = title
    local zone_id = id .. ":" .. index
    local hot = ui:is_hovered(zone_id)
    local open = state.open == index
    -- The highlight is a pill *inside* the bar. A full-height fill covers the bar's bottom
    -- hairline, which reads as the menu drawing over its own border.
    local highlight = rect.new(title.x + 2, title.y + 3,
      math.max(0, title.w - 4), math.max(0, title.h - 6))
    if open then
      fill(ui, highlight, t.color.panel2, t.radius_sm)
    elseif hot then
      fill(ui, highlight, t.color.hover, t.radius_sm)
    end
    -- Centred on the label's ink, not on its leading: `line_height` is the face times 1.38, so centring it put
    -- the title 3px high and the bar read as though it carried extra padding underneath. This is the same sum
    -- every other single-line label in the toolkit uses.
    text.draw(ui.backend, label, title.x, text.middle(title.y, title.h, t.font.body), {
      font = t.font.body, color = open and t.color.ink or t.color.ink_dim,
      align = "center", width = title.w,
    })
    ui:zone({ id = zone_id, rect = title, role = "menubaritem", label = label, cursor = "hand",
          haspopup = true })
    if ui:clicked(zone_id) then
      state.open = open and nil or index
      state.path = {}
      state.hot = nil
      state.hot_level = 0
    elseif state.open and hot and state.open ~= index and #state.path == 0 then
      state.open = index
      state.hot = nil
    end
    x = x + width
  end

  if state.open then
    local top = o.items[state.open]
    local spec = {
      id = id, bar_id = id, rect = o.rect, state = state,
      items = top and top.items or {}, title = state.titles[state.open],
      on_switch = function(direction)
        local count = #o.items
        state.open = ((state.open - 1 + direction) % count) + 1
        state.path = {}
        state.hot = nil
      end,
    }
    -- The bar is drawn before the panes; the dropdown must not be under them.
    ui:defer(function() menu.dropdown(ui, spec) end)
  end
  -- The second value is how much of the bar the titles used. A shell that wants to put its
  -- own title on the right (rather than reserve a fixed gutter on the left) measures from it.
  return state.open, x - o.rect.x
end

--- The panel for `items` at (x, y), kept on screen. A menu taller than the window is cut to
--- it and scrolls (by finger, wheel or keyboard). Returns panel, full content height.
local function panel_at(ui, items, x, y)
  local width = math.min(menu_width(ui, items), math.floor(ui.width * 0.9))
  local height = menu_height(ui, items)
  local margin = ui.theme.space.sm
  local panel = rect.new(x, y, width, height)
  if height > ui.height - margin * 2 then
    panel.y, panel.h = margin, math.max(ui.theme.row, ui.height - margin * 2)
  end
  return rect.clamp_inside(panel, ui:root()), height
end

-- The scroll offset of a panel taller than the screen, moved by finger and wheel, and kept
-- so the keyboard's row is visible. `holder[key]` keeps it between frames.
local function panel_offset(ui, holder, key, zone_id, panel, full, hot_top)
  if full <= panel.h then
    holder[key] = nil
    return 0
  end
  local offset = scroll.pan_zone(ui, { id = zone_id, rect = panel, content = full,
    offset = holder[key] or 0, step = ui.theme.row * 2 })
  if hot_top then
    local pad = ui.theme.space.sm
    if hot_top - offset < panel.y + pad then offset = hot_top - panel.y - pad end
    if hot_top + ui.theme.row - offset > panel.y + panel.h - pad then
      offset = hot_top + ui.theme.row - panel.y - panel.h + pad
    end
    offset = math.max(0, math.min(offset, full - panel.h))
  end
  holder[key] = offset
  return offset
end

--- One open dropdown tree, starting at its title. Exposed because a toolbar button needs a
--- menu too: pass `title` (the anchor rect), `items`, and a `state` table with `path`.
--- `names(level)` (internal) gives a level's layer id and row-id prefix; a context menu
--- keeps its own.
local function tree(ui, o, names)
  local t = ui.theme
  local state = o.state
  state.path = state.path or {}
  state.hot_level = state.hot_level or 0
  local active_level = #state.path
  local chosen = nil

  local function close_all()
    state.open = nil
    state.offsets = nil
    state.path = {}
    state.hot = nil
    state.hot_level = 0
  end

  local function open_level(items, x, y, level)
    local panel, full = panel_at(ui, items, x, y)
    local layer_id, prefix = names(level)
    ui:begin_layer({
      id = layer_id,
      rect = panel,
      capture = true,
      modal = true,
      keyboard = true,
      dismiss = function(reason, px, py)
        if reason == "outside" and level == 0 and state.titles then
          for index, title in ipairs(state.titles) do
            if rect.contains(title, px, py) then
              state.open = (state.open == index) and nil or index
              state.path = {}
              state.hot = nil
              state.hot_level = 0
              return
            end
          end
        end
        if level == 0 then
          close_all()
        else
          -- Back to the parent row, as the left arrow does.
          state.hot = state.path[level]
          for deeper = level, #state.path do state.path[deeper] = nil end
          state.hot_level = level - 1
        end
      end,
    })

    ui.backend.set_color(t.color.shadow)
    ui.backend.rect("fill", panel.x + 2, panel.y + 3, panel.w, panel.h, t.radius)
    fill(ui, panel, t.color.panel2, t.radius)
    stroke(ui, panel, t.color.line_strong, t.radius)

    local hot_index = (state.hot_level == level) and state.hot or nil
    -- Taller than the window: the panel scrolls, and only its visible rows are hit.
    state.offsets = state.offsets or {}
    local keyed = state.keyed_hot ~= nil and state.keyed_hot == tostring(level) .. ":" .. tostring(hot_index)
    local offset = panel_offset(ui, state.offsets, level, prefix .. ":panel", panel, full,
      (hot_index and keyed) and row_top(ui, items, panel.y, hot_index) or nil)
    local content = panel
    local view = nil
    if full > panel.h then
      content = rect.new(panel.x, panel.y - offset, panel.w, full)
      view = rect.inset(panel, 0, 1)
      ui.backend.push_clip(panel.x, panel.y, panel.w, panel.h)
    end
    local hovered, hovered_row, activated = draw_items(
      ui, items, content, state, prefix, level, hot_index, view)
    if view then ui.backend.pop_clip() end

    -- Keyboard belongs to the deepest open level only.
    if level == active_level and not activated then
      local index = 1
      while index <= #ui.pending_keys do
        local event = ui.pending_keys[index]
        local key = event.key
        local used = false
        if key == "down" or key == "up" then
          local step = key == "down" and 1 or -1
          local at = state.hot or (step > 0 and 0 or #items + 1)
          for _ = 1, #items do
            at = ((at - 1 + step) % #items) + 1
            if not items[at].separator and enabled(items[at]) then break end
          end
          state.hot = at
          state.hot_level = level
          state.keyed_hot = tostring(level) .. ":" .. tostring(at)
          used = true
        elseif key == "right" then
          local entry = state.hot and items[state.hot]
          if entry and entry.items then
            state.path[level + 1] = state.hot
            for deeper = level + 2, #state.path do state.path[deeper] = nil end
            state.hot_level = level + 1
            state.hot = 1
          elseif o.on_switch then
            o.on_switch(1)
          end
          used = true
        elseif key == "left" then
          if level > 0 then
            state.hot = state.path[level]
            for deeper = level, #state.path do state.path[deeper] = nil end
            state.hot_level = level - 1
          elseif o.on_switch then
            o.on_switch(-1)
          end
          used = true
        elseif key == "enter" then
          local entry = state.hot and items[state.hot]
          if entry and entry.items then
            state.path[level + 1] = state.hot
            state.hot_level = level + 1
            state.hot = 1
          elseif entry and enabled(entry) then
            chosen = entry
            activate(entry)
            close_all()
          end
          used = true
        end
        if used then
          table.remove(ui.pending_keys, index)
        else
          index = index + 1
        end
      end
    end

    if activated then
      chosen = activated
      activate(activated)
      close_all()
      ui:end_layer()
      return
    end

    if hovered then
      state.hot = hovered
      state.hot_level = level
      local entry = items[hovered]
      if entry.items then
        state.path[level + 1] = hovered
        for deeper = level + 2, #state.path do state.path[deeper] = nil end
        open_level(entry.items, panel.x + panel.w - 4, row_top(ui, items, content.y, hovered), level + 1)
      else
        for deeper = level + 1, #state.path do state.path[deeper] = nil end
      end
    elseif state.path[level + 1] then
      local entry = items[state.path[level + 1]]
      if entry and entry.items then
        open_level(entry.items, panel.x + panel.w - 4,
          row_top(ui, items, content.y, state.path[level + 1]), level + 1)
      end
    end

    ui:end_layer()
  end

  open_level(o.items, o.title.x, o.title.y + o.title.h, 0)
  return chosen
end

function menu.dropdown(ui, o)
  return tree(ui, o, function(level)
    return o.id .. ":dropdown:" .. level, o.id .. ":" .. tostring(o.state.open or 0) .. ":" .. level
  end)
end

-- -- context menus -------------------------------------------------------

--- Open a right-click menu at a point. Drawn by `menu.context` until it closes. An item with
--- `items` opens a submenu, exactly as in a menubar dropdown.
function menu.open_context(ui, id, x, y, items)
  local state = ui:state("context:" .. tostring(id))
  state.open = { x = x, y = y, items = items }
  state.path = {}
  state.hot = nil
  state.hot_level = 0
  state.keyed_hot = nil
  state.offsets = nil
  return state
end

function menu.close_context(ui, id)
  local state = ui:state("context:" .. tostring(id))
  state.open = nil
  state.path = {}
  state.hot = nil
  state.hot_level = 0
end

function menu.context_open(ui, id)
  return ui:state("context:" .. tostring(id)).open ~= nil
end

--- Draw the open context menu for `id`. Returns the chosen entry when one is activated.
--- Its layer is `context:<id>` and its rows `context:<id>:<n>`; a submenu at depth `d` is
--- the layer `context:<id>:<d>` with rows `context:<id>:<d>:<n>`.
function menu.context(ui, id)
  local state = ui:state("context:" .. tostring(id))
  local open = state.open
  if not open then return nil end
  local base = "context:" .. tostring(id)
  return tree(ui, { state = state, items = open.items, title = rect.new(open.x, open.y, 0, 0) },
    function(level)
      local name = level == 0 and base or (base .. ":" .. level)
      return name, name
    end)
end

return menu
