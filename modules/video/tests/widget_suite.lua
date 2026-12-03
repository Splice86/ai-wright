-- The video widget on the headless backend, with a stand-in stream: what it draws in each
-- state, the fit, and the zone automation reads.
local Testkit = require("modules.core.dev.testkit")
local video = require("modules.video")

-- A stream with the three methods the widget reads.
local function stand_in(state, opts)
  opts = opts or {}
  local s = { label = "rtsp://***@cam/x", state = state, picture = opts.picture, reason = opts.reason }
  function s:image() return self.picture end
  function s:status() return { state = self.state, reason = self.reason } end
  function s:describe()
    if self.state == "playing" or self.state == "stalled" then return self.state .. " 160x90" end
    if self.reason then return self.state .. ": " .. self.reason end
    return self.state
  end
  return s
end

local function screen_for(stream, fit)
  local screen = Testkit.screen(function(ui)
    video.widget(ui, { id = "cam", rect = { x = 0, y = 0, w = 320, h = 320 }, stream = stream, fit = fit })
  end)
  return screen
end

local function ops(screen, kind)
  local out = {}
  for _, op in ipairs(screen.backend.log) do if op.op == kind then out[#out + 1] = op end end
  return out
end

local function fresh(screen)
  local log = screen.backend.log
  for i = #log, 1, -1 do log[i] = nil end
  screen.frame()
  return screen
end

return function(t)
  t.test("press everything", function()
    local result = Testkit.exercise(screen_for(stand_in("connecting")))
    t.ok(result.ok, result.message)
  end)

  t.test("a playing stream draws its frame, fitted, and says what it is", function()
    local stream = stand_in("playing", { picture = { width = 160, height = 90 } })
    local screen = fresh(screen_for(stream, "contain"))
    local img = ops(screen, "image")
    t.eq(#img, 1)
    t.eq(img[1].w, 320); t.eq(img[1].h, 180); t.eq(img[1].y, 70, "letterboxed, centred")
    t.eq(#ops(screen, "print"), 0, "no status text over a live picture")
    t.ok(screen.bot:check("#cam", { role = "image", value = "playing 160x90" }))
    t.eq(screen.bot:find("#cam").label, "rtsp://***@cam/x")
  end)

  t.test("cover fills the rect and is clipped to it", function()
    local stream = stand_in("playing", { picture = { width = 160, height = 90 } })
    local screen = fresh(screen_for(stream, "cover"))
    local img = ops(screen, "image")[1]
    t.near(img.w, 568.9, 0.1); t.eq(img.h, 320)
  end)

  t.test("before the first frame: connecting", function()
    local screen = fresh(screen_for(stand_in("connecting")))
    t.eq(#ops(screen, "image"), 0)
    local printed = ops(screen, "print")
    t.eq(printed[1].text, "connecting\u{2026}")
    t.ok(screen.bot:check("#cam", { value = "connecting" }))
  end)

  t.test("offline shows the reason", function()
    local screen = fresh(screen_for(stand_in("offline", { reason = "connection refused" })))
    t.contains(ops(screen, "print")[1].text, "offline: connection refused")
    t.ok(screen.bot:check("#cam", { value = "offline: connection refused" }))
  end)

  t.test("a stalled stream keeps its last frame with the state over it", function()
    local stream = stand_in("stalled", { picture = { width = 160, height = 90 } })
    local screen = fresh(screen_for(stream))
    t.eq(#ops(screen, "image"), 1)
    t.contains(ops(screen, "print")[1].text, "stalled")
  end)

  t.test("no stream at all is a placeholder, not an error", function()
    local screen = fresh(screen_for(nil))
    t.ok(screen.bot:check("#cam", { value = "no stream" }))
  end)
end
