-- One live check of camera.snapshot (and the JPEG the model would get) against a real camera.
-- Skipped unless CAM_HOST, CAM_PATH (the RTSP stream path), CAM_USER and CAM_PASS are set.
-- The URL is built here from the environment and is never written anywhere. Run it alone:
--   CAM_HOST=... CAM_PATH=... CAM_USER=... CAM_PASS=... love . --test modules.rules.tests.live_camera_suite
local Jobs = require("modules.core.jobs")
local Actions = require("modules.rules.actions")
local Camera = require("modules.rules.library.camera")
local Image = require("modules.rules.library.image")
local Runner = require("modules.rules.runner")

local function has_ffmpeg()
  local ok = os.execute("command -v ffmpeg >/dev/null 2>&1")
  return ok == true or ok == 0
end

local function wait(jobs, h, seconds)
  local start = os.time()
  while not h.done and os.time() - start < seconds do
    jobs:update()
    if h.poll then h:poll(os.time()) end
    if love.timer then love.timer.sleep(0.02) end
  end
  return h.done
end

return function(t)
  t.test("a frame from a real camera, and its JPEG", function()
    local user, pass = os.getenv("CAM_USER"), os.getenv("CAM_PASS")
    local host, path = os.getenv("CAM_HOST"), os.getenv("CAM_PATH")
    if not (user and pass and user ~= "") then return t.skip("CAM_USER / CAM_PASS are not set") end
    if not (host and path and host ~= "") then return t.skip("CAM_HOST / CAM_PATH are not set") end
    if not has_ffmpeg() then return t.skip("ffmpeg is not installed") end
    require("love.timer")
    require("love.image")
    local jobs = Jobs.new({ threads = 2 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local registry = Actions.new()
    t.ok(Camera.install(registry, { jobs = jobs, cameras = {
      site = { url = "rtsp://" .. user .. ":" .. pass .. "@" .. host .. ":554/" .. path, width = 640, height = 360 } } }))
    local h = registry:spec("camera.snapshot").start({ camera = "site", width = 640 }, { now = os.time() })
    t.ok(h, "started")
    t.ok(wait(jobs, h, 25), "a frame in 25 s")
    t.ok(h.ok, h.error and h.error.message)
    local frame = h.result
    t.eq(frame.width, 640); t.eq(frame.height, 360)
    t.eq(select(1, frame.image:getDimensions()), 640)
    local summary = Runner.summary(frame)
    t.ok(not summary:find(pass, 1, true), "no password in the summary")
    local encoded = Image.encoder(jobs)(frame, { quality = 70 })
    t.ok(wait(jobs, encoded, 10), "encoded")
    t.ok(encoded.ok, encoded.error and encoded.error.message)
    t.eq(encoded.result.mime, "image/jpeg")
    t.ok(encoded.result.bytes > 1000, "a real JPEG: " .. tostring(encoded.result.bytes) .. " bytes")
    print(string.format("live camera: %s -> %dx%d frame, JPEG %d bytes (%d base64)", host, frame.width, frame.height,
      encoded.result.bytes, #encoded.result.base64))
    jobs:shutdown()
  end)
end
