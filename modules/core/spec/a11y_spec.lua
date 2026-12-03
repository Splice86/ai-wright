local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local rect = require("modules.core.rect")
local spinner = require("modules.core.spinner")

local function by_id(nodes, id)
  for _, node in ipairs(nodes or {}) do
    if node.id == id then return node end
  end
  return nil
end

return function(t)
  t.test("the frame is published to the host every frame", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "save", rect = rect.new(0, 0, 100, 30), label = "Save" })
      widgets.checkbox(ui, { id = "strict", rect = rect.new(0, 40, 200, 26),
        value = true, label = "Strict mode" })
      field.widget(ui, { id = "name", rect = rect.new(0, 80, 200, 30), value = "hello",
        label = "Name" })
    end)
    s:frame()
    t.ok(s.backend.accessibility ~= nil, "the backend received a tree")
    t.eq(by_id(s.backend.accessibility, "save").role, "button")
    t.eq(by_id(s.backend.accessibility, "strict").value, true)
    t.eq(by_id(s.backend.accessibility, "name").value, "hello")
    t.eq(by_id(s.backend.accessibility, "name").label, "Name")
  end)

  t.test("focus travels with the tree", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "a", rect = rect.new(0, 0, 100, 30), label = "A" })
      widgets.button(ui, { id = "b", rect = rect.new(0, 40, 100, 30), label = "B" })
    end)
    s:frame()
    s:click("b")
    s:frame()
    t.eq(s.backend.accessibility_focus, "b")
    t.eq(by_id(s.backend.accessibility, "b").focused, true)
    t.eq(by_id(s.backend.accessibility, "a").focused, false)
  end)

  t.test("a ranged value publishes its bounds and step", function()
    local s = helpers.screen(function(ui)
      widgets.slider(ui, { id = "volume", rect = rect.new(0, 0, 200, 24), value = 0.5, min = 0, max = 2,
        step = 0.25, label = "Volume" })
      spinner.widget(ui, { id = "workers", rect = rect.new(0, 40, 120, 30), value = 4, min = 1, max = 16 })
      widgets.button(ui, { id = "save", rect = rect.new(0, 80, 100, 30), label = "Save" })
    end)
    s:frame()
    local volume = by_id(s.backend.accessibility, "volume")
    t.near(volume.value, 0.5, 1e-9)
    t.eq(volume.min, 0)
    t.eq(volume.max, 2)
    t.eq(volume.step, 0.25)
    local workers = by_id(s.backend.accessibility, "workers")
    t.eq(workers.value, 4)
    t.eq(workers.min, 1)
    t.eq(workers.max, 16)
    t.eq(workers.step, 1)
    t.eq(by_id(s.backend.accessibility, "save").min, nil, "a button has no range")
  end)

  t.test("a host can opt out of the per-frame publish", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "a", rect = rect.new(0, 0, 100, 30), label = "A" })
    end, { accessibility = false })
    s:frame()
    t.eq(s.backend.accessibility, nil)
  end)
end
