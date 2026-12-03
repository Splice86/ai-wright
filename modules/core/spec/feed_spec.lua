local helpers = require("modules.core.spec.helpers")
local Testkit = require("modules.core.dev.testkit")
local feed = require("modules.core.feed")
local scroll = require("modules.core.scroll")
local rect = require("modules.core.rect")

local VIEW = rect.new(10, 10, 300, 100)

local function entries(count, start)
  local out = {}
  for index = 1, count do
    local n = (start or 0) + index
    out[#out + 1] = { id = n, text = "line " .. n, time = n }
  end
  return out
end

local function screen(program, extra)
  return helpers.screen(function(ui, a)
    local o = { id = "log", rect = VIEW, entries = a.entries, now = a.now, clickable = a.clickable,
      timestamps = a.timestamps }
    for key, value in pairs(extra or {}) do o[key] = value end
    a.clicked, a.following = feed.widget(ui, o)
    if a.clicked then a.last_clicked = a.clicked end
  end, { program = program })
end

local function prints(s)
  local out = {}
  for _, op in ipairs(s.backend.log) do
    if op.op == "print" then out[#out + 1] = op end
  end
  return out
end

local function last_print_y(s, wanted)
  local y = nil
  for _, op in ipairs(prints(s)) do if op.text == wanted then y = op.y end end
  return y
end

local function wheel_over(s, dy)
  s:move(VIEW.x + 50, VIEW.y + 50)
  s:wheel(dy)
  s:frame(40)
end

return function(t)
  t.test("content shorter than the view sits at the bottom and does not scroll", function()
    local program = { entries = entries(2) }
    local s = screen(program)
    s:frame()
    local y_newest = last_print_y(s, "line 2")
    t.ok(y_newest > VIEW.y + VIEW.h / 2, "the newest line is at the bottom of the view")
    t.ok(last_print_y(s, "line 1") < y_newest, "older lines above it")
    local state = scroll.of(s.ui, "log")
    for _ = 1, 3 do wheel_over(s, 3) wheel_over(s, -3) end
    t.eq(state.offset, 0, "the wheel moves nothing")
    t.eq(state.max, 0)
    s.backend.clear_log()
    s:frame()
    t.eq(last_print_y(s, "line 2"), y_newest, "and the lines did not move")
    t.ok(program.following)
    for _, op in ipairs(s.backend.log) do
      t.ok(not (op.op == "rect" and op.w == 6), "no scrollbar thumb")
    end
  end)

  t.test("it starts at the bottom of a long log and follows new entries", function()
    local program = { entries = entries(40) }
    local s = screen(program)
    s:frame()
    local state = scroll.of(s.ui, "log")
    t.eq(state.offset, state.max, "no scroll down from the top on the first frame")
    t.ok(state.max > 0)
    for _, entry in ipairs(entries(3, 40)) do program.entries[#program.entries + 1] = entry end
    s:frame(60)
    t.near(state.offset, state.max, 0.5, "followed the new entries")
    t.ok(last_print_y(s, "line 43") ~= nil, "the newest is drawn")
    t.ok(program.following)
  end)

  t.test("scrolling up stops following; scrolling back to the bottom resumes", function()
    local program = { entries = entries(40) }
    local s = screen(program)
    s:frame()
    local state = scroll.of(s.ui, "log")
    wheel_over(s, 2)
    t.ok(not program.following, "scrolled up")
    local held = state.offset
    t.ok(held < state.max)
    for _, entry in ipairs(entries(5, 40)) do program.entries[#program.entries + 1] = entry end
    s:frame(40)
    t.near(state.offset, held, 0.5, "a new entry does not pull the reader down")
    wheel_over(s, -50)
    t.ok(program.following, "back at the bottom")
    program.entries[#program.entries + 1] = { id = 99, text = "line 99", time = 99 }
    s:frame(40)
    t.near(state.offset, state.max, 0.5, "following again")
  end)

  t.test("entries fade with age on the clock the program passes, and expire at alpha 0", function()
    local program = { entries = { { id = 1, text = "old", time = 0 }, { id = 2, text = "new", time = 9 } }, now = 10 }
    local s = screen(program, { fade_after = 5, fade_over = 4 })
    local alphas = {}
    local stub = s.backend
    local print = stub.print
    stub.print = function(content, x, y)
      alphas[content] = stub.color[4] or 1
      return print(content, x, y)
    end
    s:frame()
    t.near(alphas.new, 1, 1e-9, "young entries are opaque")
    t.eq(alphas.old, nil, "ten seconds old: past its fade, so gone")
    alphas = {}
    program.now = 6
    s:frame()
    t.near(alphas.old, 0.75, 1e-9, "a quarter of the way through its fade")
    alphas = {}
    program.now = 20
    s:frame()
    t.eq(alphas.old, nil, "an expired entry is not drawn")
    t.eq(alphas.new, nil, "both have expired now")
    t.eq(#s.ui.zones, 1, "only the feed itself is a zone")
    program.now = 6
    s:frame()
    t.ok(s.ui.wake_at ~= nil, "a fading entry asks for frames")
  end)

  t.test("a fade floor keeps old entries readable", function()
    t.eq(feed.alpha(100, { fade_after = 12, fade_over = 20, fade_floor = 0.6 }), 0.6)
    t.eq(feed.alpha(1, { fade_after = 12 }), 1)
    t.eq(feed.alpha(nil, { fade_after = 12 }), 1, "an entry with no time never fades")
    t.eq(feed.alpha(5, {}), 1)
  end)

  t.test("clickable entries are rows that return their id", function()
    local program = { entries = entries(3), clickable = true }
    local s = screen(program)
    s:frame()
    local zone = s:zone("log:2")
    t.eq(zone.role, "row")
    t.eq(zone.label, "line 2")
    s:click("log:2")
    t.eq(program.last_clicked, 2)
    local plain = screen({ entries = entries(3) })
    plain:frame()
    t.eq(plain:zone("log:2").role, "text", "not clickable: assertable text, not a row")
  end)

  t.test("timestamps are a column, from entry.stamp or format_time", function()
    local program = { entries = { { text = "alpha", time = 65 }, { text = "beta", stamp = "T+1" } }, timestamps = true }
    local s = screen(program)
    s:frame()
    local stamp, alpha_x
    for _, op in ipairs(prints(s)) do
      if op.text == "1:05" then stamp = op end
      if op.text == "alpha" then alpha_x = op.x end
    end
    t.ok(stamp, "the default stamp is m:ss")
    t.ok(alpha_x > stamp.x + 4 * 8, "text starts after the stamp column")
    t.ok(last_print_y(s, "T+1") ~= nil, "a precomputed stamp is used as given")
  end)

  t.test("long entries wrap, and the wrap width does not change when the bar appears", function()
    local long = string.rep("word ", 20)
    local program = { entries = { { id = 1, text = long } } }
    local s = screen(program)
    s:frame()
    local first = #prints(s)
    t.ok(first > 1, "wrapped")
    for _, entry in ipairs(entries(30, 1)) do program.entries[#program.entries + 1] = entry end
    s.backend.clear_log()
    scroll.of(s.ui, "log"):to(0)
    s.ui:state("log").follow = false
    s:frame(30)
    s.backend.clear_log()
    s:frame()
    local count = 0
    for _, op in ipairs(prints(s)) do if op.text:find("^word") then count = count + 1 end end
    t.eq(count, first, "the same lines with a bar as without")
  end)

  t.test("press everything", function()
    local program = { entries = entries(30), clickable = true, timestamps = true, now = 30 }
    local screen_ = Testkit.screen(function(ui, a)
      feed.widget(ui, { id = "log", rect = VIEW, entries = a.entries, now = a.now,
        clickable = true, timestamps = true, focusable = true, fade_after = 10, fade_over = 5 })
    end, { program = program })
    local result = Testkit.exercise(screen_)
    t.ok(result.ok, result.message)
    t.ok(result.controls > 0)
  end)
end
