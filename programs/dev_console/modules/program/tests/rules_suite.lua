-- Runs on the test worker thread; it must not touch graphics or input.
-- Rules are tested with data written here, so a content change cannot break this suite
-- and this suite cannot pass by accident of the content.
local Rules = require("modules.program.rules")

local BANDS = { { label = "none", upto = 0 }, { label = "some", upto = 5 }, { label = "lots" } }

return function(t)
  t.test("next_value clamps at both ends", function()
    t.eq(Rules.next_value(9, 5, 0, 10), 10)
    t.eq(Rules.next_value(1, -5, 0, 10), 0)
  end)
  t.test("a value gets the label of the first band that holds it", function()
    t.eq(Rules.label(0, BANDS), "none")
    t.eq(Rules.label(1, BANDS), "some")
    t.eq(Rules.label(5, BANDS), "some")
    t.eq(Rules.label(6, BANDS), "lots")
    t.eq(Rules.label(3, {}), "?", "no bands is an answer, not a crash")
  end)
end
