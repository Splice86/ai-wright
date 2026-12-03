local helpers = require("modules.core.spec.helpers")
local rect = require("modules.core.rect")
local scroll = require("modules.core.scroll")

return function(t)
  t.test("a wheel over a scroll area moves it", function()
    local s = helpers.screen(function(ui)
      scroll.area(ui, { id = "page", rect = rect.new(0, 0, 300, 100), content_height = 600 })
      scroll.end_area(ui)
    end)
    s:frame()
    t.eq(s:zone("page") ~= nil, true)
    t.eq(s:zone("page").scrollable, true)
    -- `dy` is in notches, and positive means *up* (`Scroll:wheel` subtracts). A plan that says `dy: 600` is
    -- asking to scroll up six hundred notches, which clamps to the top -- the same picture as not scrolling,
    -- which is how this cost an hour.
    s.ui:queue_event({ type = "wheel", x = 150, y = 50, dx = 0, dy = -2 })
    s:frame(3)
    local state = scroll.of(s.ui, "page")
    t.eq(state.offset > 0, true)
    t.eq(state.offset <= state.max, true)
  end)

  t.test("a sideways wheel does not move a vertical scroll area", function()
    local s = helpers.screen(function(ui)
      scroll.area(ui, { id = "page", rect = rect.new(0, 0, 300, 100), content_height = 600 })
      scroll.end_area(ui)
    end)
    s:frame()
    s.ui:queue_event({ type = "wheel", x = 150, y = 50, dx = 3, dy = 0 })
    s:frame(3)
    t.eq(scroll.of(s.ui, "page").offset, 0)
  end)

  t.test("an animating scroll keeps the window awake until it settles", function()
    local s = helpers.screen(function(ui)
      scroll.area(ui, { id = "page", rect = rect.new(0, 0, 300, 100), content_height = 600 })
      scroll.end_area(ui)
    end)
    s:frame()
    t.eq(s.ui.wake_at, nil, "idle after the first frame")
    s.ui:queue_event({ type = "wheel", x = 150, y = 50, dx = 0, dy = -2 })
    s:frame(2)
    t.ok(s.ui.wake_at ~= nil, "the chase requests a frame")
    s:frame(60)
    t.eq(s.ui.wake_at, nil, "no wake once the offset has caught the target")
  end)

  -- A vertical view under fingers: where the offset ends after `moves`, from 1000.
  local function panned(moves)
    local s = helpers.screen(function(ui, program)
      local _, st = scroll.area(ui, { id = "list", rect = rect.new(0, 0, 300, 300), content_height = 3000 })
      ui.backend.pop_clip()
      program.offset = st.offset
    end, { program = {} })
    s:frame()
    local st = scroll.of(s.ui, "list")
    st.target, st.offset = 1000, 1000
    s:frame()
    for _, m in ipairs(moves) do s.ui:queue_event(m); s:frame() end
    return s.program.offset
  end
  local function finger(kind, id, x, y) return { type = kind, id = id, x = x, y = y, touch = true } end

  t.test("a vertical view follows vertical finger travel only, with the finger", function()
    t.eq(panned({ finger("touch_down", 1, 150, 150), finger("touch_move", 1, 150, 100) }), 1050, "up 50")
    t.eq(panned({ finger("touch_down", 1, 150, 150), finger("touch_move", 1, 200, 150) }), 1000,
      "sideways travel does not scroll it")
    t.eq(panned({ finger("touch_down", 1, 150, 150), finger("touch_move", 1, 200, 200) }), 950,
      "a diagonal moves it by its vertical part, the way the finger went")
  end)

  t.test("two fingers panning together move the view as far as one, not twice", function()
    t.eq(panned({ finger("touch_down", 1, 150, 150), finger("touch_down", 2, 170, 150),
      finger("touch_move", 1, 150, 140), finger("touch_move", 2, 170, 140),
      finger("touch_move", 1, 150, 100), finger("touch_move", 2, 170, 100) }), 1050)
  end)
end
