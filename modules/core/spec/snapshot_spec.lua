-- The snapshot contract: what a view is allowed to assume, and what it must refuse.
local snapshot = require("modules.core.snapshot")

local function good()
  return {
    snapshot = 1,
    window = { title = "hello", width = 420, height = 140 },
    elements = {
      { kind = "label", id = "greeting", text = "hello, world!" },
      { kind = "button", id = "again", text = "Greet again" },
    },
  }
end

return function(t)
  t.test("a well-formed snapshot is accepted", function()
    local ok, why = snapshot.validate(good())
    t.eq(ok, true)
    t.eq(why, nil)
  end)

  t.test("a snapshot with no version is refused", function()
    local value = good()
    value.snapshot = nil
    local ok, why = snapshot.validate(value)
    t.eq(ok, false)
    t.eq(why:find("no version", 1, true) ~= nil, true)
  end)

  t.test("a version this view does not speak is refused, and named", function()
    local value = good()
    value.snapshot = 99
    local ok, why = snapshot.validate(value)
    t.eq(ok, false)
    t.eq(why:find("99", 1, true) ~= nil, true)
    t.eq(why:find("this view speaks", 1, true) ~= nil, true)
  end)

  t.test("an element with no id is refused -- it could not be automated", function()
    local value = good()
    value.elements[2].id = nil
    local ok, why = snapshot.validate(value)
    t.eq(ok, false)
    t.eq(why:find("has no id", 1, true) ~= nil, true)
  end)

  t.test("two elements with one id is refused", function()
    local value = good()
    value.elements[2].id = "greeting"
    local ok, why = snapshot.validate(value)
    t.eq(ok, false)
    t.eq(why:find("share the id", 1, true) ~= nil, true)
  end)

  t.test("an unknown kind is refused, not skipped", function()
    local value = good()
    value.elements[1].kind = "carousel"
    local ok, why = snapshot.validate(value)
    t.eq(ok, false)
    t.eq(why:find("carousel", 1, true) ~= nil, true)
  end)

  t.test("layout flows elements down the window, in order", function()
    local placed = snapshot.layout(good())
    t.eq(#placed.elements, 2)
    t.eq(placed.elements[1].id, "greeting")
    t.eq(placed.elements[2].id, "again")
    t.eq(placed.elements[1].rect.y < placed.elements[2].rect.y, true)
    t.eq(placed.elements[1].rect.w, 420 - 24)
    t.eq(placed.title, "hello")
  end)

  t.test("layout gives a button more room than a label", function()
    local placed = snapshot.layout(good())
    t.eq(placed.elements[2].rect.h > placed.elements[1].rect.h, true)
  end)

  t.test("layout survives a snapshot with no window", function()
    local value = good()
    value.window = nil
    local placed = snapshot.layout(value)
    t.eq(placed.title, "view")
    t.eq(placed.width, 420)
  end)

  t.test("layout asks the caller how tall a wrapped block is", function()
    local value = {
      snapshot = 1,
      elements = {
        { kind = "text",  id = "body",   text = "one two three four five" },
        { kind = "label", id = "status", text = "after" },
      },
    }
    local asked = {}
    local placed = snapshot.layout(value, {
      measure = function(text, width)
        asked[#asked + 1] = { text = text, width = width }
        return 80
      end,
    })
    t.eq(#asked, 1)
    t.eq(asked[1].text, "one two three four five")
    t.eq(asked[1].width, 420 - 24)
    t.eq(placed.elements[1].rect.h, 80)
    -- and the element after it is pushed down by the difference, which is the whole point
    t.eq(placed.elements[2].rect.y > placed.elements[1].rect.y + 80, true)
  end)

  t.test("a list is as tall as its rows when the caller knows the row height", function()
    -- The fixture: theme rows are 26px, taller than the layout's fixed height for a list of 24, so a label would be
    -- drawn in a box that clips it.
    local value = {
      snapshot = 1,
      elements = {
        { kind = "list",  id = "notes", items = { "a", "b", "c" } },
        { kind = "label", id = "status", text = "after" },
      },
    }
    local placed = snapshot.layout(value, { row_height = 26 })
    t.eq(placed.elements[1].rect.h, 78)
    t.eq(placed.elements[2].rect.y > placed.elements[1].rect.y + 78, true)
  end)

  t.test("without a row height, a list keeps the default", function()
    local value = { snapshot = 1, elements = { { kind = "list", id = "notes", items = { "a", "b", "c" } } } }
    t.eq(snapshot.layout(value).elements[1].rect.h, snapshot.HEIGHT.list)
  end)

  t.test("without a measure, layout keeps its fixed heights", function()
    local value = { snapshot = 1, elements = { { kind = "text", id = "body", text = "x" } } }
    local placed = snapshot.layout(value)
    t.eq(placed.elements[1].rect.h, snapshot.HEIGHT.text)
  end)

  t.test("the event a view sends has one shape", function()
    local event = snapshot.event("again", "activate")
    t.eq(event.id, "again")
    t.eq(event.kind, "activate")
    t.eq(event.value, nil)
  end)
end
