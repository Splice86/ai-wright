-- tools/a11y-atspi/model.lua: the mapping from ai-wright's snapshot to AT-SPI, the event diff, the
-- text offsets and the request queue, without a bus; and the adapter's arguments.
local fileio = require("modules.core.fileio")
local json = require("modules.core.json")

local function snap(nodes, focus, ack)
  return { version = 1, focus = focus, nodes = nodes, ack = ack }
end

local function button(id, label, extra)
  local node = { id = id or "save", role = "button", label = label or "Save",
    rect = { x = 10, y = 20, w = 80, h = 24 }, layer = 0, focusable = true, focused = false, disabled = false,
    actions = { "focus", "press" } }
  for key, value in pairs(extra or {}) do node[key] = value end
  return node
end

return function(t)
  if not fileio.read_all("tools/a11y-atspi/model.lua") then
    t.test("the AT-SPI mapping", function() t.skip("tools/a11y-atspi is not in this copy of the toolkit") end)
    return
  end
  local Model = require("tools.a11y-atspi.model")
  local R, S = Model.ROLE, Model.STATE

  local function same(actual, expected, message)
    t.eq(json.encode(actual), json.encode(expected), message)
  end

  t.test("common roles", function()
    local cases = { button = "PUSH_BUTTON", checkbox = "CHECK_BOX", switch = "TOGGLE_BUTTON",
      radio = "RADIO_BUTTON", tab = "PAGE_TAB", slider = "SLIDER", textbox = "ENTRY", combobox = "COMBO_BOX",
      menuitem = "MENU_ITEM", row = "TABLE_ROW", treeitem = "TREE_ITEM", progressbar = "PROGRESS_BAR",
      dialog = "DIALOG", text = "LABEL", heading = "HEADING" }
    for role, name in pairs(cases) do t.eq(Model.role_of({ role = role }), R[name], role) end
  end)

  t.test("a secret textbox is password text; an unknown role falls back on what it does", function()
    t.eq(Model.role_of({ role = "textbox", secret = true }), R.PASSWORD_TEXT)
    t.eq(Model.role_of({ role = "gizmo", actions = { "press" } }), R.PUSH_BUTTON)
    t.eq(Model.role_of({ role = "gizmo", actions = {} }), R.UNKNOWN)
    t.eq(Model.role_of(json.decode('{"role":"gizmo","actions":{}}')), R.UNKNOWN)
    for _, name in pairs(Model.ROLE_MAP) do t.ok(R[name], name) end
    t.eq(Model.ROLE_NAMES[R.PUSH_BUTTON], "push button")
  end)

  t.test("the constants match libatspi", function()
    local ok, ffi = pcall(require, "ffi")
    local loaded, atspi, gobject
    if ok then
      loaded, atspi = pcall(ffi.load, "libatspi.so.0")
      if loaded then loaded, gobject = pcall(ffi.load, "libgobject-2.0.so.0") end
    end
    if not loaded then t.skip("no libatspi here") end
    pcall(ffi.cdef, "typedef struct { int value; const char *value_name; const char *value_nick; } ai_spec_enum;")
    pcall(ffi.cdef, "void *g_type_class_ref(size_t); size_t atspi_role_get_type(void); size_t atspi_state_type_get_type(void);")
    pcall(ffi.cdef, "void *g_enum_get_value(void *, int);")
    local function check(kind, constants)
      local class = gobject.g_type_class_ref(atspi[kind]())
      for name, number in pairs(constants) do
        local raw = gobject.g_enum_get_value(class, number)
        t.ok(raw ~= nil, name)
        local nick = ffi.string(ffi.cast("ai_spec_enum *", raw).value_nick)
        local expected = name:lower():gsub("_", "-")
        -- at-spi2-core renamed PUSH_BUTTON to BUTTON; the number is the same
        if name == "PUSH_BUTTON" and nick == "button" then nick = expected end
        t.eq(nick, expected, name)
      end
    end
    check("atspi_role_get_type", R)
    check("atspi_state_type_get_type", S)
  end)

  t.test("states of a button; focus from the node or the document; disabled", function()
    local states = Model.states_of(button(), nil)
    for _, name in ipairs({ "ENABLED", "SENSITIVE", "SHOWING", "VISIBLE", "FOCUSABLE" }) do t.ok(states[S[name]], name) end
    t.ok(not states[S.FOCUSED])
    t.ok(Model.states_of(button(nil, nil, { focused = true }), nil)[S.FOCUSED])
    t.ok(Model.states_of(button(), "save")[S.FOCUSED])
    states = Model.states_of(button(nil, nil, { disabled = true }), nil)
    t.ok(not states[S.ENABLED]); t.ok(not states[S.SENSITIVE])
  end)

  t.test("checked and selected", function()
    t.ok(Model.states_of({ role = "checkbox", value = true }, nil)[S.CHECKED])
    local off = Model.states_of({ role = "checkbox", value = false }, nil)
    t.ok(not off[S.CHECKED]); t.ok(off[S.CHECKABLE])
    t.ok(Model.states_of({ role = "switch", value = true }, nil)[S.PRESSED])
    t.ok(Model.states_of({ role = "radio", selected = true }, nil)[S.CHECKED])
    local option = Model.states_of({ role = "option", selected = true }, nil)
    t.ok(option[S.SELECTED]); t.ok(option[S.SELECTABLE])
  end)

  t.test("state words", function()
    same(Model.state_words({ [S.ENABLED] = true, [S.CHECKABLE] = true }), { 2 ^ 8, 2 ^ (41 - 32) })
    same(Model.state_words({ [31] = true }), { 2147483648, 0 })
  end)

  t.test("the tree", function()
    local m = Model.build(snap({ button(), button("quit", "Quit", { rect = { x = 100, y = 20, w = 60, h = 24 } }) }, "quit"))
    t.eq(m.nodes[1].name, "Save"); t.eq(m.nodes[2].name, "Quit")
    t.eq(m.nodes[1].index, 0); t.eq(m.nodes[2].index, 1)
    t.eq(m.focus, Model.node_path("quit"))
    same(m.nodes[1].rect, { 10, 20, 80, 24 })
    same(m.extents, { 0, 0, 160, 44 })
    same(m.nodes[1].actions, { "press", "focus" }, "the default action is index 0")
    t.contains(table.concat(m.nodes[1].interfaces, " "), "org.a11y.atspi.Action")
  end)

  t.test("paths are stable and distinct", function()
    t.eq(Model.node_path("a"), Model.NODE_PREFIX .. "226122")
    t.ok(Model.node_path(1) ~= Model.node_path("1"))
    t.ok(Model.node_path("menu:File>New \195\169"):match("^/org/a11y/atspi/accessible/n[0-9a-f]+$"))
    t.eq(Model.id_text(7), "7"); t.eq(Model.id_text("7"), "7")
  end)

  t.test("duplicates and junk are dropped", function()
    local m = Model.build(snap({ button(), button(nil, "Again"), { role = "button" }, "junk", json.null }))
    t.eq(#m.nodes, 1); t.eq(m.nodes[1].name, "Save")
    t.eq(#Model.build(nil).nodes, 0)
    t.eq(#Model.build(json.decode('{"nodes":{}}')).nodes, 0)
    same(Model.build(snap({})).extents, { 0, 0, 0, 0 })
  end)

  t.test("sliders and progress bars have a value", function()
    local node = Model.build(snap({ { id = "vol", role = "slider", label = "Volume", value = 0.25, min = 0, max = 2,
      step = 0.1, actions = { "focus", "increment", "decrement" } } })).nodes[1]
    t.contains(table.concat(node.interfaces, " "), "org.a11y.atspi.Value")
    same({ node.value, node.minimum, node.maximum, node.increment }, { 0.25, 0, 2, 0.1 })
    t.eq(node.settable, false)
    node = Model.build(snap({ { id = "s", role = "slider", value = 3 } })).nodes[1]
    same({ node.minimum, node.maximum }, { 3, 3 })
    node = Model.build(snap({ { id = "p", role = "progressbar", value = 0.5 } })).nodes[1]
    same({ node.minimum, node.maximum }, { 0, 1 })
  end)

  t.test("a textbox's text, and a secret's", function()
    local field = { id = "f", role = "textbox", label = "Name", value = "Ada", actions = { "focus", "set_value" } }
    local node = Model.build(snap({ field })).nodes[1]
    t.eq(node.text, "Ada"); t.eq(node.settable, true)
    t.contains(table.concat(node.interfaces, " "), "org.a11y.atspi.Text")
    same(node.actions, { "focus" })
    field.secret = true
    t.eq(Model.build(snap({ field })).nodes[1].text, "")
  end)

  t.test("the ack is carried", function()
    same(Model.build(snap({}, nil, { seq = 4, ok = true })).ack, { seq = 4, ok = true })
  end)

  local function members(events)
    local out = {}
    for _, e in ipairs(events) do out[#out + 1] = e.member .. "/" .. e.detail .. "/" .. e.detail1 end
    return table.concat(out, " ")
  end

  t.test("diff: nothing, children, names and states, values", function()
    t.eq(#Model.diff(Model.build(snap({ button() })), Model.build(snap({ button() }))), 0)
    local events = Model.diff(Model.build(snap({ button(), button("quit", "Quit") })),
      Model.build(snap({ button(), button("open", "Open") })))
    t.eq(members(events), "ChildrenChanged/remove/1 ChildrenChanged/add/1")
    same(events[1].data, { "ref", Model.node_path("quit") })
    t.eq(events[2].path, Model.FRAME)
    local function box(value) return { id = "c", role = "checkbox", label = "Wrap", value = value } end
    events = Model.diff(Model.build(snap({ button(), box(false) })),
      Model.build(snap({ button(nil, "Save as"), box(true) })))
    t.eq(members(events), "PropertyChange/accessible-name/0 StateChanged/checked/1")
    events = Model.diff(Model.build(snap({ { id = "v", role = "slider", value = 0.1 } })),
      Model.build(snap({ { id = "v", role = "slider", value = 0.2 } })))
    t.eq(members(events), "PropertyChange/accessible-value/0")
    same(events[1].data, { "d", 0.2 })
  end)

  t.test("diff: focus moves, loss first; the first snapshot announces children and focus", function()
    local function two(focus) return Model.build(snap({ button(), button("quit", "Quit") }, focus)) end
    local events = Model.diff(two("save"), two("quit"))
    t.eq(members(events), "StateChanged/focused/0 StateChanged/focused/1 Focus//0")
    t.eq(events[1].path, Model.node_path("save")); t.eq(events[2].path, Model.node_path("quit"))
    t.eq(events[3].interface, "org.a11y.atspi.Event.Focus")
    events = Model.diff(Model.EMPTY, Model.build(snap({ button() }, "save")))
    t.eq(members(events), "ChildrenChanged/add/0 StateChanged/focused/1 Focus//0")
  end)

  t.test("diff: text changes, counted in characters", function()
    local function field(value) return Model.build(snap({ { id = "f", role = "textbox", value = value } })) end
    local events = Model.diff(field("\195\169b"), field("\195\169bc"))
    t.eq(members(events), "TextChanged/delete/0 TextChanged/insert/0")
    t.eq(events[1].detail2, 2); t.eq(events[2].detail2, 3)
    t.eq(members(Model.diff(field(""), field("a"))), "TextChanged/insert/0")
  end)

  t.test("extents and hit testing", function()
    same(Model.extents({ 10, 20, 30, 40 }, Model.COORD_WINDOW), { 10, 20, 30, 40 })
    same(Model.extents({ 10, 20, 30, 40 }, Model.COORD_PARENT), { 10, 20, 30, 40 })
    same(Model.extents({ 10, 20, 30, 40 }, Model.COORD_SCREEN, { 100, 200 }), { 110, 220, 30, 40 })
    same({ Model.to_window(110, 220, Model.COORD_SCREEN, { 100, 200 }) }, { 10, 20 })
    local panel = { id = "p", role = "group", rect = { x = 0, y = 0, w = 200, h = 200 }, layer = 0 }
    local function over(id) return button(id, id, { rect = { x = 10, y = 10, w = 50, h = 50 }, layer = 1 }) end
    local m = Model.build(snap({ panel, over("a"), over("b") }))
    t.eq(Model.node_at(m, 20, 20).id, "b"); t.eq(Model.node_at(m, 150, 150).id, "p")
    t.eq(Model.node_at(m, 500, 5), nil)
  end)

  t.test("text at an offset, by character, word and line; substrings", function()
    local function at(...) return { Model.text_at(...) } end
    same(at("hello world", 1, Model.GRANULARITY_CHAR), { "e", 1, 2 })
    same(at("hello world", 2, Model.GRANULARITY_WORD), { "hello ", 0, 6 })
    same(at("hello world", 8, Model.GRANULARITY_WORD), { "world", 6, 11 })
    same(at("hello world", 3, Model.GRANULARITY_LINE), { "hello world", 0, 11 })
    same(at("", 0, Model.GRANULARITY_CHAR), { "", 0, 0 })
    same(at("ab", 2, Model.GRANULARITY_CHAR), { "", 2, 2 })
    same(at("ab", 3, Model.GRANULARITY_CHAR), { "", 0, 0 })
    same(at("\195\169t\195\169 chaud", 1, Model.GRANULARITY_CHAR), { "t", 1, 2 })
    same(at("\195\169t\195\169\194\160chaud", 5, Model.GRANULARITY_WORD), { "chaud", 4, 9 })
    t.eq(Model.substring("hello", 1, -1), "ello")
    t.eq(Model.substring("hello", 1, 3), "el")
    t.eq(Model.substring("hello", 4, 2), "")
    t.eq(Model.substring("\195\169t\195\169", 2, 99), "\195\169")
    t.eq(Model.character_at("a\195\169", 1), 233); t.eq(Model.character_at("a", 1), 0)
    t.eq(Model.character_at("a", -1), 0)
  end)

  t.test("an action line", function()
    same(json.decode(Model.action_line(3, "save", "press")), { seq = 3, id = "save", action = "press" })
    t.eq(json.decode(Model.action_line(4, "f", "set_value", 0.5)).value, 0.5)
  end)

  t.test("one request in flight, settled by the ack", function()
    local r = Model.requests(7)
    local lines = r:submit("save", "press", nil, "a", 0)
    t.eq(#lines, 1); t.eq(json.decode(lines[1]).seq, 7)
    t.eq(#r:submit("quit", "press", nil, "b", 0), 0, "waits for the first ack")
    local finished
    finished, lines = r:settle({ seq = 6, ok = true }, 0.1)
    t.eq(#finished, 0); t.eq(#lines, 0)
    finished, lines = r:settle({ seq = 7, ok = true }, 0.2)
    t.eq(finished[1].token, "a"); t.eq(finished[1].ok, true)
    same(json.decode(lines[1]), { seq = 8, id = "quit", action = "press" })
    finished = r:settle({ seq = 8, ok = false, error = "no element" }, 0.3)
    t.eq(finished[1].token, "b"); t.eq(finished[1].ok, false); t.eq(finished[1].error, "no element")
  end)

  t.test("a timeout frees the channel; numbering skips a stale ack", function()
    local r = Model.requests(1, 1)
    r:submit("save", "press", nil, "a", 0)
    r:submit("quit", "press", nil, "b", 0)
    local finished, lines = r:settle(nil, 2)
    t.eq(finished[1].token, "a"); t.eq(finished[1].ok, false)
    t.eq(json.decode(lines[1]).id, "quit")
    t.eq(Model.first_seq(snap({}, nil, { seq = 41, ok = true })), 42)
    t.eq(Model.first_seq(snap({})), 1)
  end)

  t.test("the adapter's arguments", function()
    if not (jit.os == "Linux" or jit.os == "BSD") then t.skip("Linux and the BSDs only") end
    local saved = package.loaded.model
    package.loaded.model = Model                      -- server.lua requires its neighbour by name
    local ok, Server = pcall(require, "tools.a11y-atspi.server")
    package.loaded.model = saved
    t.ok(ok, tostring(Server))
    local o = Server.parse({ "--prefix", "/x/np", "--name=Notepad", "--pid", "12", "--origin", "5,-6" })
    t.eq(o.prefix, "/x/np"); t.eq(o.name, "Notepad"); t.eq(o.pid, 12); same(o.origin, { 5, -6 })
    t.eq(o.poll, 50); t.eq(o.verbose, false)
    same(Server.parse({ "--prefix", "p", "--origin", "7" }).origin, { 7, 0 })
    for _, argv in ipairs({ {}, { "--prefix" }, { "--prefix", "p", "--pid", "x" }, { "--prefix", "p", "--origin", "a,b" },
      { "--prefix", "p", "--what" } }) do
      t.eq(Server.parse(argv), nil, table.concat(argv, " "))
    end
  end)
end
