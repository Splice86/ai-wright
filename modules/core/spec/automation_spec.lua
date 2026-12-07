local helpers = require("modules.core.spec.helpers")
local automation = require("modules.core.automation")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local rect = require("modules.core.rect")

local ITEMS = {}
for index = 1, 6 do ITEMS[index] = { label = "row-" .. index } end

local function build(ui, program)
  if widgets.button(ui, { id = "go", rect = rect.new(10, 10, 100, 30), label = "Go" }) then
    program.clicks = program.clicks + 1
  end
  program.value = field.widget(ui, {
    id = "name", rect = rect.new(10, 50, 240, 30), value = program.value, label = "Name",
  })
  program.moved = program.moved
  local selected = list.widget(ui, {
    id = "rows", rect = rect.new(10, 90, 240, 180), items = ITEMS,
    selected = program.selected, row_height = 24,
    on_move = function(from, to) program.moved = { from, to } end,
  })
  program.selected = selected
end

local function make(program)
  local s = helpers.screen(build, { program = program })
  local bot = automation.new({
    ui = s.ui,
    build = function(ui) build(ui, program) end,
    dt = 1 / 60,
  })
  return s, bot
end

return function(t)
  t.test("click by id and by label", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    bot:click("#go")
    t.eq(program.clicks, 1)
    bot:click("label=Go")
    t.eq(program.clicks, 2)
    bot:click("Go")
    t.eq(program.clicks, 3, "a plain string is an id, then an exact label")
  end)

  t.test("type into a field found by role", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    bot:click("role=textbox")
    bot:type("hello")
    local ok, message = bot:check("#name", { value = "hello" })
    t.ok(ok, message)
    t.eq(program.value, "hello")
  end)

  t.test("keys carry modifiers", function()
    local program = { clicks = 0, value = "hello", selected = 1 }
    local _, bot = make(program)
    bot:click("#name")
    bot:key("a", { ctrl = true })
    bot:key({ key = "x", ctrl = true })
    t.eq(program.value, "", "select-all then cut")
  end)

  t.test("drag reorders the list by semantics", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    bot:drag("#rows:1", "#rows:4")
    t.ok(program.moved ~= nil)
    t.eq(program.moved[1], 1)
    t.eq(program.moved[2], 4)
  end)

  t.test("check reports failures instead of throwing", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    local ok, message = bot:check("#nothing", { exists = true })
    t.eq(ok, false)
    t.contains(message, "no element")
    local absent = bot:check("#nothing", { exists = false })
    t.eq(absent, true)
  end)

  t.test("check: a field may require that its text contains a part", function()
    local program = { clicks = 0, value = "reading 19.4 C", selected = 1 }
    local _, bot = make(program)
    local ok, message = bot:check("#name", { value = { contains = "19." } })
    t.ok(ok, message)
    ok, message = bot:check("#name", { value = { contains = "." }, role = "textbox" })
    t.ok(ok, "plain text, not a pattern: " .. tostring(message))
    ok, message = bot:check("#go", { label = { contains = "Go" } })
    t.ok(ok, message)
  end)

  t.test("check: contains that does not match says what was expected and found", function()
    local program = { clicks = 0, value = "reading 19.4 C", selected = 1 }
    local _, bot = make(program)
    local ok, message = bot:check("#name", { value = { contains = "21." } })
    t.eq(ok, false)
    t.contains(message, 'containing "21."')
    t.contains(message, '"reading 19.4 C"')
  end)

  t.test("check: contains on a value that is not text fails, naming the type", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    local ok, message = bot:check("#go", { disabled = { contains = "x" } })
    t.eq(ok, false)
    t.contains(message, "got boolean false")
    ok, message = bot:check("#name", { value = { contains = 19 } })
    t.eq(ok, false)
    t.contains(message, "contains needs text")
  end)

  t.test("check: a plain value is still an exact match", function()
    local program = { clicks = 0, value = "hello world", selected = 1 }
    local _, bot = make(program)
    t.ok(bot:check("#name", { value = "hello world" }))
    local ok, message = bot:check("#name", { value = "hello" })
    t.eq(ok, false)
    t.contains(message, "value expected hello, got hello world")
  end)

  t.test("check: an unknown operator is refused, not passed", function()
    local program = { clicks = 0, value = "hello", selected = 1 }
    local _, bot = make(program)
    local ok, message = bot:check("#name", { value = { containz = "hel" } })
    t.eq(ok, false)
    t.contains(message, "unknown operator 'containz'")
    t.contains(message, "known: contains")
    ok, message = bot:check("#name", { value = {} })
    t.eq(ok, false)
    t.contains(message, "empty expectation")
  end)

  t.test("describe is a JSON-ready map of the interface", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    local map = bot:describe()
    t.ok(map.width > 0)
    t.ok(#map.nodes > 0)
    local found = false
    for _, node in ipairs(map.nodes) do
      if node.id == "go" then found = true end
    end
    t.ok(found, "the map names every zone with a role")
  end)

  t.test("a screenshot goes through the host", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local s, bot = make(program)
    t.eq(bot:shot("/tmp/ai-wright-spec-shot.png"), true)
    t.eq(s.backend.captures[1], "/tmp/ai-wright-spec-shot.png")
  end)

  t.test("wait and until_true step deterministic frames", function()
    local program = { clicks = 0, value = "", selected = 1 }
    local _, bot = make(program)
    local before = bot.frame
    bot:wait(0.09)
    t.eq(bot.frame, before + 6)
    local ok = bot:until_true(function(b) return b.frame > before + 8 end, { max = 10 })
    t.ok(ok)
  end)

  t.test("a step without mods holds no modifiers from the step before", function()
    local seen = {}
    local s = helpers.screen(function(ui)
      ui:zone({ id = "pad", rect = rect.new(0, 0, 400, 300), role = "canvas" })
      if ui:is_pressed("pad") then seen[#seen + 1] = ui:mod_down("shift") end
    end)
    local bot = automation.new({ ui = s.ui, build = function(ui) s.build(ui, s.program) end })
    bot:step(1)
    local function last() return seen[#seen] end
    bot:click_at(50, 50, { mods = { shift = true } })
    t.eq(last(), true, "shift held for the step that asked")
    bot:click_at(60, 60)
    t.eq(last(), false, "click_at without mods")
    bot:click("#pad", { mods = { shift = true } })
    bot:click("#pad")
    t.eq(last(), false, "click without mods")
    bot:click_at(50, 50, { mods = { shift = true } })
    bot:drag({ x = 50, y = 50 }, { x = 100, y = 100 })
    t.eq(last(), false, "drag without mods")
    bot:key("a", { shift = true })
    bot:tap({ x = 50, y = 50 })
    t.eq(last(), false, "a tap after a shifted key")
    bot:click_at(50, 50, { mods = { shift = true } })
    bot:touch_drag({ x = 50, y = 50 }, { x = 100, y = 100 })
    t.eq(last(), false, "touch_drag")
  end)
end
