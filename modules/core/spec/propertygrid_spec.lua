local helpers = require("modules.core.spec.helpers")
local grid = require("modules.core.propertygrid")
local rect = require("modules.core.rect")

-- The example from the module's header, which is also the shape a program writes.
local function items()
  return {
    { kind = "section", label = "General" },
    { key = "name", label = "Name", kind = "text", value = "shopcart" },
    { key = "strict", label = "Strict mode", kind = "bool", value = true },
    { key = "mode", label = "Mode", kind = "choice", value = "grid",
      options = { { value = "grid", label = "Grid" }, { value = "list", label = "List" } } },
    { key = "workers", label = "Workers", kind = "number", value = 4, min = 1, max = 16, step = 1 },
    { key = "note", label = "Note", kind = "text", value = "", readonly = true },
  }
end

local function make(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    a.values, a.changed_key = grid.widget(ui, {
      id = "props",
      rect = opts.rect or rect.new(10, 10, 320, 320),
      row_height = opts.row_height or 30,
      items = opts.items or items(),
      on_change = function(key, value)
        a.events = a.events or {}
        a.events[#a.events + 1] = { key = key, value = value }
      end,
    })
  end, { program = program })
end

--- The zones this frame actually registered. `find_zone` falls back to the previous frame on
--- purpose, so questions about "what was drawn" have to read the frame's own list.
local function has_zone(s, id)
  for _, zone in ipairs(s.ui.zones) do
    if zone.id == id then return true end
  end
  return false
end

local function count_rows(s)
  local count = 0
  for _, zone in ipairs(s.ui.zones) do
    if type(zone.id) == "string" and zone.id:match("^props:row:") then count = count + 1 end
  end
  return count
end

local function printed(s, needle)
  for _, op in ipairs(s.backend.log) do
    if op.op == "print" and type(op.text) == "string" and op.text:find(needle, 1, true) then
      return true
    end
  end
  return false
end

return function(t)
  t.test("every kind draws its row and a stable editor zone", function()
    local s = make({})
    s:frame()
    -- Row zones exist for keyed rows, and the editor under each one carries the plain id.
    t.ok(has_zone(s, "props:row:name"), "text row")
    t.eq(s.ui:find_zone("props:name").role, "textbox")
    t.ok(has_zone(s, "props:row:strict"), "bool row")
    t.eq(s.ui:find_zone("props:strict").role, "checkbox")
    t.ok(has_zone(s, "props:row:mode"), "choice row")
    t.eq(s.ui:find_zone("props:mode").role, "combobox")
    t.ok(has_zone(s, "props:row:workers"), "number row")
    t.eq(s.ui:find_zone("props:workers").role, "spinbutton")
    t.ok(has_zone(s, "props:row:note"), "readonly row")
    t.eq(s.ui:find_zone("props:note").role, "text")
  end)

  t.test("values are adopted from the items on first sight", function()
    local program = {}
    local s = make(program)
    s:frame()
    t.eq(program.values.name, "shopcart")
    t.eq(program.values.strict, true)
    t.eq(program.values.mode, "grid")
    t.eq(program.values.workers, 4)
    t.eq(program.values.note, "")
    t.ok(program.values == grid.values(s.ui, "props"), "the same table every frame")
    t.eq(program.changed_key, nil, "nothing changed on the first frame")
  end)

  t.test("typing into a text row edits the value and reports the key", function()
    local program = {}
    local s = make(program)
    s:frame()
    s:click("props:name")
    t.eq(s.ui.focus, "props:name")
    s:key("end")
    s:type("x")
    t.eq(program.values.name, "shopcartx")
    t.eq(program.changed_key, "name")
    t.eq(#program.events, 1)
    t.eq(program.events[1].key, "name")
    t.eq(program.events[1].value, "shopcartx")
    s:frame()
    t.eq(program.changed_key, nil, "a quiet frame reports no key")
  end)

  t.test("values can be written from code, and reset back to the items", function()
    local program = {}
    local s = make(program)
    s:frame()
    grid.set(s.ui, "props", "workers", 9)
    s:frame()
    t.eq(program.values.workers, 9, "the row follows the model")
    s:click("props:workers:inc")
    t.eq(program.values.workers, 10, "and keeps editing from there")
    grid.reset(s.ui, "props")
    s:frame()
    t.eq(program.values.workers, 4, "a reset re-adopts the item's value")
  end)

  t.test("toggling a bool row flips it", function()
    local program = {}
    local s = make(program)
    s:frame()
    s:click("props:strict")
    t.eq(program.values.strict, false)
    t.eq(program.changed_key, "strict")
    t.eq(program.events[1].value, false)
    s:click("props:strict")
    t.eq(program.values.strict, true)
    t.eq(program.changed_key, "strict")
    t.eq(#program.events, 2, "on_change fires once per edit")
    t.eq(program.events[2].value, true)
  end)

  t.test("a choice row opens a popup and takes the picked option", function()
    local program = {}
    local s = make(program)
    s:frame()
    t.ok(not s.ui:layer_open("select:props:mode"))
    s:click("props:mode")
    t.ok(s.ui:layer_open("select:props:mode"), "the popup belongs to the row's editor")
    s:click("props:mode:option:2")
    t.eq(program.values.mode, "list")
    t.eq(program.changed_key, "mode")
    t.eq(program.events[1].value, "list")
  end)

  t.test("stepping a number row uses the spinner", function()
    local program = {}
    local s = make(program)
    s:frame()
    s:click("props:workers:inc")
    t.eq(program.values.workers, 5)
    t.eq(program.changed_key, "workers")
    t.eq(program.events[1].value, 5)
    s:click("props:workers:dec")
    s:click("props:workers:dec")
    t.eq(program.values.workers, 3)
    t.eq(program.changed_key, "workers")
  end)

  t.test("a section row is a heading with no editor", function()
    local program = {}
    local s = make(program)
    s:frame()
    local head = s.ui:find_zone("props:section:1")
    t.ok(head ~= nil, "the section registers itself")
    t.eq(head.role, "heading")
    t.eq(head.label, "General")
    t.eq(head.focusable, nil, "a heading is not a tab stop")
    t.ok(printed(s, "General"), "the heading is drawn")
    t.ok(not has_zone(s, "props:row:General"), "a section has no row zone")
    -- Clicking it focuses no editor, because there is nothing there to edit.
    s:click("props:section:1")
    t.eq(s.ui.focus, nil)
    t.eq(program.changed_key, nil)
  end)

  t.test("readonly rows display their value and refuse edits", function()
    local program = {}
    local s = make(program)
    s:frame()
    t.ok(printed(s, ""), "the readonly row draws something")
    t.eq(s.ui:find_zone("props:note").disabled, true)
    s:click("props:note")
    s:type("nope")
    t.eq(program.values.note, "", "a readonly text row ignores typing")
    t.eq(program.changed_key, nil)
  end)

  t.test("the readonly kind and unknown kinds both fall back to a value display", function()
    local program = {}
    local s = make(program, {
      items = {
        { key = "hash", label = "Hash", kind = "readonly", value = "deadbeef" },
        { key = "odd", label = "Odd", kind = "mystery", value = "42" },
      },
    })
    s:frame()
    t.eq(program.values.hash, "deadbeef")
    t.eq(s.ui:find_zone("props:hash").role, "text")
    t.eq(s.ui:find_zone("props:odd").role, "text")
    t.ok(printed(s, "deadbeef"), "the value is on screen")
    s:click("props:odd")
    s:type("!")
    t.eq(program.values.odd, "42", "an unknown kind cannot be typed into")
    t.eq(program.changed_key, nil)
  end)

  t.test("the values table wins once the items have been adopted", function()
    local program = {}
    local s = make(program)
    s:frame()
    program.values.name = "reloaded"
    s:frame()
    s:click("props:name")
    s:key("end")
    s:type("!")
    t.eq(program.values.name, "reloaded!", "the editor followed the table, not the item")
  end)

  t.test("a description makes its row taller and is drawn", function()
    local program = {}
    local s = make(program, {
      items = {
        { key = "name", label = "Name", kind = "text", value = "a",
          description = "Used for the window title." },
        { key = "strict", label = "Strict", kind = "bool", value = false },
      },
    })
    s:frame()
    t.ok(s.ui:find_zone("props:row:name").rect.h > 30, "the described row is taller than row_height")
    t.ok(printed(s, "Used for the window title."), "the description is drawn")
  end)

  t.test("only visible rows are drawn, and the wheel moves the window", function()
    local many = {}
    for index = 1, 12 do
      many[index] = { key = "r" .. index, label = "Row " .. index, kind = "text",
        value = "v" .. index }
    end
    local program = {}
    local s = make(program, { items = many, rect = rect.new(10, 10, 320, 200) })
    s:frame()
    local first_page = count_rows(s)
    t.ok(first_page < 12, "a 12-row grid in a 200px rect must not draw all 12: " .. first_page)
    t.ok(first_page >= 6, "but it should draw the whole page: " .. first_page)
    t.ok(has_zone(s, "props:row:r1"))

    s:move(100, 100)
    s:wheel(-2)
    local state = s.ui:state("props").scroll
    t.ok(state.target > 0, "the wheel scrolled the grid")
    s:frame(10)
    t.ok(state.offset > 0, "and the offset caught up: " .. tostring(state.offset))
    t.ok(not has_zone(s, "props:row:r1"), "the top row scrolled out and stopped being drawn")
    t.ok(has_zone(s, "props:row:r10"), "while the rows below came into view")
    t.ok(count_rows(s) < 12, "still only a page worth of rows")
    s:wheel(2)
    s:frame(20)
    t.near(state.offset, 0, 0.5, "the wheel back up returns to the top")
    t.ok(has_zone(s, "props:row:r1"))
  end)

  t.test("a grid with more rows than fit keeps the values of untouched rows", function()
    local many = {}
    for index = 1, 12 do
      many[index] = { key = "r" .. index, label = "Row " .. index, kind = "text",
        value = "v" .. index }
    end
    local program = {}
    local s = make(program, { items = many, rect = rect.new(10, 10, 320, 200) })
    s:frame()
    s:click("props:r2")
    s:key("end")
    s:type("!")
    t.eq(program.values.r2, "v2!")
    -- A row that scrolls out stops being drawn; its value must not go with it.
    s:move(100, 100)
    s:wheel(-2)
    s:frame(10)
    t.ok(not has_zone(s, "props:row:r2"), "row 2 is off screen")
    s:wheel(2)
    s:frame(10)
    t.ok(has_zone(s, "props:row:r2"), "and comes back")
    t.eq(program.values.r2, "v2!", "the row kept its value while it was off screen")
    s:click("props:r2")
    s:key("end")
    s:type("?")
    t.eq(program.values.r2, "v2!?", "and the editor still works after the round trip")
  end)

  t.test("a disabled grid shows values but edits nothing", function()
    local program = {}
    local s = helpers.screen(function(ui, a)
      a.values, a.changed_key = grid.widget(ui, {
        id = "props", rect = rect.new(10, 10, 320, 320), row_height = 30,
        items = items(), enabled = false,
        on_change = function(key, value)
          a.events = a.events or {}
          a.events[#a.events + 1] = { key = key, value = value }
        end,
      })
    end, { program = program })
    s:frame()
    t.eq(s.ui:find_zone("props:name").role, "text")
    s:click("props:name")
    s:type("zzz")
    t.eq(program.values.name, "shopcart")
    t.eq(program.changed_key, nil)
  end)
end
