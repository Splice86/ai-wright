-- film.clip: part of a video file as frames that can be drawn at any moment. `prepare` takes them out with ffmpeg
-- once (it waits); `frame` then gives the picture for a time. No sound here: pass it to film.export as a sound.
--
--   local clip = Clip.new({ file = "assets/video/a.mp4", from = 12, length = 4, fps = 30 })
--   assert(clip:prepare())
--   love.graphics.draw(clip:frame(t), x, y)
local Ffmpeg = require("modules.film.ffmpeg")

local Clip = {}
Clip.__index = Clip

--- opts: file (inside the program), from (0), length, fps, dir ("assets/prepared"), root (real folder those are
--- in; default the program's source folder), max_width (1920), max_height (1080).
function Clip.new(opts)
  assert(opts.file and opts.length and opts.fps, "Clip.new needs file, length and fps")
  local self = setmetatable({ file = opts.file, from = opts.from or 0, length = opts.length, fps = opts.fps,
    root = opts.root, max_width = opts.max_width or 1920, max_height = opts.max_height or 1080 }, Clip)
  local name = opts.file:match("([^/]+)$"):gsub("[^%w%-]", "_")
  self.folder = ("%s/%s-%d-%d-%d"):format(opts.dir or "assets/prepared", name, math.floor(self.from * 1000),
    math.floor(self.length * 1000), self.fps)
  return self
end

function Clip:ready() return love.filesystem.getInfo(self.folder .. "/done") ~= nil end

--- Returns true, or nil and why.
function Clip:prepare()
  if self:ready() then return true end
  if not love.filesystem.getInfo(self.file) then return nil, "missing file " .. self.file end
  local root = self.root or love.filesystem.getSource()
  local out = root .. "/" .. self.folder
  os.execute("mkdir -p " .. Ffmpeg.quote(out))
  os.execute(Ffmpeg.shell(Ffmpeg.frames(root .. "/" .. self.file, self.from, self.length, self.fps,
    self.max_width, self.max_height, out .. "/%06d.jpg")))
  if not love.filesystem.getInfo(self.folder .. "/000001.jpg") then return nil, "no frames could be read from " .. self.file end
  os.execute("touch " .. Ffmpeg.quote(out .. "/done"))
  return true
end

--- The picture `t` seconds in, or nil if not prepared. A clip shorter than asked for holds its last frame.
function Clip:frame(t)
  local index = math.max(1, math.floor(t * self.fps + 1e-6) + 1)
  if self.index == index then return self.image end
  while index > 1 and not love.filesystem.getInfo(("%s/%06d.jpg"):format(self.folder, index)) do index = index - 1 end
  if self.index == index then return self.image end
  local path = ("%s/%06d.jpg"):format(self.folder, index)
  if not love.filesystem.getInfo(path) then return nil end
  if self.image then self.image:release() end
  self.image, self.index = love.graphics.newImage(path), index
  return self.image
end

function Clip:release()
  if self.image then self.image:release() end
  self.image, self.index = nil, nil
end

return Clip
