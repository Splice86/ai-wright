-- The on-demand contract: what asks for a frame, and what leaves the window idle.
--
-- These are the assertions that keep `love.run` from becoming a vsync heater. The clock is a
-- variable here, so a deadline is tested as arithmetic rather than by sleeping.

return function(t)
  local helpers = require("modules.core.spec.helpers")
  local field = require("modules.core.field")
  local dialog = require("modules.core.dialog")
  local rect = require("modules.core.rect")

  local function fake_clock()
    local now = 100
    return function() return now end, function(advance) now = now + advance end
  end

  t.test("a fresh Ui wants a first frame, then idles", function()
    local clock = fake_clock()
    local screen = helpers.screen(function() end, { clock = clock })
    t.ok(screen.ui:needs_frame(clock()), "the first frame must always draw")
    screen:frame()
    t.ok(not screen.ui:needs_frame(clock()), "a clean frame must leave the window idle")
  end)

  t.test("an input event invalidates the frame", function()
    local clock = fake_clock()
    local screen = helpers.screen(function() end, { clock = clock })
    screen:frame()
    screen.ui:queue_event({ type = "pointer_move", x = 3, y = 4 })
    t.ok(screen.ui:needs_frame(clock()), "queued input is a reason to draw")
    screen:frame()
    t.ok(not screen.ui:needs_frame(clock()))
  end)

  t.test("request_frame is a deadline, not a permanent redraw", function()
    local clock = fake_clock()
    local screen = helpers.screen(function() end, { clock = clock })
    screen:frame()
    screen.ui:request_frame(0.25)
    t.ok(not screen.ui:needs_frame(clock() + 0.10), "not due yet")
    t.ok(screen.ui:needs_frame(clock() + 0.30), "due after the requested delay")
  end)

  t.test("a focused field asks for the caret blink", function()
    local clock = fake_clock()
    local screen = helpers.screen(function(ui)
      field.widget(ui, { id = "name", rect = rect.new(0, 0, 200, 30), value = "abc" })
    end, { clock = clock })
    screen.ui:focus_on("name")
    screen:frame()
    t.ok(not screen.ui:needs_frame(clock() + 0.10))
    t.ok(screen.ui:needs_frame(clock() + 0.60), "the caret has to blink while focused")
  end)

  t.test("a toast wakes for its expiry, then stops", function()
    local clock, advance = fake_clock()
    local screen = helpers.screen(function(ui)
      dialog.toast(ui, { id = "saved", text = "Saved", seconds = 1 })
    end, { clock = clock })
    screen:frame()
    t.ok(screen.ui:needs_frame(clock() + 0.02), "the entrance is an animation, and it asks for frames")
    screen:frame(20)
    t.ok(not screen.ui:needs_frame(clock() + 0.5), "a live toast that has arrived does not need 60fps")
    t.ok(screen.ui:needs_frame(clock() + 1.1), "it must wake once to disappear")
    advance(1.1)
    screen:frame()
    t.ok(screen.ui:needs_frame(clock() + 0.02), "the fade-out asks for frames")
    screen:frame(20)
    t.ok(not screen.ui:needs_frame(clock()), "an expired toast leaves the window idle")
  end)

  t.test("an animation asks for the next frame until it settles", function()
    local clock = fake_clock()
    local screen = helpers.screen(function(ui)
      ui:animate("slide", 1, 16)
    end, { clock = clock })
    screen.ui.anims.slide = 0
    screen:frame()
    t.ok(screen.ui:needs_frame(clock() + 0.02), "a moving value is a reason to wake")
    for _ = 1, 120 do screen:frame() end
    t.ok(not screen.ui:needs_frame(clock()), "a settled value stops asking")
  end)

  -- An input handler's error must leave `loop.run` (and so reach `love.errorhandler`);
  -- swallowing it would leave a window that draws and ignores input with no symptom.
  t.test("an error in an input handler leaves loop.run instead of being swallowed", function()
    local loop = require("modules.core.loop")
    local saved = { event = love.event, handlers = love.handlers, timer = love.timer }
    local delivered = false
    love.timer = { getTime = function() return 0 end, sleep = function() end }
    love.event = {
      pump = function() end,
      poll = function()
        if delivered then return function() return nil end end
        delivered = true
        local sent = false
        return function()
          if sent then return nil end
          sent = true
          return "keypressed", "a", "a", false
        end
      end,
    }
    love.handlers = { keypressed = function() error("handler boom") end }
    local frames = 0
    local ok, err = pcall(loop.run, {
      -- Without the error the loop would draw; a drawn frame means the error was eaten.
      frame = function() frames = frames + 1 error("the loop kept going after the handler failed") end,
    })
    love.event, love.handlers, love.timer = saved.event, saved.handlers, saved.timer
    t.ok(not ok, "loop.run must not survive a failing handler")
    t.contains(tostring(err), "handler boom")
    t.eq(frames, 0)
  end)

  t.test("a quit event calls love.quit, and a love.quit that returns true cancels it", function()
    local loop = require("modules.core.loop")
    local saved = { event = love.event, handlers = love.handlers, timer = love.timer,
      graphics = love.graphics, quit = love.quit }
    local polls = 0
    love.timer = { getTime = function() return 0 end, sleep = function() end }
    love.graphics = { origin = function() end, clear = function() end, present = function() end }
    love.handlers = {}
    love.event = {
      pump = function() end,
      poll = function()
        polls = polls + 1
        local sent = false
        return function()
          if sent or polls > 2 then return nil end
          sent = true
          return "quit", polls == 2 and 3 or nil
        end
      end,
    }
    local asked, shut = 0, 0
    love.quit = function() asked = asked + 1 return asked == 1 end
    local frames = 0
    local ok, code = pcall(loop.run, {
      frame = function() frames = frames + 1 end,
      shutdown = function() shut = shut + 1 end,
    })
    love.event, love.handlers, love.timer = saved.event, saved.handlers, saved.timer
    love.graphics, love.quit = saved.graphics, saved.quit
    t.ok(ok, tostring(code))
    t.eq(asked, 2, "love.quit was asked on each quit event")
    t.eq(frames, 1, "the cancelled quit let the loop go on and draw")
    t.eq(shut, 1, "shutdown runs once, for the quit that was not cancelled")
    t.eq(code, 3, "the exit code is the quit event's")
  end)
end
