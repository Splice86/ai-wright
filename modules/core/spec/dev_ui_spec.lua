-- The agent's interface tools: program_ui reads every control as data, program_act operates one.
local Testkit = require("modules.core.dev.testkit")
local UiTree = require("modules.core.dev.uitree")
local Act = require("modules.core.dev.act")
local Gesture = require("modules.core.gesture")
local Audit = require("modules.core.audit")
local Control = require("modules.core.control")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local select = require("modules.core.select")
local dialog = require("modules.core.dialog")
local rect = require("modules.core.rect")
local json = require("modules.core.json")

local PAGES = { { label = "Controls" }, { label = "Text" }, { label = "Lists" } }

-- A gallery-like screen: a button, a checkbox, a slider, a select, a list, two fields (one a
-- password), tabs, a canvas that reads gestures, and a dialog when one is open.
local function gallery(program)
  local gesture = Gesture.new()
  return Testkit.screen(function(ui, a)
    if a.hook then
      local hook = a.hook
      a.hook = nil
      hook(ui)
    end
    if widgets.button(ui, { id = "save", rect = rect.new(20, 20, 100, 30), label = "Save" }) then
      a.saved = (a.saved or 0) + 1
    end
    if ui:right_clicked("save") then a.context = (a.context or 0) + 1 end
    a.sound = widgets.checkbox(ui, { id = "sound", rect = rect.new(20, 60, 160, 24), label = "Sound", value = a.sound })
    a.volume = widgets.slider(ui, { id = "volume", rect = rect.new(20, 100, 200, 24), label = "Volume",
      value = a.volume or 0.5 })
    a.size = select.widget(ui, { id = "size", rect = rect.new(260, 20, 160, 30), label = "Size",
      options = { "Small", "Medium", "Large" }, value = a.size or "Small" })
    a.page = list.widget(ui, { id = "pages", rect = rect.new(20, 140, 200, 100), items = PAGES,
      selected = a.page or 1, row_height = 30 }) or a.page
    a.name = field.widget(ui, { id = "name", rect = rect.new(260, 140, 200, 30), value = a.name or "", label = "Name" })
    a.pin = field.widget(ui, { id = "pin", rect = rect.new(260, 180, 200, 30), value = a.pin or "1234",
      password = true, zone_label = "PIN" })
    a.tab = widgets.tabs(ui, { id = "tabs", rect = rect.new(260, 80, 300, 30), items = { "One", "Two", "Three" },
      index = a.tab or 1 })
    ui:zone({ id = "map", rect = rect.new(20, 300, 400, 200), role = "canvas", label = "Map", gestures = true,
      scrollable = true })
    for _, e in ipairs(ui:zone_touches("map")) do gesture:feed(e, ui.time) end
    for _, e in ipairs(gesture:update(ui.time)) do
      a.gestures = a.gestures or {}
      a.gestures[#a.gestures + 1] = e.type
    end
    local _, wheel = ui:wheel_delta("map")
    a.scrolled = (a.scrolled or 0) + wheel
    local result = dialog.draw(ui, "confirm")
    if result then a.confirmed = result.value end
  end, { program = program or {} })
end

-- Run a step to the end, the way the dev layer does: start, draw frames, settle.
local function act(s, args, opts)
  local ticket, err = Act.start(s.ui, args, opts)
  if not ticket then return nil, err end
  for _ = 1, 400 do
    local result
    result, err = Act.settle(s.ui, ticket, opts)
    if result or err then return result, err end
    s.frame()
  end
  return nil, "never settled"
end

local function find(nodes, id)
  for _, node in ipairs(nodes or {}) do
    if node.id == id then return node end
    local inner = find(node.children, id)
    if inner then return inner end
  end
end

local function has(list_, value)
  for _, item in ipairs(list_ or {}) do if item == value then return true end end
  return false
end

return function(t)
  t.test("program_ui: every control as compact data, with rects, state, actions and children", function()
    local s = gallery({ sound = true })
    s.frame(2)
    local tree = assert(UiTree.describe(s.ui))
    t.eq(tree.screen.w, 960); t.eq(tree.screen.h, 600); t.eq(tree.scale, 1)
    t.eq(tree.layers, nil, "no menu or dialog is open")
    local save = find(tree.nodes, "save")
    t.eq(save.role, "button"); t.eq(save.label, "Save")
    t.eq(json.encode(save.rect), "[20,20,100,30]")
    t.ok(has(save.actions, "press"))
    t.eq(save.focused, nil); t.eq(save.disabled, nil, "false fields are left out")
    local sound = find(tree.nodes, "sound")
    t.eq(sound.checked, true); t.eq(sound.value, nil, "a checkbox says checked, not value")
    t.eq(find(tree.nodes, "volume").value, 0.5)
    local pages = find(tree.nodes, "pages")
    t.eq(pages.role, "list"); t.eq(#pages.children, 3, "rows are under their list")
    t.eq(pages.children[1].label, "Controls"); t.eq(pages.children[1].selected, true)
    t.eq(pages.children[2].selected, nil)
    local tabs = find(tree.nodes, "tabs")
    t.eq(tabs.children[1].role, "tab"); t.eq(tabs.children[1].selected, true); t.eq(tabs.children[2].label, "Two")
    t.ok(json.encode(tree), "plain data")
  end)

  t.test("program_ui: a password field never shows its value", function()
    local s = gallery({ pin = "secret-1234" })
    s.frame(2)
    local tree = UiTree.describe(s.ui)
    local pin = find(tree.nodes, "pin")
    t.eq(pin.secret, true); t.eq(pin.value, nil)
    t.eq(json.encode(tree):find("secret-1234", 1, true), nil, "nowhere in the tree")
    t.eq(json.encode(UiTree.values(s.ui)):find("secret-1234", 1, true), nil, "nor in what a diff compares")
  end)

  t.test("program_ui: a subtree by id, a depth limit, a role filter, hidden controls", function()
    local s = gallery()
    s.frame(2)
    local sub = assert(UiTree.describe(s.ui, { id = "pages" }))
    t.eq(#sub.nodes, 1); t.eq(sub.nodes[1].id, "pages"); t.eq(#sub.nodes[1].children, 3)
    local shallow = UiTree.describe(s.ui, { id = "pages", depth = 1 })
    t.eq(shallow.nodes[1].children, nil); t.eq(shallow.nodes[1].more, 3)
    local only = UiTree.describe(s.ui, { roles = { "row", "checkbox" } })
    local roles = {}
    for _, node in ipairs(only.nodes) do roles[node.role] = (roles[node.role] or 0) + 1 end
    t.eq(roles.row, 3, "rows are lifted out of their list"); t.eq(roles.checkbox, 1); t.eq(roles.button, nil)
    t.eq(UiTree.describe(s.ui, { roles = "button" }).nodes[1].id, "save", "roles as a string")
    t.eq(UiTree.describe(s.ui, { id = "label=Sound" }).nodes[1].id, "sound", "or by a selector")
    local none, why = UiTree.describe(s.ui, { id = "svae" })
    t.eq(none, nil); t.contains(why, "Close matches: save (Save)")
    -- a control off the window is left out unless asked for
    local off = Testkit.screen(function(ui)
      widgets.button(ui, { id = "far", rect = rect.new(2000, 20, 50, 20), label = "Far" })
      widgets.button(ui, { id = "near", rect = rect.new(20, 20, 50, 20), label = "Near" })
    end)
    off.frame()
    t.eq(#UiTree.describe(off.ui).nodes, 1)
    t.eq(#UiTree.describe(off.ui, { visible_only = false }).nodes, 2)
  end)

  t.test("program_ui: an open dialog is a modal layer on top, with its own controls", function()
    local s = gallery()
    s.frame()
    dialog.confirm(s.ui, "confirm", { title = "Delete?", ok = "Delete" })
    s.frame(3)
    local tree = UiTree.describe(s.ui)
    t.eq(tree.top_layer, "dialog:confirm"); t.eq(tree.modal, "dialog:confirm")
    local layer = tree.layers[#tree.layers]
    t.eq(layer.id, "dialog:confirm"); t.eq(layer.modal, true)
    local ok
    for _, node in ipairs(layer.nodes or {}) do if node.label == "Delete" then ok = node end end
    t.ok(ok, "the dialog's button is under its layer")
    t.eq(find(tree.nodes, "save").id, "save", "the page underneath is still listed")
    local result = assert(act(s, { action = "press", target = "label=Delete" }))
    t.eq(s.program.confirmed, true)
    t.ok(has(result.gone, ok.id), "the dialog's controls are gone")
  end)

  t.test("program_act press: by id, by label, by selector table, by point; the answer says what changed", function()
    local s = gallery()
    s.frame()
    local result = assert(act(s, { action = "press", target = "save" }))
    t.eq(s.program.saved, 1); t.eq(result.ok, true); t.eq(result.target.id, "save"); t.eq(result.target.label, "Save")
    t.eq(result.focused, "save"); t.eq(result.focus.to, "save"); t.eq(result.applied, true)
    t.ok(result.frames >= 3, "it took real frames")
    result = assert(act(s, { action = "press", target = "Sound" }))
    t.eq(s.program.sound, true)
    t.eq(result.changed[1].id, "sound"); t.eq(result.changed[1].field, "checked")
    t.eq(result.changed[1].from, false); t.eq(result.changed[1].to, true)
    assert(act(s, { action = "press", target = { role = "tab", label = "Three" } }))
    t.eq(s.program.tab, 3)
    assert(act(s, { action = "click", target = { x = 70, y = 35 } }))
    t.eq(s.program.saved, 2, "a point")
    assert(act(s, { action = "press", target = "save", button = 2 }))
    t.eq(s.program.context, 1, "button 2 is a right click"); t.eq(s.program.saved, 2)
    local tree_result = assert(act(s, { action = "press", target = "Text" }, { tree = true }))
    t.eq(s.program.page, 2, "a sidebar row by its label")
    t.eq(tree_result.tree.nodes[1].id, tree_result.target.id, "tree = the target's subtree")
  end)

  t.test("program_act press double: two clicks inside the double-click time", function()
    local clicks = {}
    local s = Testkit.screen(function(ui)
      widgets.button(ui, { id = "b", rect = rect.new(10, 10, 80, 30), label = "B" })
      if ui:clicked("b") then clicks[#clicks + 1] = ui.click_count end
    end)
    s.frame()
    assert(act(s, { action = "press", target = "b", double = true }))
    t.eq(#clicks, 2); t.eq(clicks[2], 2, "the second click counts as a double")
  end)

  t.test("program_act set_value, focus, type, key", function()
    local s = gallery()
    s.frame()
    local result = assert(act(s, { action = "set_value", target = "name", value = "Ada" }))
    t.eq(s.program.name, "Ada"); t.eq(result.changed[1].id, "name"); t.eq(result.changed[1].to, "Ada")
    local _, err = act(s, { action = "set_value", target = "volume", value = 0.9 })
    t.contains(err, "does not take set_value")
    result = assert(act(s, { action = "focus", target = "save" }))
    t.eq(result.focused, "save")
    assert(act(s, { action = "type", target = "name", text = " L." }))
    t.eq(s.program.name, "Ada L.")
    assert(act(s, { action = "key", key = "backspace" }))
    t.eq(s.program.name, "Ada L", "a key on the focused field")
    assert(act(s, { action = "key", key = "ctrl+a" }))
    assert(act(s, { action = "type", text = "Grace" }))
    t.eq(s.program.name, "Grace", "ctrl+a selected all, typing replaced it")
  end)

  t.test("program_act on a password field: refused unless allowed, and never recorded", function()
    local s = gallery()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    local _, err = act(s, { action = "type", target = "pin", text = "9999" }, { audit = audit })
    t.contains(err, "secret (password) field")
    _, err = act(s, { action = "set_value", target = "pin", value = "9999" }, { audit = audit })
    t.contains(err, "secret (password) field")
    assert(act(s, { action = "type", target = "pin", text = "9" }, { audit = audit, allow_secret = true }))
    t.eq(s.program.pin, "12349")
    t.eq(json.encode(audit.steps):find("12349", 1, true), nil)
    local typed
    for _, step in ipairs(audit.steps) do if step.action == "type" then typed = step end end
    t.eq(typed.text, "<secret>"); t.eq(typed.source, "agent")
  end)

  t.test("program_act scroll, drag and hover", function()
    local s = gallery()
    s.frame()
    assert(act(s, { action = "scroll", target = "map", dy = -3 }))
    t.eq(s.program.scrolled, -3)
    local result = assert(act(s, { action = "drag", target = "volume", to = { x = 220, y = 112 } }))
    t.near(s.program.volume, 1, 0.01, "dragged to the end")
    t.eq(result.changed[1].id, "volume")
    assert(act(s, { action = "hover", target = "save" }))
    t.eq(s.ui.hover_id, "save")
    t.eq(UiTree.describe(s.ui, { id = "save" }).nodes[1].hovered, true)
  end)

  t.test("program_act touch: tap, touch_drag, swipe, long_press, pinch, rotate", function()
    local s = gallery()
    s.frame()
    assert(act(s, { action = "tap", target = "save" }))
    t.eq(s.program.saved, 1, "a tap presses")
    assert(act(s, { action = "touch_drag", target = "volume", to = { x = 20, y = 112 } }))
    t.near(s.program.volume, 0, 0.01, "a finger drags a slider")
    local function saw(kind)
      return has(s.program.gestures, kind)
    end
    s.program.gestures = {}
    assert(act(s, { action = "swipe", target = "map", dx = -150, dy = 0 }))
    t.ok(saw("swipe"), "swipe")
    s.program.gestures = {}
    assert(act(s, { action = "long_press", target = "map", seconds = 0.8 }))
    t.ok(saw("long_press"), "long press")
    s.program.gestures = {}
    assert(act(s, { action = "pinch", target = "map", from = 80, to = 160 }))
    t.ok(saw("pinch_start") and saw("pinch_end"), "pinch")
    s.program.gestures = {}
    assert(act(s, { action = "rotate", target = "map", radians = 0.5 }))
    t.ok(saw("pinch"), "two fingers turning")
  end)

  t.test("program_act: a target that is not there names close matches; bad requests say why", function()
    local s = gallery()
    s.frame()
    local _, err = act(s, { action = "press", target = "svae" })
    t.contains(err, "no control matches svae"); t.contains(err, "save (Save)")
    _, err = act(s, { action = "press", target = "label=Volum" })
    t.contains(err, "volume (Volume)")
    _, err = act(s, { action = "press", target = "zzzzzz" })
    t.contains(err, "On screen:")
    _, err = act(s, { action = "explode", target = "save" })
    t.contains(err, "unknown action explode"); t.contains(err, "long_press")
    _, err = act(s, { action = "press" })
    t.contains(err, "press needs a target")
    _, err = act(s, { action = "drag", target = "volume" })
    t.contains(err, "drag needs `to`")
    _, err = act(s, { action = "drag", target = "volume", to = "nowhere" })
    t.contains(err, "to: no control matches nowhere")
  end)

  t.test("program_act in a locked window: the agent's step goes through, the person's input does not", function()
    local s = gallery()
    local control = Control.new({ ui = s.ui, mode = "locked" }):install()
    s.frame()
    local zone = s.ui:find_zone("save")
    s.ui:queue_event({ type = "pointer_down", x = zone.rect.x + 5, y = zone.rect.y + 5, button = 1 })
    s.frame()
    s.ui:queue_event({ type = "pointer_up", x = zone.rect.x + 5, y = zone.rect.y + 5, button = 1 })
    s.frame()
    t.eq(s.program.saved, nil, "the person is locked out")
    t.ok(control.blocked >= 2)
    assert(act(s, { action = "press", target = "save" }))
    t.eq(s.program.saved, 1, "the agent is not")
  end)

  t.test("program_act in the audit: agent-tagged semantic steps and a note, never the person's", function()
    local s = gallery()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    assert(act(s, { action = "press", target = "sound" }, { audit = audit }))
    assert(act(s, { action = "type", target = "name", text = "hi" }, { audit = audit }))
    local by = {}
    for _, step in ipairs(audit.steps) do
      if step.action ~= "session" then by[step.action] = step end
      if step.action ~= "session" and step.action ~= "note" then t.eq(step.source, "agent", step.action) end
    end
    t.eq(by.click.target, "sound"); t.eq(by.click.label, "Sound")
    t.eq(by.change.target, "sound"); t.eq(by.change.value, true)
    t.eq(by.type.text, "hi")
    t.eq(by.note.kind, "agent"); t.eq(by.note.name, "act"); t.eq(by.note.data.action, "type")
    t.eq(audit.agent_acting, 0, "released when the step ended")
  end)

  t.test("a program that begins its frame before the dev layer runs: the last whole frame is read", function()
    local s = gallery()
    s.frame()
    local seen, ticket
    s.program.hook = function(ui)            -- inside a frame, as the gallery's love.update leaves it
      seen = find(UiTree.describe(ui).nodes, "save")
      ticket = assert(Act.start(ui, { action = "press", target = "save" }))
    end
    s.frame()
    t.eq(seen and seen.id, "save")
    local result
    for _ = 1, 10 do
      result = Act.settle(s.ui, ticket)
      if result then break end
      s.frame()
    end
    t.eq(s.program.saved, 1); t.ok(result and result.ok)
  end)

  t.test("press everything on the test screen", function()
    local s = gallery()
    local result = Testkit.exercise(s)
    t.ok(result.ok, result.message)
  end)
end
