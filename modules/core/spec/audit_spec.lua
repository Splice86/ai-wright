local helpers = require("modules.core.spec.helpers")
local Audit = require("modules.core.audit")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local rect = require("modules.core.rect")

return function(t)
  t.test("records a click, typed text and a key as semantic steps", function()
    local name = ""
    local clicked = false
    local screen = helpers.screen(function(ui)
      name = field.widget(ui, { id = "name", rect = rect.new(20, 20, 240, 30), value = name })
      clicked = widgets.button(ui, { id = "save", label = "Save", rect = rect.new(20, 60, 120, 30) }) or clicked
    end)
    local audit = Audit.new({ ui = screen.ui, program = "spec" })
    audit:install()
    screen:frame()
    screen:click("name")
    screen:type("Ada")
    screen:click("save")
    screen:key("enter")
    screen:frame()

    local plan = audit:plan()
    local actions = {}
    for _, step in ipairs(plan.steps) do actions[#actions + 1] = step.action end
    t.contains(table.concat(actions, ","), "click")
    t.contains(table.concat(actions, ","), "type")
    t.ok(clicked, "the button was actually clicked")
    local found_type = false
    for _, step in ipairs(audit.steps) do
      if step.action == "type" and step.text == "Ada" then found_type = true end
    end
    t.ok(found_type, "the typed text was recorded")
  end)

  t.test("writes JSONL and a drive plan", function()
    local screen = helpers.screen(function(ui)
      widgets.button(ui, { id = "go", label = "Go", rect = rect.new(10, 10, 80, 30) })
    end)
    local audit = Audit.new({ ui = screen.ui, program = "spec" })
    audit:install()
    screen:frame()
    screen:click("go")
    local dir = helpers.tmp_path("audit")
    require("modules.core.fileio").ensure_dir(dir)
    t.eq(audit:write(dir .. "/audit.jsonl"), true)
    local saved, plan = audit:save_plan(dir .. "/plan.json")
    t.eq(saved, true)
    t.ok(plan and plan.steps and #plan.steps >= 1)
    t.contains(require("modules.core.fileio").read_all(dir .. "/audit.jsonl"), '"action":"click"')
  end)
  t.test("an accessibility value set on a password field is redacted; others go through the redactor", function()
    local secret, name = "", ""
    local screen = helpers.screen(function(ui)
      secret = field.widget(ui, { id = "pw", rect = rect.new(20, 20, 240, 30), value = secret, password = true })
      name = field.widget(ui, { id = "name", rect = rect.new(20, 60, 240, 30), value = name })
    end)
    local audit = Audit.new({ ui = screen.ui, redact = function(kind, text, id)
      if kind == "value" and id == "name" then return "[name]" end
      return text
    end })
    audit:install()
    screen:frame()
    screen.ui:action("pw", "set_value", "hunter2")
    screen.ui:action("name", "set_value", "Ada")
    screen:frame()
    local values = {}
    for _, step in ipairs(audit.steps) do
      if step.action == "a11y" then values[step.target] = step.value end
    end
    t.eq(values.pw, "<redacted>")
    t.eq(values.name, "[name]")
    local encoded = ""
    for _, step in ipairs(audit.steps) do encoded = encoded .. require("modules.core.json").encode(step) end
    t.ok(not encoded:find("hunter2", 1, true), "the password is nowhere in the audit")
  end)

  t.test("the step list is bounded", function()
    local screen = helpers.screen(function() end)
    local audit = Audit.new({ ui = screen.ui, max_steps = 5 })
    for index = 1, 12 do audit:mark("program", "n" .. index) end
    t.eq(#audit.steps, 5)
    t.eq(audit.steps[5].name, "n12", "the newest step is kept")
    t.eq(audit.steps[1].name, "n8", "the oldest steps are dropped")
    t.eq(audit.dropped, 7)
    t.eq(Audit.new({ ui = screen.ui }).max_steps, 10000, "a default cap")
  end)
end
