-- The on-demand loop: draw when something changed, not every frame.
--
-- LÖVE's default `love.run` draws at vsync forever. For a client that is wrong: an idle window
-- should do no GPU work and approximately no CPU. This loop is what a ai-wright program needs and no more:
--
--   pump input -> poll/wait for the next event or deadline -> draw iff dirty -> present
--
-- The wake rate is capped at ~60Hz so input latency stays imperceptible. The *draw* rate is
-- whatever the program needs, which is usually zero. A clean frame costs a pump and a sleep; a dirty
-- frame costs one draw and one present.
--
-- The program is a table of methods, all optional except `frame`:
--
--   frame(now, dt)        draw one frame; `dt` is seconds since the last *draw*
--   needs_frame(now)      true when an animation, toast, caret or invalidation wants a frame
--   wait(ms)              block up to `ms` for I/O; returns true when data arrived
--   drain(budget)         read pending I/O; returns true when state changed
--   due(now)/pulse(now)   a retry or other clock-driven transition
--   timeout_ms(now)       override the 16ms wake cap (rare)
--   shutdown()            close a socket, stop a thread (after `love.quit`, if that does not cancel)
--   clear_color           {r, g, b, a}; defaults to black
--
-- The two rules that make it correct:
--   * any input event sets dirty, unconditionally;
--   * any byte read in `drain` sets dirty, because a stale screen has no symptom.
--
-- This file and `view.lua` call `love.*` directly: they are the host layer, not widgets. The rule "only
-- `backend/love.lua` says `love.`" holds for everything a widget touches.

local loop = {}

local WAKE_MS = 16
local DEBUG = os.getenv("AI_WRIGHT_LOOP_DEBUG") == "1"

function loop.run(program)
  assert(type(program) == "table" and type(program.frame) == "function",
    "modules.core.loop.run: program.frame(now, dt) is required")

  local dirty = true
  local last = love.timer.getTime()

  while true do
    love.event.pump()
    for name, a, b, c, d in love.event.poll() do
      if name == "quit" then
        -- As LÖVE's own `love.run`: `love.quit` handlers run (the dev layer stops its watchdog
        -- there), and one that returns true cancels the quit.
        if not (love.quit and love.quit()) then
          if program.shutdown then program:shutdown() end
          return a or 0
        end
      end
      local handler = love.handlers and love.handlers[name]
      -- No pcall: an error in an input handler must reach `love.errorhandler` (`view.install` makes that
      -- report and exit). Swallowing it left a window that drew and ignored input, with no symptom.
      -- (In a development run the handler is the dev layer's wrapper, which contains the program's error and
      -- records it: "When the program breaks" in docs/DEV_PLATFORM.md.)
      if handler then handler(a, b, c, d) end
      dirty = true
    end

    local now = love.timer.getTime()
    local timeout = dirty and 0 or (program.timeout_ms and program:timeout_ms(now) or WAKE_MS)

    if program.wait then
      -- `wait` must block up to `timeout` (poll(2), not a spin). A host with no socket yet
      -- sleeps inside its own wait; the loop does not add a second sleep on top.
      if program:wait(timeout) then dirty = true end
    elseif timeout > 0 then
      love.timer.sleep(math.min(timeout, WAKE_MS) / 1000)
    end

    if program.drain and program:drain(256) then dirty = true end

    if program.due and program:due(now) then
      if program.pulse then program:pulse(now) end
      dirty = true
    end

    if program.needs_frame and program:needs_frame(now) then dirty = true end

    if dirty then
      if DEBUG then io.stderr:write(string.format("draw %.3f\n", now)) end
      love.graphics.origin()
      local clear = program.clear_color or { 0, 0, 0, 1 }
      love.graphics.clear(clear[1], clear[2], clear[3], clear[4] or 1)
      program:frame(now, now - last)
      love.graphics.present()
      last = now
      dirty = false
    end
  end
end

loop.WAKE_MS = WAKE_MS

return loop
