-- Automation: the library's own hands.
--
-- This is the AI-first half of the toolkit. A caller does not need to know a widget's pixel
-- position; it reads the semantics tree, names an element by id, role or label, and the bot
-- turns that into the same events a person would produce. Every action steps whole frames, so
-- the state after an action is the state after a person waited one vsync.
--
--   local bot = automation.new({ ui = ui, build = draw_frame })
--   bot:click("label=Save")
--   bot:type("hello")
--   bot:check("id=name", { value = "hello" })
--   bot:shot("/tmp/after.png")
--
-- Screenshots are real screenshots: `bot:shot` asks the backend, then pumps frames until the
-- host says the file is written. Under the stub backend it completes immediately.
--
-- When the bot is resumed from inside a coroutine (the gallery's `--drive` mode does this),
-- `step` yields after each drawn frame. That is what lets a capture callback -- which fires
-- between frames -- actually run before the next action.

local fileio = require("modules.core.fileio")
local inspect = require("modules.core.inspect")

local automation = {}

local Bot = {}
Bot.__index = Bot

function automation.new(opts)
  assert(opts and opts.ui, "automation.new needs a ui")
  assert(type(opts.build) == "function", "automation.new needs a build function")
  return setmetatable({
    ui = opts.ui,
    build = opts.build,
    dt = opts.dt or 1 / 60,
    frame = 0,
    co = opts.coroutine or nil,
    shots = {},
    trace = {},
  }, Bot)
end

--- Queue an event as agent input. The control layer uses the source to decide whether a
--- locked window accepts it; a person's events have no source.
function Bot:queue(event)
  event.source = event.source or "agent"
  self.ui:queue_event(event)
end

function Bot:record(action, detail)
  local entry = { action = action, frame = self.frame }
  if detail then
    for key, value in pairs(detail) do entry[key] = value end
  end
  self.trace[#self.trace + 1] = entry
  return entry
end

--- Draw `count` frames. With a coroutine, yield after each one.
function Bot:step(count)
  for _ = 1, count or 1 do
    self.ui:begin_frame(self.dt)
    self.build(self.ui)
    self.ui:end_frame()
    self.frame = self.frame + 1
    if self.co then coroutine.yield("frame") end
  end
  return self
end

function Bot:ensure()
  if self.frame == 0 then self:step(1) end
  return self
end

--- The current frame's semantics, not the previous frame's.
function Bot:nodes()
  self:ensure()
  return inspect.semantics(self.ui, self.ui.zones)
end

--- A compact, JSON-ready map of the interface for an agent to reason about.
function Bot:describe()
  self:ensure()
  return {
    frame = self.frame,
    focus = self.ui.focus,
    width = self.ui.width,
    height = self.ui.height,
    nodes = self:nodes(),
  }
end

local function node_has_text(node, needle)
  local value = tostring(node.label or "")
  if value:find(needle, 1, true) then return true end
  return tostring(node.value or ""):find(needle, 1, true) ~= nil
end

local function node_matches(node, selector)
  if type(selector) == "table" then
    for key, value in pairs(selector) do
      if key == "text" then
        if not node_has_text(node, value) then return false end
      elseif node[key] ~= value then
        return false
      end
    end
    return true
  end
  selector = tostring(selector)
  if selector:sub(1, 1) == "#" then return node.id == selector:sub(2) end
  local key, value = selector:match("^([%w_]+)=(.*)$")
  if key then
    if key == "text" then return node_has_text(node, value) end
    return node[key] == value
  end
  return node.id == selector
end

--- Find one element in a list of semantic nodes. Selectors:
---   "id", "#id", "role=button", "label=Save", "text=Save", { role = "button" }
--- A plain string is tried as an id, then an exact label, then a label substring.
--- Shared by `Bot` (its own window) and `remote` (another process's window): one selector language.
function automation.find_in(nodes, selector)
  for _, node in ipairs(nodes) do
    if node_matches(node, selector) then return node end
  end
  if type(selector) == "string" and not selector:find("=", 1, true) then
    for _, node in ipairs(nodes) do
      if node.label == selector then return node end
    end
    local needle = selector:lower()
    for _, node in ipairs(nodes) do
      if node.label and node.label:lower():find(needle, 1, true) then return node end
    end
  end
  return nil
end

function Bot:find(selector)
  return automation.find_in(self:nodes(), selector)
end

--- A short list of what *is* there, for the sentence that says what was not. An agent that asked for
--- `#sav` should be told `save` exists, not left to dump the whole tree.
function automation.candidates(nodes, limit)
  local out = {}
  for _, node in ipairs(nodes) do
    if node.id ~= nil and #out < (limit or 12) then
      out[#out + 1] = node.label and (node.id .. " (" .. node.label .. ")") or tostring(node.id)
    end
  end
  return table.concat(out, ", ")
end

function Bot:require(selector)
  local node = self:find(selector)
  if not node then
    error("automation: no element matches " .. tostring(selector) .. "; there is: "
      .. automation.candidates(self:nodes()), 2)
  end
  return node
end

local function center(node)
  return node.rect.x + node.rect.w / 2, node.rect.y + node.rect.h / 2
end

function Bot:point(x, y)
  self:queue({ type = "pointer_move", x = x, y = y })
  return self
end

function Bot:click(selector, opts)
  opts = opts or {}
  -- A step without `mods` holds none: the previous step's modifiers are not still down.
  local mods = opts.mods or {}
  local node = self:require(selector)
  local x, y = center(node)
  self:record("click", { target = node.id, label = node.label, x = x, y = y })
  self:queue({ type = "pointer_move", x = x, y = y, mods = mods })
  self:queue({ type = "pointer_down", x = x, y = y, button = opts.button or 1,
    mods = mods })
  self:step(1)
  self:queue({ type = "pointer_up", x = x, y = y, button = opts.button or 1,
    mods = mods })
  self:step(1)
  -- One settle frame: a widget updates its local value while drawing, so the zones that
  -- carry the new value are the ones registered on the frame after the click.
  self:step(1)
  return self
end

function Bot:click_at(x, y, opts)
  opts = opts or {}
  local mods = opts.mods or {}
  local button = opts.button or 1
  self:record("click_at", { x = x, y = y, button = button ~= 1 and button or nil })
  self:queue({ type = "pointer_move", x = x, y = y, mods = mods })
  self:queue({ type = "pointer_down", x = x, y = y, button = button, mods = mods })
  self:step(1)
  self:queue({ type = "pointer_up", x = x, y = y, button = button, mods = mods })
  self:step(1)
  self:step(1)
  return self
end

--- Tap a control with a touch, not a mouse. Two frames: down, then up. `selector` may also
--- be an {x=, y=} point (the world, a canvas).
function Bot:tap(selector)
  local x, y, target
  if type(selector) == "table" and selector.x then
    x, y = selector.x, selector.y
  else
    local node = self:require(selector)
    x, y = center(node)
    target = node.id
  end
  self:record("tap", { target = target, x = x, y = y })
  self:queue({ type = "touch_down", id = 1, x = x, y = y, touch = true, mods = {} })
  self:step(1)
  self:queue({ type = "touch_up", id = 1, x = x, y = y, touch = true })
  self:step(2)
  return self
end

-- A selector or an {x=, y=} point, as a point (the node's centre) and a name for the trace.
local function point_of(self, target)
  if type(target) == "table" and target.x then return target.x, target.y, nil end
  local node = self:require(target)
  local x, y = center(node)
  return x, y, node.id
end

--- Press a finger on `target` (a selector or {x=, y=}), slide it to `to` over `opts.steps`
--- frames (default 4), lift. A finger drags a slider, pans a list, carries a window.
--- opts: steps, hold (seconds to wait before moving), finger (touch id, default 1).
function Bot:touch_drag(target, to, opts)
  opts = opts or {}
  local x1, y1, from_id = point_of(self, target)
  local x2, y2, to_id = point_of(self, to)
  local steps = math.max(1, opts.steps or 4)
  local finger = opts.finger or 1
  self:record("touch_drag", { from = from_id, to = to_id, x = x1, y = y1, to_x = x2, to_y = y2 })
  self:queue({ type = "touch_down", id = finger, x = x1, y = y1, touch = true, mods = {} })
  self:step(1)
  if opts.hold then self:step(math.max(1, math.ceil(opts.hold / self.dt))) end
  for index = 1, steps do
    local f = index / steps
    self:queue({ type = "touch_move", id = finger, x = x1 + (x2 - x1) * f, y = y1 + (y2 - y1) * f,
      touch = true })
    self:step(1)
  end
  self:queue({ type = "touch_up", id = finger, x = x2, y = y2, touch = true })
  self:step(2)
  return self
end

--- A quick flick: from `target` by (dx, dy) pixels in `opts.frames` frames (default 3), then
--- lifted while still moving, so a scroll view coasts.
function Bot:swipe(target, dx, dy, opts)
  opts = opts or {}
  local x, y, id = point_of(self, target)
  local frames = math.max(1, opts.frames or 3)
  self:record("swipe", { target = id, x = x, y = y, dx = dx, dy = dy })
  self:queue({ type = "touch_down", id = 1, x = x, y = y, touch = true, mods = {} })
  self:step(1)
  for index = 1, frames do
    self:queue({ type = "touch_move", id = 1, x = x + dx * index / frames, y = y + dy * index / frames,
      touch = true })
    if index < frames then self:step(1) end
  end
  self:queue({ type = "touch_up", id = 1, x = x + dx, y = y + dy, touch = true })
  self:step(2)
  return self
end

--- Hold a finger still on `target` for `seconds` (default 0.8: past the 0.55 s hold), then
--- lift. On a zone with a context action it is a right click; elsewhere `ui:held(id)`.
function Bot:long_press(target, seconds)
  local x, y, id = point_of(self, target)
  seconds = seconds or 0.8
  self:record("long_press", { target = id, x = x, y = y, seconds = seconds })
  self:queue({ type = "touch_down", id = 1, x = x, y = y, touch = true, mods = {} })
  self:step(math.max(2, math.ceil(seconds / self.dt)))
  self:queue({ type = "touch_up", id = 1, x = x, y = y, touch = true })
  self:step(2)
  return self
end

--- Two fingers about `target` (a selector or {x=, y=}), `from` pixels apart, moved to `to`
--- pixels apart over `opts.steps` frames (default 6), horizontally. to > from zooms in.
--- opts.dx, opts.dy also move the pair's centre (a two-finger pan).
function Bot:pinch(target, from, to, opts)
  opts = opts or {}
  local x, y, id = point_of(self, target)
  local steps = math.max(1, opts.steps or 6)
  local mx, my = opts.dx or 0, opts.dy or 0
  self:record("pinch", { target = id, x = x, y = y, from = from, to = to })
  self:queue({ type = "touch_down", id = 1, x = x - from / 2, y = y, touch = true, mods = {} })
  self:queue({ type = "touch_down", id = 2, x = x + from / 2, y = y, touch = true, mods = {} })
  self:step(1)
  local ax, bx, cy = x - from / 2, x + from / 2, y
  for index = 1, steps do
    local f = index / steps
    local half = (from + (to - from) * f) / 2
    local cx = x + mx * f
    cy = y + my * f
    ax, bx = cx - half, cx + half
    self:queue({ type = "touch_move", id = 1, x = ax, y = cy, touch = true })
    self:queue({ type = "touch_move", id = 2, x = bx, y = cy, touch = true })
    self:step(1)
  end
  self:queue({ type = "touch_up", id = 2, x = bx, y = cy, touch = true })
  self:queue({ type = "touch_up", id = 1, x = ax, y = cy, touch = true })
  self:step(2)
  return self
end

--- Two fingers `distance` px apart about `target`, turned by `radians` (clockwise on
--- screen is positive) over `opts.steps` frames (default 6). opts.scale also spreads them.
function Bot:rotate(target, radians, opts)
  opts = opts or {}
  local x, y, id = point_of(self, target)
  local steps = math.max(1, opts.steps or 6)
  local distance = opts.distance or 120
  local scale = opts.scale or 1
  self:record("rotate", { target = id, x = x, y = y, radians = radians })
  local function place(angle, spread)
    local cx, cy = math.cos(angle) * spread / 2, math.sin(angle) * spread / 2
    return x - cx, y - cy, x + cx, y + cy
  end
  local ax, ay, bx, by = place(0, distance)
  self:queue({ type = "touch_down", id = 1, x = ax, y = ay, touch = true, mods = {} })
  self:queue({ type = "touch_down", id = 2, x = bx, y = by, touch = true, mods = {} })
  self:step(1)
  for index = 1, steps do
    local f = index / steps
    ax, ay, bx, by = place(radians * f, distance * (1 + (scale - 1) * f))
    self:queue({ type = "touch_move", id = 1, x = ax, y = ay, touch = true })
    self:queue({ type = "touch_move", id = 2, x = bx, y = by, touch = true })
    self:step(1)
  end
  self:queue({ type = "touch_up", id = 2, x = bx, y = by, touch = true })
  self:queue({ type = "touch_up", id = 1, x = ax, y = ay, touch = true })
  self:step(2)
  return self
end

function Bot:move(x, y)
  self:point(x, y)
  self:step(1)
  return self
end

function Bot:type(text)
  self:record("type", { text = text })
  self:queue({ type = "text", text = tostring(text) })
  self:step(1)
  self:step(1)
  return self
end

local function parse_key(key, mods)
  if type(key) ~= "string" then
    local spec = key
    return spec.key, spec
  end
  if key:find("+", 1, true) then
    local set = {}
    local last = nil
    for part in key:gmatch("[^+]+") do
      local name = part:lower()
      if name == "ctrl" or name == "alt" or name == "shift" or name == "cmd"
        or name == "mod" then
        set[name] = true
      else
        last = name
      end
    end
    return last, set
  end
  return key, mods or {}
end

automation.parse_key = parse_key

function Bot:key(key, mods)
  local name, set = parse_key(key, mods)
  self:record("key", { key = name, mods = set })
  self:queue({ type = "key", key = name, mods = set })
  self:step(1)
  self:step(1)
  return self
end

function Bot:scroll(dy, target)
  local x, y
  if target then
    local node = self:require(target)
    x, y = center(node)
  else
    x, y = self.ui.pointer.x, self.ui.pointer.y
  end
  self:record("scroll", { dy = dy, x = x, y = y })
  self:queue({ type = "wheel", x = x, y = y, dx = 0, dy = dy })
  self:step(1)
  return self
end

--- Drop files from outside the window on `selector` (a zone with `accepts_files = true`, or an {x=, y=}
--- point), at its centre, in one frame: as a person dropping a selection from a file manager. `paths` is a
--- list of path strings, or of `{ path =, directory = true }` for a directory.
function Bot:drop_files(selector, paths)
  local x, y, target = point_of(self, selector)
  local files = {}
  for _, entry in ipairs(paths) do
    local path, directory = entry, false
    if type(entry) == "table" then path, directory = entry.path, entry.directory == true end
    files[#files + 1] = path
    self:queue({ type = "file_drop", path = path, directory = directory, x = x, y = y })
  end
  self:record("drop_files", { target = target, x = x, y = y, paths = files })
  self:step(1)
  -- One settle frame, as for a click: the zones that show the result are the next frame's.
  self:step(1)
  return self
end

--- Press on `from`, move to `to`, release. Both may be selectors or {x=, y=} points.
--- opts: button (1 left, 2 right, 3 middle; default 1), mods.
function Bot:drag(from, to, opts)
  opts = opts or {}
  -- A step without `mods` holds none: the previous step's modifiers are not still down.
  local button, mods = opts.button or 1, opts.mods or {}
  local from_x, from_y, to_x, to_y
  if type(from) == "table" and from.x then
    from_x, from_y = from.x, from.y
  else
    local node = self:require(from)
    from_x, from_y = center(node)
    from = node.id
  end
  if type(to) == "table" and to.x then
    to_x, to_y = to.x, to.y
  else
    local node = self:require(to)
    to_x, to_y = center(node)
    to = node.id
  end
  self:record("drag", { from = from, to = to, x = from_x, y = from_y, to_x = to_x, to_y = to_y,
    button = button ~= 1 and button or nil })
  self:queue({ type = "pointer_move", x = from_x, y = from_y, mods = mods })
  self:queue({ type = "pointer_down", x = from_x, y = from_y, button = button, mods = mods })
  self:step(1)
  self:queue({ type = "pointer_move", x = to_x, y = to_y, mods = mods })
  self:step(1)
  self:queue({ type = "pointer_up", x = to_x, y = to_y, button = button, mods = mods })
  self:step(1)
  self:step(1)
  return self
end

--- Perform an accessibility action (press, set_value, increment, decrement, focus).
function Bot:action(selector, action, value)
  local node = self:require(selector)
  local ok = self.ui:action(node.id, action, value)
  self:record("action", { target = node.id, verb = action, value = value, ok = ok })
  -- Two frames: one to deliver the queued event, one so the zones carry the result.
  self:step(2)
  return ok
end

function Bot:focus(selector)
  local node = self:require(selector)
  self.ui:focus_on(node.id)
  self:record("focus", { target = node.id })
  self:step(1)
  return self
end

function Bot:wait(seconds)
  local frames = math.max(1, math.ceil((seconds or 0) / self.dt))
  self:record("wait", { seconds = seconds, frames = frames })
  self:step(frames)
  return self
end

--- Step until `predicate(bot)` is true. Returns true, or false after `max` frames.
function Bot:until_true(predicate, opts)
  opts = opts or {}
  local max = opts.max or 600
  for _ = 1, max do
    if predicate(self) then return true end
    self:step(1)
  end
  return predicate(self)
end

-- Operators a field's expectation may be instead of a plain value: `{ contains = "19." }`.
local OPERATORS = {
  contains = function(actual, operand)
    if type(operand) ~= "string" then
      return false, "contains needs text, got " .. type(operand)
    end
    if type(actual) ~= "string" then
      return false, string.format("expected text containing %q, got %s %s", operand, type(actual), tostring(actual))
    end
    if not actual:find(operand, 1, true) then
      return false, string.format("expected text containing %q, got %q", operand, actual)
    end
    return true
  end,
}

local function operator_names()
  local names = {}
  for name in pairs(OPERATORS) do names[#names + 1] = name end
  table.sort(names)
  return table.concat(names, ", ")
end

-- One field against one expectation: a plain value is an exact match, a table is `{ <operator> = operand }`.
local function check_field(id, key, actual, wanted)
  if type(wanted) ~= "table" then
    if actual ~= wanted then
      return false, string.format("%s: %s expected %s, got %s", id, key, tostring(wanted), tostring(actual))
    end
    return true
  end
  if next(wanted) == nil then
    return false, string.format("%s: %s has an empty expectation; name an operator: %s", id, key, operator_names())
  end
  for name, operand in pairs(wanted) do
    local operator = OPERATORS[name]
    if not operator then
      return false, string.format("%s: %s has an unknown operator '%s'; known: %s", id, key, tostring(name),
        operator_names())
    end
    local ok, why = operator(actual, operand)
    if not ok then return false, string.format("%s: %s %s", id, key, why) end
  end
  return true
end

--- Check one found node against expectations. Returns ok, message. Never throws.
---   expect = { exists = true, value = "x", focused = true, disabled = false,
---              label = "...", role = "..." }
--- A field may name an operator instead of a value: `value = { contains = "19." }` passes when the value is
--- text containing "19." (plain text, not a pattern). An unknown operator fails the check and names the known ones.
function automation.check_node(node, selector, expect)
  expect = expect or { exists = true }
  local wants_exist = expect.exists
  if wants_exist == nil then wants_exist = true end
  if not node then
    if wants_exist == false then return true, nil end
    return false, "no element matches " .. tostring(selector)
  end
  if wants_exist == false then
    return false, "element " .. tostring(node.id) .. " exists but should not"
  end
  for key, wanted in pairs(expect) do
    if key ~= "exists" then
      local ok, why = check_field(tostring(node.id), key, node[key], wanted)
      if not ok then return false, why end
    end
  end
  return true, nil
end

function Bot:check(selector, expect)
  return automation.check_node(self:find(selector), selector, expect)
end

--- Capture the frame to an absolute path. Returns true when the host confirms the write.
--- On failure returns false and leaves the reason in `self.shot_error`, which `drive` puts in the report.
--- A relative path is refused: under the staging harness it lands in a temp dir that is deleted on exit, so
--- the step would report `ok` for a file that is already gone.
function Bot:shot(path)
  self.shot_error = nil
  if not fileio.is_absolute(path) then
    self.shot_error = "shot needs an absolute path, got " .. tostring(path)
    self:record("shot", { path = path, ok = false, reason = self.shot_error })
    return false
  end
  local done, written = false, false
  local backend = self.ui.backend
  if not backend.capture then
    self.shot_error = "the backend cannot capture a screenshot"
    self:record("shot", { path = path, ok = false, reason = self.shot_error })
    return false
  end
  backend.capture(path, function(ok)
    done = true
    written = ok == true
  end)
  self:step(1)
  local guard = 0
  while not done and guard < 30 do
    self:step(1)
    guard = guard + 1
  end
  self.shots[#self.shots + 1] = { path = path, ok = written }
  if not written then self.shot_error = "the host did not write " .. path end
  self:record("shot", { path = path, ok = written })
  return written
end

-- -- menus ----------------------------------------------------------------
--
-- Menus are the part of a window a plan cannot name in advance: a dropdown's items exist only while it is
-- open. These two helpers work on anything with `nodes()` and `click("#id")` and `key(name)`: a `Bot` (this
-- window) or a `remote` window (another process). One implementation, so a menu in a child window is
-- exercised by exactly the code that exercises one in the parent.

local function menu_label_error(kind, label, nodes)
  local labels = {}
  for _, node in ipairs(nodes) do
    if node.role == kind then labels[#labels + 1] = tostring(node.label) end
  end
  return string.format("no %s labelled '%s'; there is: %s", kind, tostring(label),
    #labels > 0 and table.concat(labels, ", ") or "(none open)")
end

--- Open a menu by its labels and press the last one: `{ "File", "Save" }`, `{ "File", "Theme", "Dark" }`.
--- The first label is a menubar entry, the rest are items in the dropdown that just opened. Raises, naming
--- the labels that are there, when one is missing or disabled.
function automation.press_menu(target, path)
  assert(type(path) == "table" and #path > 0, "a menu path is a list of labels")
  for index, label in ipairs(path) do
    local kind = index == 1 and "menubaritem" or "menuitem"
    local nodes = target:nodes()
    local match = nil
    for _, node in ipairs(nodes) do
      -- Later nodes are on higher layers: the open dropdown wins over a same-named bar entry.
      if node.role == kind and node.label == label then match = node end
    end
    if not match then error(menu_label_error(kind, label, nodes), 0) end
    if match.disabled then error("the " .. kind .. " '" .. label .. "' is disabled", 0) end
    target:click("#" .. match.id)
  end
  return true
end

local function open_items(target)
  local out = {}
  for _, node in ipairs(target:nodes()) do
    if node.role == "menuitem" then out[#out + 1] = node end
  end
  return out
end

local function describe_level(target, level, known)
  local items = {}
  for _, node in ipairs(level) do
    local entry = { label = node.label, id = node.id, disabled = node.disabled or nil,
      haspopup = node.haspopup or nil }
    if node.haspopup and not node.disabled then
      target:click("#" .. node.id)
      local fresh = {}
      for _, item in ipairs(open_items(target)) do
        if not known[item.id] then
          known[item.id] = true
          fresh[#fresh + 1] = item
        end
      end
      entry.items = describe_level(target, fresh, known)
    end
    items[#items + 1] = entry
  end
  return items
end

--- Open every menubar entry in turn and report what is in it, submenus included, closing each with Escape.
--- This is how a plan *discovers* the menus rather than guessing labels; the result is a tree of
--- `{ label, id, disabled, haspopup, items }`. Only opens are performed: a leaf item is never pressed, so
--- listing the menus cannot run a command.
function automation.list_menus(target)
  local bars = {}
  for _, node in ipairs(target:nodes()) do
    if node.role == "menubaritem" then bars[#bars + 1] = node end
  end
  local out = {}
  for _, bar in ipairs(bars) do
    target:click("#" .. bar.id)
    local known = {}
    local level = open_items(target)
    for _, item in ipairs(level) do known[item.id] = true end
    out[#out + 1] = { label = bar.label, id = bar.id, items = describe_level(target, level, known) }
    -- Escape closes the top layer only, and a click on the next bar entry while any dropdown is still open
    -- would be swallowed as an outside click: close until nothing is open (a submenu is one level deep each).
    for _ = 1, 5 do
      target:key("esc")
      if #open_items(target) == 0 then break end
    end
  end
  return out
end

function Bot:menu(path)
  return automation.press_menu(self, path)
end

function Bot:menus()
  local tree = automation.list_menus(self)
  self:record("menus", { menus = tree })
  return tree
end

return automation
