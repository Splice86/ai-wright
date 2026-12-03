-- field -- a multiline field scrolls under the wheel, and keeps following the caret otherwise.
--
-- A multiline field scrolls itself two ways. Following the caret alone (`scroll_y` recomputed from the caret
-- every frame) is right while typing and useless for reading: a composer holding more lines than its box could
-- only be re-read by arrowing through it. So the wheel also moves the view, and the two behaviours have to
-- coexist -- which is the whole difficulty, and the reason for most of these cases:
--
--   * following the caret unconditionally would undo a wheel scroll on the very next frame;
--   * following nothing would lose the caret while typing;
--   * so "follow" is remembered, cleared by a wheel and set again when the caret is back in view.
--
-- Wheel deltas are answered per zone (`ui:wheel_delta(id)`), so a wheel over something else must not move the
-- field. That is a case here too, because it is the one that would leak across a window.

local helpers = require("modules.core.spec.helpers")
local field = require("modules.core.field")
local rect = require("modules.core.rect")

return function(t)
  local LINES = 20
  local text = {}
  for i = 1, LINES do text[i] = "line " .. i end
  text = table.concat(text, "\n")

  --- A field boxed at five lines' worth, holding twenty. `tail` puts the caret at the end, which is where a
  --- field that follows the caret starts.
  local function screen(opts)
    opts = opts or {}
    local box = rect.new(10, 10, 400, 16 * 5)
    return helpers.screen(function(ui)
      field.widget(ui, {
        id = "f", rect = box, multiline = true, wrap = true,
        value = opts.value or text,
      })
    end)
  end

  t.test("the caret decides the view while typing", function()
    local s = screen()
    s:frame()
    local state = s.ui:state("f")
    -- Nothing has scrolled and the caret is in view, so the field is following it. That is the default, and it is
    -- reached by the first frame's own check rather than by being pre-set.
    -- Unset means "follow": the flag only ever records leaving, so a field nobody has scrolled is following.
    t.ok(state.follow_caret == nil or state.follow_caret == true, "an untouched field follows its caret")
    t.ok((state.scroll_y or 0) >= 0, "an offset is never negative")
  end)

  t.test("the wheel moves the view", function()
    local s = screen()
    s:frame()
    -- Put the pointer over the field, so `wheel_delta` answers for this zone.
    s:move(100, 40)
    s:frame()
    -- A field that has never been scrolled is pinned to a caret at the end of the text, so the view is already at
    -- its maximum and a downward wheel can only clamp. The case that matters is the reader's: wheel *up* to see
    -- what is above.
    local before = s.ui:state("f").scroll_y or 0
    t.ok(before > 0, "the view starts at the bottom of a long value")
    s:wheel(-3)
    local after = s.ui:state("f").scroll_y or 0
    t.ok(after < before, "wheeling up moves the view toward the start")
    t.eq(s.ui.wheel_id, "f", "and the field was the zone it reached")
    t.eq(s.ui:state("f").follow_caret, false, "and it stopped following the caret, or the next frame undoes it")
  end)

  t.test("a scrolled view stays scrolled on the next frame", function()
    -- This guards against recomputing the follow every frame, which pulls the view straight back.
    local s = screen()
    s:frame()
    s:move(100, 40)
    s:frame()
    s:wheel(3)
    local scrolled = s.ui:state("f").scroll_y or 0
    s:frame()
    t.eq(s.ui:state("f").scroll_y, scrolled, "a frame that changed nothing must not move the view")
  end)

  t.test("the view never scrolls past the ends", function()
    local s = screen()
    s:frame()
    s:move(100, 40)
    s:frame()
    for _ = 1, 40 do s:wheel(-10) end
    local state = s.ui:state("f")
    t.eq(state.scroll_y, 0, "wheeled all the way up, the first line is the top")
    for _ = 1, 80 do s:wheel(10) end
    -- Down again: it stops at the bottom, and the bottom is a real number rather than zero -- asserted as "at the
    -- clamp" by wheeling once more and requiring no change, which does not depend on the face's height.
    local at_bottom = s.ui:state("f").scroll_y
    t.ok(at_bottom > 0, "the last line is not the top of the view")
    s:wheel(10)
    t.eq(s.ui:state("f").scroll_y, at_bottom, "and it does not go past it")
  end)

  t.test("a wheel over another zone leaves the field alone", function()
    local s = screen()
    s:frame()
    s:move(100, 40)
    s:frame()
    s:wheel(3)
    local scrolled = s.ui:state("f").scroll_y or 0
    -- Move the pointer off the field, then wheel again: the field is no longer the zone under the pointer.
    s:move(800, 500)
    s:frame()
    s:wheel(3)
    t.eq(s.ui:state("f").scroll_y, scrolled, "a wheel somewhere else is somebody else's")
  end)

  t.test("setting a value resets the view and follows again", function()
    local s = screen()
    s:frame()
    s:move(100, 40)
    s:frame()
    s:wheel(3)
    t.eq(s.ui:state("f").follow_caret, false)
    field.set(s.ui, "f", "one\ntwo")
    local state = s.ui:state("f")
    t.eq(state.scroll_y, 0, "a new value starts at the top")
    t.eq(state.follow_caret, true, "and the caret owns the view again")
  end)
end
