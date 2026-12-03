-- camera.snapshot: one frame from a named camera (modules/video), on a worker thread.
--
--   Camera.install(registry, { jobs = jobs, cameras = {
--     site = { url = "rtsp://" .. user .. ":" .. pass .. "@192.168.1.64:554/stream", width = 640, height = 360 },
--   } })
--
-- Inputs: camera (a name in `cameras`, required), width, height (default the camera's; a
-- width alone keeps the camera's shape). Output: { image = ImageData, width, height, camera }.
-- The image stays an ImageData: it is encoded to JPEG or PNG only by a step that sends it
-- somewhere (llm.ask, agent.ask). The URL, with its password, is in the program's config table
-- (built from modules/secrets), never in a flow, a trace or a log.
--
-- opts.snapshot(jobs, opts) replaces modules.video's snapshot (a test passes a fake that
-- returns a job-like { done, ok, result = { width, height, data } }).
--
-- Boundaries: an adapter over modules.video and jobs. No love.*.
local Actions = require("modules.rules.actions")

local Camera = {}

--- Register camera.snapshot. Returns true, or false and why it is not available.
function Camera.install(registry, opts)
  opts = opts or {}
  local snapshot = opts.snapshot
  if not snapshot then
    local ok, video = pcall(require, "modules.video")
    if not ok then
      registry:unavailable("camera.snapshot", "modules/video is not installed")
      return false, "modules/video is not installed"
    end
    snapshot = video.snapshot
  end
  local cameras = opts.cameras or {}
  if next(cameras) == nil then
    registry:unavailable("camera.snapshot", "no cameras configured (camera = { cameras = { name = { url, width, height } } })")
    return false, "no cameras configured"
  end
  local jobs = opts.jobs
  if not jobs and not opts.snapshot then
    registry:unavailable("camera.snapshot", "a camera needs jobs (a modules.core.jobs)")
    return false, "no jobs"
  end
  local names = {}
  for name in pairs(cameras) do names[#names + 1] = name end
  table.sort(names)

  registry:define("camera.snapshot", {
    description = "Take one picture from a camera (" .. table.concat(names, ", ") .. ").",
    async = true,
    inputs = { camera = { type = "string", required = true, description = table.concat(names, ", ") },
      width = { type = "number" }, height = { type = "number" } },
    outputs = { image = "the picture (an ImageData)", width = "pixels", height = "pixels", camera = "its name" },
    start = function(input)
      local cam = cameras[input.camera]
      if not cam then return nil, "no camera " .. tostring(input.camera) .. " (there are " .. table.concat(names, ", ") .. ")" end
      local width = tonumber(input.width) or cam.width or 640
      local height = tonumber(input.height)
      if not height then
        local cw, ch = cam.width or 16, cam.height or 9
        height = tonumber(input.width) and math.floor(width * ch / cw / 2 + 0.5) * 2 or (cam.height or math.floor(width * 9 / 16))
      end
      local args = {}
      for key, value in pairs(cam) do args[key] = value end
      args.width, args.height = math.floor(width), math.floor(height)
      local job = snapshot(jobs, args, { timeout = opts.timeout or 20 })
      if not job then return nil, "the snapshot did not start" end
      local h = Actions.handle({ job = job })
      function h:poll()
        if not job.done then return end
        local result = job.result
        if job.ok and type(result) == "table" and not result.error and result.data then
          self:finish({ image = result.data, width = result.width, height = result.height, camera = input.camera })
        else
          self:fail("camera", (type(result) == "table" and result.error) or tostring(job.error or "no picture"))
        end
      end
      function h:cancel() if jobs and jobs.cancel then jobs:cancel(job) end end
      h:poll()
      return h
    end,
  })
  return true
end

return Camera
