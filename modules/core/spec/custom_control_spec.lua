-- The "Writing your own control" example in docs/UI_REFERENCE.md, run as it is written.
--
-- The control and its test are read out of the document, not copied into this file: a guide
-- whose example has drifted from the API is worse than no guide, and this is what notices.

local fileio = require("modules.core.fileio")
local rect = require("modules.core.rect")

local MARKER = "<!-- example: custom-control -->"

--- The first two ```lua blocks after the marker: the control, then its test.
local function blocks()
  local doc = assert(fileio.read_all("docs/UI_REFERENCE.md"), "run the specs from the repository root")
  local at = assert(doc:find(MARKER, 1, true), "the guide lost its example marker")
  local found = {}
  local from = at
  for _ = 1, 2 do
    local open_start, open_end = doc:find("```lua\n", from, true)
    assert(open_start, "the guide's example has fewer than two lua blocks")
    local close_start, close_end = doc:find("\n```", open_end, true)
    found[#found + 1] = doc:sub(open_end + 1, close_start)
    from = close_end + 1
  end
  return found[1], found[2]
end

return function(t)
  local control_source, test_source = blocks()

  local function load_control()
    local chunk = assert(loadstring(control_source, "=UI_REFERENCE.md custom control"))
    return chunk()
  end

  t.test("the guide's control loads and is a widget function", function()
    local meter = load_control()
    t.eq(type(meter.widget), "function")
  end)

  t.test("the guide's own test passes, press-everything included", function()
    local meter = load_control()
    local chunk = assert(loadstring("local t, meter, rect = ...\n" .. test_source, "=UI_REFERENCE.md custom control test"))
    chunk(t, meter, rect)
  end)

  t.test("the meter's zones: the control owns focus, its parts point at it", function()
    local meter = load_control()
    local helpers = require("modules.core.spec.helpers")
    local s = helpers.screen(function(ui, program)
      local changed
      program.level, changed = meter.widget(ui, { id = "m", rect = rect.new(0, 0, 100, 20), value = program.level })
      if changed then program.changes = (program.changes or 0) + 1 end
    end, { program = { level = 1 } })
    s:frame()
    t.eq(s:zone("m").role, "slider")
    t.eq(s:zone("m").focusable, true)
    t.eq(s:zone("m:3").focus_target, "m")
    s:click("m:3")
    t.eq(s.program.level, 3)
    t.eq(s.ui.focus, "m", "clicking a segment focuses the meter")
    s:click("m:3")
    t.eq(s.program.level, 2, "the top lit segment turns itself off")
    s:key("right")
    s:key("right")
    s:key("right")
    s:key("right")
    t.eq(s.program.level, 5, "arrows step and clamp")
    t.eq(s.program.changes, 5, "a clamped step is not a change")
  end)
end
