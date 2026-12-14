-- film.export: renders frames to an MP4 through ffmpeg, a slice of work per update so the window stays alive.
-- Every frame is asked for by its number, so the result does not depend on how fast the machine is. Linux and
-- macOS (io.popen with a POSIX shell).
--
--   local export = assert(Export.new({ path = "out/a.mp4", width = 1920, height = 1080, fps = 30, frames = 900,
--     render = function(t, index) return canvas end }))      -- or: return nil, "why this frame cannot be drawn"
--   love.window.setVSync(0)                                  -- a hidden window would otherwise stall each update
--   function love.update() local status, why = export:step(0.5) end
--
-- The file appears at `path` only when it is complete and has every frame.
local Ffmpeg = require("modules.film.ffmpeg")

local Export = {}
Export.__index = Export

local function capture(command)
  local pipe = io.popen(command)
  if not pipe then return "" end
  local out = pipe:read("*a") or ""
  pipe:close()
  return out
end

local function has_sound(path)
  return capture("ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 " .. Ffmpeg.quote(path)):match("%d") ~= nil
end

--- opts: path, width, height, fps, frames, render; codec, preset, quality (see film.ffmpeg);
--- sounds = { { file = real path, from, length, at } } (a file with no audio stream is skipped).
function Export.new(opts)
  for _, key in ipairs({ "path", "width", "height", "fps", "frames", "render" }) do
    assert(opts[key], "Export.new needs " .. key)
  end
  local folder = opts.path:match("^(.*)/[^/]*$")
  if folder and folder ~= "" then os.execute("mkdir -p " .. Ffmpeg.quote(folder)) end
  local self = setmetatable({ opts = opts, path = opts.path, partial = opts.path .. ".part.mp4", index = 0,
    total = opts.frames }, Export)
  local o = {}
  for k, v in pairs(opts) do o[k] = v end
  o.path = self.partial
  local pipe, why = io.popen(Ffmpeg.shell(Ffmpeg.encode(o)), "w")
  if not pipe then return nil, why end
  self.pipe = pipe
  return self
end

--- Work for about `seconds`. Returns "running", "done", or "failed" and why.
function Export:step(seconds)
  if self.status then return self.status, self.why end
  local stop = love.timer.getTime() + (seconds or 0.5)
  repeat
    if self.index >= self.total then return self:finish() end
    local canvas, problem = self.opts.render(self.index / self.opts.fps, self.index)
    -- a video with a hole in it is worse than no video
    if not canvas then return self:fail(problem or ("frame " .. self.index .. " could not be drawn")) end
    local data = canvas:newImageData()
    if data:getWidth() ~= self.opts.width or data:getHeight() ~= self.opts.height then
      return self:fail(("the canvas is %dx%d, not %dx%d (make it with dpiscale = 1)"):format(data:getWidth(),
        data:getHeight(), self.opts.width, self.opts.height))
    end
    local ok = self.pipe:write(data:getString())
    data:release()
    if not ok then return self:fail("ffmpeg stopped taking frames") end
    self.index = self.index + 1
  until love.timer.getTime() >= stop
  return "running"
end

function Export:fail(why)
  if self.pipe then self.pipe:close(); self.pipe = nil end
  os.remove(self.partial)
  self.status, self.why = "failed", why
  return "failed", why
end

--- Stop and leave no file.
function Export:cancel()
  if not self.status then self:fail("cancelled") end
end

function Export:finish()
  self.pipe:close()
  self.pipe = nil
  local count = capture("ffprobe -v error -select_streams v -count_packets -show_entries stream=nb_read_packets -of csv=p=0 "
    .. Ffmpeg.quote(self.partial))
  if tonumber(count:match("%d+")) ~= self.total then
    return self:fail(("ffmpeg wrote %s of %d frames"):format(tostring(count:match("%d+")), self.total))
  end
  local sounds = {}
  for _, sound in ipairs(self.opts.sounds or {}) do
    if has_sound(sound.file) then sounds[#sounds + 1] = sound end
  end
  if #sounds > 0 then
    local mixed = self.path .. ".mix.mp4"
    os.execute(Ffmpeg.shell(Ffmpeg.mix(self.partial, sounds, self.total / self.opts.fps, mixed)))
    if not has_sound(mixed) then os.remove(mixed); return self:fail("ffmpeg could not add the sound") end
    os.rename(mixed, self.partial)
  end
  local ok, why = os.rename(self.partial, self.path)
  if not ok then return self:fail(why) end
  self.status = "done"
  return "done"
end

return Export
