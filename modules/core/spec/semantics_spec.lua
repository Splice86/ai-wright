local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local rect = require("modules.core.rect")

local function by_id(list, id)
  for _, entry in ipairs(list) do
    if entry.id == id then return entry end
  end
  return nil
end

return function(t)
  t.test("the semantics tree names roles, labels and values", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "save", rect = rect.new(0, 0, 100, 30), label = "Save" })
      widgets.checkbox(ui, { id = "strict", rect = rect.new(0, 40, 200, 26),
        value = true, label = "Strict mode" })
      widgets.slider(ui, { id = "volume", rect = rect.new(0, 80, 200, 24),
        value = 0.5, min = 0, max = 1, label = "Volume" })
      field.widget(ui, { id = "name", rect = rect.new(0, 110, 200, 30),
        value = "hello", label = "Name" })
    end)
    s:frame()
    s:frame()
    local sem = s.ui:semantics()
    t.eq(by_id(sem, "save").role, "button")
    t.eq(by_id(sem, "save").label, "Save")
    t.eq(by_id(sem, "strict").role, "checkbox")
    t.eq(by_id(sem, "strict").value, true)
    t.eq(by_id(sem, "volume").role, "slider")
    t.eq(by_id(sem, "volume").value, 0.5)
    t.eq(by_id(sem, "name").role, "textbox")
    t.eq(by_id(sem, "name").value, "hello")
  end)

  t.test("focus and disabled are facts in the tree", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "on", rect = rect.new(0, 0, 100, 30), label = "On" })
      widgets.button(ui, { id = "off", rect = rect.new(0, 40, 100, 30), label = "Off", enabled = false })
    end)
    s:frame()
    s:click("on")
    s:frame()
    t.eq(s.ui.focus, "on", "the click focused the button")
    local sem = s.ui:semantics()
    t.eq(by_id(sem, "on").focusable, true)
    t.eq(by_id(sem, "on").focused, true)
    t.eq(by_id(sem, "off").disabled, true)
  end)

  t.test("a password is never exported as a value", function()
    local s = helpers.screen(function(ui)
      field.widget(ui, { id = "secret", rect = rect.new(0, 0, 200, 30),
        value = "hunter2", password = true, label = "Password" })
    end)
    s:frame()
    s:frame()
    t.eq(by_id(s.ui:semantics(), "secret").value, nil)
  end)
end
