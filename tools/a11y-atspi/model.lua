-- The pure half of the AT-SPI2 adapter: ai-wright's accessibility snapshot -> the AT-SPI object model.
--
-- No D-Bus, no GLib, no files. Everything here takes plain data and returns plain data, so the
-- mapping is tested by `love . --spec atspi_model_spec` without a bus, a window or a screen reader.
--
--   Model.build(snapshot)            the decoded `<prefix>.json` -> a model (frame + one node per element)
--   Model.diff(old, new)             two models -> the AT-SPI events a screen reader expects, in order
--   Model.requests(first, timeout)   AT-SPI calls -> action lines, one in flight, settled by the window's `ack`
--   Model.text_at(text, offset, g)   the Text interface's "string at offset" for the granularities supported
--
-- Text offsets are codepoints, as AT-SPI counts them.
local json = require("modules.core.json")
local utf8x = require("modules.core.utf8x")

local Model = {}

-- -- AT-SPI constants (at-spi2-core `atspi-constants.h`; the spec checks them against libatspi) ---

local ROLE = {
  UNKNOWN = 67, APPLICATION = 75, FRAME = 23, PUSH_BUTTON = 43, TOGGLE_BUTTON = 62,
  CHECK_BOX = 7, RADIO_BUTTON = 44, PAGE_TAB = 37, PAGE_TAB_LIST = 38, MENU = 33,
  MENU_BAR = 34, MENU_ITEM = 35, LINK = 88, SLIDER = 51, SPIN_BUTTON = 52, ENTRY = 79,
  PASSWORD_TEXT = 40, COMBO_BOX = 11, LIST = 31, LIST_ITEM = 32, TABLE = 55, TABLE_ROW = 90,
  TABLE_CELL = 56, COLUMN_HEADER = 10, TREE = 65, TREE_ITEM = 91, IMAGE = 27, CANVAS = 6,
  SEPARATOR = 50, PANEL = 39, DIALOG = 16, STATUS_BAR = 54, SCROLL_BAR = 48,
  SCROLL_PANE = 49, PROGRESS_BAR = 42, HEADING = 83, LABEL = 29, LOG = 111,
  INTERNAL_FRAME = 28, TITLE_BAR = 104, SECTION = 85, TOOL_BAR = 63, TOOL_TIP = 64,
  NOTIFICATION = 101, LAYERED_PANE = 30,
}
Model.ROLE = ROLE

local STATE = {
  ACTIVE = 1, CHECKED = 4, EDITABLE = 7, ENABLED = 8, EXPANDABLE = 9, FOCUSABLE = 11,
  FOCUSED = 12, PRESSED = 20, RESIZABLE = 21, SELECTABLE = 22, SELECTED = 23,
  SENSITIVE = 24, SHOWING = 25, VISIBLE = 30, TRUNCATED = 34, CHECKABLE = 41,
  HAS_POPUP = 42,
}
Model.STATE = STATE

--- ai-wright role (the ARIA-like names `inspect.semantics` publishes) -> AT-SPI role name.
--- A role not listed is UNKNOWN when it offers no action, PUSH_BUTTON when it can be pressed.
Model.ROLE_MAP = {
  button = "PUSH_BUTTON", tool = "PUSH_BUTTON", shortcut = "PUSH_BUTTON",
  switch = "TOGGLE_BUTTON", checkbox = "CHECK_BOX", radio = "RADIO_BUTTON",
  radiogroup = "PANEL", tab = "PAGE_TAB", tablist = "PAGE_TAB_LIST",
  menu = "MENU", menubar = "MENU_BAR", menuitem = "MENU_ITEM", menubaritem = "MENU_ITEM",
  link = "LINK", slider = "SLIDER", spinbutton = "SPIN_BUTTON", textbox = "ENTRY",
  combobox = "COMBO_BOX", list = "LIST", option = "LIST_ITEM", table = "TABLE",
  grid = "TABLE", row = "TABLE_ROW", rowdetail = "SECTION", gridcell = "TABLE_CELL",
  columnheader = "COLUMN_HEADER", tree = "TREE", treeitem = "TREE_ITEM",
  image = "IMAGE", canvas = "CANVAS", separator = "SEPARATOR", group = "PANEL",
  panel = "PANEL", pane = "PANEL", dialog = "DIALOG", status = "STATUS_BAR",
  scrollbar = "SCROLL_BAR", scrollarea = "SCROLL_PANE", progressbar = "PROGRESS_BAR",
  heading = "HEADING", text = "LABEL", log = "LOG", window = "INTERNAL_FRAME",
  windowtitle = "TITLE_BAR", toolbar = "TOOL_BAR", tooltip = "TOOL_TIP",
  note = "NOTIFICATION", layer = "LAYERED_PANE", node = "PANEL", port = "PUSH_BUTTON",
  wire = "LINK",
}

--- The lower-case role names AT-SPI's GetRoleName answers (atspi_role_get_name).
Model.ROLE_NAMES = {}
for name, number in pairs(ROLE) do Model.ROLE_NAMES[number] = (name:lower():gsub("_", " ")) end

local CHECKABLE_ROLES = { checkbox = true, switch = true, radio = true }
local SELECTABLE_ROLES = { option = true, row = true, tab = true, treeitem = true, gridcell = true, menuitem = true }
local VALUE_ROLES = { slider = true, spinbutton = true, progressbar = true, scrollbar = true }
local TEXT_ROLES = { textbox = true, text = true, heading = true, status = true }

--- ai-wright actions that are AT-SPI actions. `set_value` takes a value, so it is reached through
--- Value.CurrentValue instead; `focus` is also Component.GrabFocus.
Model.ACTION_DESCRIPTIONS = {
  press = "Press", focus = "Focus", increment = "Increase the value", decrement = "Decrease the value",
}

Model.ACTION_ORDER = { "press", "increment", "decrement", "focus" }

Model.ROOT = "/org/a11y/atspi/accessible/root"
Model.FRAME = "/org/a11y/atspi/accessible/frame"
Model.NODE_PREFIX = "/org/a11y/atspi/accessible/n"
Model.NULL = "/org/a11y/atspi/null"

Model.COORD_SCREEN, Model.COORD_WINDOW, Model.COORD_PARENT = 0, 1, 2

local ACCESSIBLE, COMPONENT = "org.a11y.atspi.Accessible", "org.a11y.atspi.Component"

-- -- decoded JSON ----------------------------------------------------------------------------------

local function is_object(value)
  return type(value) == "table" and value ~= json.null and value[1] == nil
end

-- json.lua writes an empty table as {} or []; both mean "none".
local function list(value)
  if type(value) == "table" and value ~= json.null and value[1] ~= nil then return value end
  return {}
end

local function holds(values, wanted)
  for _, value in ipairs(values) do
    if value == wanted then return true end
  end
  return false
end

local function truthy(value)
  if value == nil or value == false or value == 0 or value == "" or value == json.null then return false end
  if type(value) == "table" then return next(value) ~= nil end
  return true
end

local function number(value)
  if type(value) == "number" then return value end
  return nil
end

-- -- nodes -----------------------------------------------------------------------------------------

--- The D-Bus object path of an element: its id, JSON-encoded (so 1 and "1" differ), as hex.
--- Deterministic, so the same element keeps its path across snapshots and helper restarts.
function Model.node_path(id)
  return Model.NODE_PREFIX .. (json.encode(id):gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

--- An element's id as text: a string as it is, anything else as JSON.
function Model.id_text(id)
  if type(id) == "string" then return id end
  return json.encode(id)
end

--- A set of AT-SPI state numbers (state -> true) -> the two uint32 words GetState answers.
function Model.state_words(states)
  local low, high = 0, 0
  for state in pairs(states) do
    if state < 32 then low = low + 2 ^ state else high = high + 2 ^ (state - 32) end
  end
  return { low, high }
end

--- ai-wright role -> AT-SPI role number.
function Model.role_of(semantic)
  local role = semantic.role
  if role == "textbox" and truthy(semantic.secret) then return ROLE.PASSWORD_TEXT end
  local name = Model.ROLE_MAP[role or ""]
  if not name then name = holds(list(semantic.actions), "press") and "PUSH_BUTTON" or "UNKNOWN" end
  return ROLE[name]
end

--- The AT-SPI states of one element, as state number -> true.
function Model.states_of(semantic, focus)
  local role = semantic.role or ""
  local states = {}
  local function add(...)
    for _, name in ipairs({ ... }) do states[STATE[name]] = true end
  end
  add("VISIBLE", "SHOWING")
  if not truthy(semantic.disabled) then add("ENABLED", "SENSITIVE") end
  if truthy(semantic.focusable) then add("FOCUSABLE") end
  if truthy(semantic.focused) or (focus ~= nil and semantic.id == focus) then add("FOCUSED") end
  if CHECKABLE_ROLES[role] then
    add("CHECKABLE")
    local on
    if role == "radio" then on = semantic.selected else on = semantic.value end
    if on == true then
      add("CHECKED")
      if role == "switch" then add("PRESSED") end
    end
  elseif SELECTABLE_ROLES[role] then
    add("SELECTABLE")
    if truthy(semantic.selected) then add("SELECTED") end
  elseif truthy(semantic.selected) then
    add("SELECTED")
  end
  if role == "textbox" and not truthy(semantic.disabled) then add("EDITABLE") end
  if truthy(semantic.haspopup) then add("HAS_POPUP") end
  if role == "combobox" then add("EXPANDABLE") end
  if truthy(semantic.truncated) then add("TRUNCATED") end
  return states
end

--- The Text interface's content: an entry's value (never a secret's), else the label.
function Model.text_of(semantic)
  local role, value = semantic.role, semantic.value
  if role == "textbox" then
    if truthy(semantic.secret) then return "" end
    return type(value) == "string" and value or ""
  end
  if role == "text" and type(value) == "string" then return value end
  return type(semantic.label) == "string" and semantic.label or ""
end

-- Round half to even, and 0 for anything that is not a number.
local function round(value)
  if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return 0 end
  local low = math.floor(value)
  local rest = value - low
  if rest > 0.5 or (rest == 0.5 and low % 2 ~= 0) then return low + 1 end
  return low
end

local function rect_of(semantic)
  local r = is_object(semantic.rect) and semantic.rect or {}
  return { round(r.x), round(r.y), round(r.w), round(r.h) }
end

--- One semantic node (an entry of the snapshot's `nodes`) -> a node as AT-SPI sees it:
--- { id, path, toolkit_role, role, name, rect, states, interfaces, actions, settable, value,
--- minimum, maximum, increment, text, layer, index }. `index` is the index in the parent, from 0.
function Model.build_node(semantic, focus, index)
  local role = type(semantic.role) == "string" and semantic.role or ""
  -- The default action (index 0, what a screen reader's "activate" runs) is what the element does, not focus.
  local offered, actions = list(semantic.actions), {}
  for _, name in ipairs(Model.ACTION_ORDER) do
    if holds(offered, name) then actions[#actions + 1] = name end
  end
  local interfaces = { ACCESSIBLE, COMPONENT }
  if #actions > 0 then interfaces[#interfaces + 1] = "org.a11y.atspi.Action" end
  local value, minimum, maximum = number(semantic.value), number(semantic.min), number(semantic.max)
  local increment = number(semantic.step)
  if role == "progressbar" then
    minimum, maximum = minimum or 0, maximum or 1
  end
  if VALUE_ROLES[role] and value then interfaces[#interfaces + 1] = "org.a11y.atspi.Value" end
  if TEXT_ROLES[role] then interfaces[#interfaces + 1] = "org.a11y.atspi.Text" end
  local layer = semantic.layer
  if type(layer) ~= "number" or layer ~= math.floor(layer) then layer = 0 end
  return {
    id = semantic.id, path = Model.node_path(semantic.id), toolkit_role = role,
    role = Model.role_of(semantic), name = type(semantic.label) == "string" and semantic.label or "",
    rect = rect_of(semantic), states = Model.states_of(semantic, focus), interfaces = interfaces,
    actions = actions, settable = holds(offered, "set_value"), value = value,
    minimum = minimum or value or 0, maximum = maximum or value or 0, increment = increment or 0,
    text = TEXT_ROLES[role] and Model.text_of(semantic) or nil, layer = layer, index = index,
  }
end

-- The whole window: the frame's extents and its children, in the snapshot's draw order.
local function model_of(nodes, focus, ack)
  local by_path = {}
  local right, bottom = nil, nil
  for _, node in ipairs(nodes) do
    by_path[node.path] = node
    local r = node.rect
    right = math.max(right or r[1] + r[3], r[1] + r[3])
    bottom = math.max(bottom or r[2] + r[4], r[2] + r[4])
  end
  return { nodes = nodes, by_path = by_path, focus = focus, ack = ack,
    extents = { 0, 0, right or 0, bottom or 0 } }       -- the window: what its elements cover
end

--- A decoded `<prefix>.json` -> a model { nodes, by_path, focus (path or nil), ack, extents }.
--- Elements with a repeated id keep the first occurrence.
function Model.build(snapshot)
  snapshot = is_object(snapshot) and snapshot or {}
  local nodes, seen, focused = {}, {}, nil
  for _, semantic in ipairs(list(snapshot.nodes)) do
    if is_object(semantic) and semantic.id ~= nil then
      local path = Model.node_path(semantic.id)
      if not seen[path] then
        seen[path] = true
        local node = Model.build_node(semantic, snapshot.focus, #nodes)
        nodes[#nodes + 1] = node
        if not focused and node.states[STATE.FOCUSED] then focused = node.path end
      end
    end
  end
  return model_of(nodes, focused, is_object(snapshot.ack) and snapshot.ack or nil)
end

Model.EMPTY = model_of({}, nil, nil)

--- The frame is always shown, enabled and active: the snapshot does not say whether the OS window
--- has the keyboard, and a screen reader ignores focus events from an inactive window.
function Model.frame_states()
  local states = {}
  for _, name in ipairs({ "ACTIVE", "ENABLED", "SENSITIVE", "SHOWING", "VISIBLE", "RESIZABLE" }) do
    states[STATE[name]] = true
  end
  return states
end

-- -- events ----------------------------------------------------------------------------------------

--- One AT-SPI event signal as data. `data` is { "ref", path } | { "s", text } | { "d", number } |
--- { "i", number }; the default is { "i", 0 }.
function Model.event(path, member, detail, detail1, detail2, data, interface)
  return { path = path, interface = interface or "org.a11y.atspi.Event.Object", member = member,
    detail = detail or "", detail1 = detail1 or 0, detail2 = detail2 or 0, data = data or { "i", 0 } }
end

-- States whose change is announced. FOCUSED is handled apart, so the loss comes before the gain.
local ANNOUNCED_STATES = { "CHECKED", "SELECTED", "PRESSED", "ENABLED", "SENSITIVE", "FOCUSABLE",
  "EDITABLE", "TRUNCATED" }

--- The events that take a screen reader from `old` to `new`, in the order it needs them:
--- children removed, children added, names and values, states, then focus (loss, then gain).
function Model.diff(old, new)
  local events = {}
  local function add(...) events[#events + 1] = Model.event(...) end
  for index = #old.nodes, 1, -1 do
    local node = old.nodes[index]
    if not new.by_path[node.path] then add(Model.FRAME, "ChildrenChanged", "remove", node.index, 0, { "ref", node.path }) end
  end
  for _, node in ipairs(new.nodes) do
    if not old.by_path[node.path] then add(Model.FRAME, "ChildrenChanged", "add", node.index, 0, { "ref", node.path }) end
  end
  for _, node in ipairs(new.nodes) do
    local before = old.by_path[node.path]
    if before then
      if before.name ~= node.name then add(node.path, "PropertyChange", "accessible-name", 0, 0, { "s", node.name }) end
      if before.role ~= node.role then add(node.path, "PropertyChange", "accessible-role", 0, 0, { "i", node.role }) end
      if before.value ~= node.value and node.value then
        add(node.path, "PropertyChange", "accessible-value", 0, 0, { "d", node.value })
      end
      if before.text ~= node.text and node.text then
        if before.text and before.text ~= "" then
          add(node.path, "TextChanged", "delete", 0, utf8x.len(before.text), { "s", before.text })
        end
        if node.text ~= "" then add(node.path, "TextChanged", "insert", 0, utf8x.len(node.text), { "s", node.text }) end
      end
      for _, name in ipairs(ANNOUNCED_STATES) do
        local state = STATE[name]
        if (before.states[state] == true) ~= (node.states[state] == true) then
          add(node.path, "StateChanged", name:lower(), node.states[state] and 1 or 0)
        end
      end
    end
  end
  if old.focus ~= new.focus then
    if old.focus and new.by_path[old.focus] then add(old.focus, "StateChanged", "focused", 0) end
    if new.focus then
      add(new.focus, "StateChanged", "focused", 1)
      add(new.focus, "Focus", "", 0, 0, nil, "org.a11y.atspi.Event.Focus")
    end
  end
  return events
end

-- -- geometry --------------------------------------------------------------------------------------

--- An element's { x, y, w, h } in the coordinates asked for. The snapshot is window-relative and
--- the element's parent is the frame at (0, 0), so WINDOW and PARENT are the same; SCREEN adds
--- `origin`, the window's position on screen when the helper was told it (else 0, 0).
function Model.extents(rect, coord_type, origin)
  local x, y = rect[1], rect[2]
  if coord_type == Model.COORD_SCREEN and origin then x, y = x + origin[1], y + origin[2] end
  return { x, y, rect[3], rect[4] }
end

--- A point in `coord_type` coordinates -> window coordinates (two numbers).
function Model.to_window(x, y, coord_type, origin)
  if coord_type == Model.COORD_SCREEN and origin then return x - origin[1], y - origin[2] end
  return x, y
end

--- Is the window point inside the rect?
function Model.contains(rect, x, y)
  return rect[1] <= x and x < rect[1] + rect[3] and rect[2] <= y and y < rect[2] + rect[4]
end

--- The topmost element at a window point: the highest layer, then the last drawn.
function Model.node_at(model, x, y)
  local best = nil
  for _, node in ipairs(model.nodes) do
    if Model.contains(node.rect, x, y) and (not best or node.layer >= best.layer) then best = node end
  end
  return best
end

-- -- text ------------------------------------------------------------------------------------------

--- AtspiTextGranularity
Model.GRANULARITY_CHAR, Model.GRANULARITY_WORD, Model.GRANULARITY_SENTENCE, Model.GRANULARITY_LINE,
  Model.GRANULARITY_PARAGRAPH = 0, 1, 2, 3, 4

local function is_space(cp)
  return (cp >= 9 and cp <= 13) or (cp >= 28 and cp <= 32) or cp == 0x85 or cp == 0xA0 or cp == 0x1680
    or (cp >= 0x2000 and cp <= 0x200A) or cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F
    or cp == 0x3000
end

-- The codepoints of `text` and the byte index each starts at, both from 0, with starts[n] one past the end.
local function split(text)
  local codes, starts, n, at = {}, {}, 0, 1
  while at <= #text do
    local cp, after = utf8x.decode_at(text, at)
    codes[n], starts[n] = cp, at
    n, at = n + 1, after
  end
  starts[n] = at
  return codes, starts, n
end

local function slice(text, starts, from, to) return text:sub(starts[from], starts[to] - 1) end

--- string, start, end at `offset`: one character, one word (with its trailing spaces), or for
--- sentence, line and paragraph the whole text, which is one line in every ai-wright text node but a
--- multi-line field (a documented limit).
function Model.text_at(text, offset, granularity)
  local codes, starts, n = split(text)
  if offset < 0 or offset > n or n == 0 then return "", 0, 0 end
  if granularity == Model.GRANULARITY_CHAR then
    if offset >= n then return "", n, n end
    return slice(text, starts, offset, offset + 1), offset, offset + 1
  end
  if granularity == Model.GRANULARITY_WORD then
    local first = offset
    while first > 0 and not is_space(codes[first - 1]) do first = first - 1 end
    local last = offset
    while last < n and not is_space(codes[last]) do last = last + 1 end
    while last < n and is_space(codes[last]) do last = last + 1 end
    return slice(text, starts, first, last), first, last
  end
  return text, 0, n
end

--- Text.GetText: end -1 means to the end.
function Model.substring(text, first, last)
  local _, starts, n = split(text)
  if last < 0 or last > n then last = n end
  first = math.max(0, math.min(first, n))
  if last < first then return "" end
  return slice(text, starts, first, last)
end

--- The codepoint at `offset` (from 0), or 0 outside the text.
function Model.character_at(text, offset)
  local codes, _, n = split(text)
  if offset < 0 or offset >= n then return 0 end
  return codes[offset]
end

--- The length of a text as AT-SPI counts it.
function Model.length(text) return utf8x.len(text) end

-- -- actions ---------------------------------------------------------------------------------------

--- One request for `<prefix>.actions.jsonl`, as a11y.lua reads it.
function Model.action_line(seq, id, action, value)
  return json.encode({ seq = seq, id = id, action = action, value = value })
end

local Requests = {}
Requests.__index = Requests

--- AT-SPI calls (DoAction, GrabFocus, CurrentValue) -> action lines, one in flight.
---
--- The window acknowledges only its latest request, so a second request waits until the first one's
--- ack arrives (or `timeout` seconds pass with none: the window is gone or stuck). `token` is the
--- caller's handle for the reply, returned with the result.
---
---   requests:submit(id, action, value, token, now)  -> lines to append now
---   requests:settle(ack, now)  -> finished { { token, ok, error } }, lines to append now
function Model.requests(first_seq, timeout)
  return setmetatable({ next_seq = first_seq or 1, timeout = timeout or 5, waiting = {}, inflight = nil }, Requests)
end

local function send_next(self, now)
  if self.inflight or #self.waiting == 0 then return {} end
  local next_one = table.remove(self.waiting, 1)
  self.inflight = { seq = next_one.seq, token = next_one.token, sent_at = now }
  return { next_one.line }
end

--- Queue one request; returns the lines to append now (none while another is in flight).
function Requests:submit(id, action, value, token, now)
  local seq = self.next_seq
  self.next_seq = seq + 1
  self.waiting[#self.waiting + 1] = { seq = seq, line = Model.action_line(seq, id, action, value), token = token }
  return send_next(self, now or 0)
end

--- Finish the request in flight if `ack` answers it or it has waited too long.
function Requests:settle(ack, now)
  local finished = {}
  local flight = self.inflight
  if flight then
    if type(ack) == "table" and ack.seq == flight.seq then
      finished[1] = { token = flight.token, ok = ack.ok == true, error = ack.error }
      self.inflight = nil
    elseif now - flight.sent_at > self.timeout then
      finished[1] = { token = flight.token, ok = false,
        error = string.format("no acknowledgement in %.0f s", self.timeout) }
      self.inflight = nil
    end
  end
  return finished, send_next(self, now)
end

--- Number requests past any ack already in the snapshot, so a stale ack cannot answer a new request.
function Model.first_seq(snapshot)
  local ack = is_object(snapshot) and snapshot.ack
  local seq = is_object(ack) and ack.seq
  if type(seq) == "number" and seq == math.floor(seq) then return seq + 1 end
  return 1
end

return Model
