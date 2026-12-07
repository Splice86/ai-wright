-- Image: a picture from a step (a camera's ImageData) as base64 JPEG or PNG for a model, made
-- only when a step needs it, on a worker thread.
--
--   local encode = Image.encoder(jobs, { format = "jpeg", quality = 75, max_side = 1024 })
--   local h = encode(image_data, { quality = 60 })      -- a handle (modules.rules.actions)
--   -- later: h.done, h.ok, h.result = { mime, base64, bytes, width, height }
--
-- JPEG is made by the `ffmpeg` program (LÖVE 11 encodes only PNG and TGA); without it, or
-- with format = "png", the picture is PNG through ImageData:encode. `max_side` shrinks the
-- picture first so neither side is larger. The worker writes the raw pixels to a temporary
-- file in a fresh directory only this user can enter (`mktemp -d`, so no other process can
-- predict or link a path in it), runs ffmpeg on it, and removes both files and the directory.
--
-- What `encoder` accepts: an ImageData (or anything with getDimensions and getString), a
-- camera step's output ({ image = ImageData }), a message part { type = "image", mime, data }
-- or { mime, base64 } (passed through as they are).
--
-- Boundaries: `encoder` is pure glue over `jobs`; `encode` is the job, run on a worker, and is
-- the only part that uses love.image / love.data and starts a process.
local Actions = require("modules.rules.actions")

local Image = {}

local function quality_to_q(quality)
  quality = math.max(1, math.min(100, tonumber(quality) or 75))
  return math.floor(31 - (quality / 100) * 29 + 0.5)       -- ffmpeg -q:v: 2 (best) .. 31
end

local function fit(width, height, max_side)
  if not max_side or max_side <= 0 or (width <= max_side and height <= max_side) then return width, height end
  local scale = max_side / math.max(width, height)
  local w = math.max(2, math.floor(width * scale / 2 + 0.5) * 2)
  local h = math.max(2, math.floor(height * scale / 2 + 0.5) * 2)
  return w, h
end
Image.fit = fit

local function shell_quote(text) return "'" .. tostring(text):gsub("'", "'\\''") .. "'" end

-- A fresh private directory (mktemp -d: unguessable, created exclusively, mode 0700), or nil.
local function private_dir()
  if not io.popen then return nil end
  local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/ai-wright-image.XXXXXXXXXX" 2>/dev/null', "r")
  local dir = pipe and pipe:read("*l")
  if pipe then pipe:close() end
  if not dir or dir == "" then return nil end
  return dir
end

local function shrink(data, w, h)
  local sw, sh = data:getDimensions()
  if sw == w and sh == h then return data end
  local out = love.image.newImageData(w, h)
  out:mapPixel(function(x, y)
    return data:getPixel(math.min(sw - 1, math.floor(x * sw / w)), math.min(sh - 1, math.floor(y * sh / h)))
  end)
  return out
end

--- The job (on a worker): args = { data = ImageData, format = "jpeg" | "png", quality,
--- max_side, ffmpeg }. Returns { mime, base64, bytes, width, height, format } or { error }.
function Image.encode(args)
  require("love.image")
  require("love.data")
  local data = args.data
  if not data then return { error = "no image" } end
  local sw, sh = data:getDimensions()
  local w, h = fit(sw, sh, tonumber(args.max_side))
  local format = args.format or "jpeg"
  local bytes, mime
  if format == "jpeg" or format == "jpg" then
    local dir = private_dir()
    local raw, out = dir and (dir .. "/frame.rgba"), dir and (dir .. "/frame.jpg")
    local file = dir and io.open(raw, "wb")
    if file then
      file:write(data:getString())
      file:close()
      local command = string.format("%s -v error -y -f rawvideo -pix_fmt rgba -s %dx%d -i %s -vf scale=%d:%d -frames:v 1 -q:v %d %s 2>/dev/null",
        shell_quote(args.ffmpeg or "ffmpeg"), sw, sh, shell_quote(raw), w, h, quality_to_q(args.quality), shell_quote(out))
      os.execute(command)
      local jpeg = io.open(out, "rb")
      if jpeg then
        bytes = jpeg:read("*a")
        jpeg:close()
      end
      os.remove(raw)
      os.remove(out)
    end
    if dir then os.remove(dir) end
    if bytes and #bytes > 0 then mime = "image/jpeg" else bytes = nil end
    if not bytes and args.require_jpeg then return { error = "could not make a JPEG (is ffmpeg installed?)" } end
  end
  if not bytes then
    local small = shrink(data, w, h)
    bytes = small:encode("png"):getString()
    mime = "image/png"
  end
  return { mime = mime, base64 = love.data.encode("string", "base64", bytes), bytes = #bytes, width = w, height = h,
    format = mime == "image/jpeg" and "jpeg" or "png" }
end

local function unwrap(image)
  if type(image) == "table" and image.image ~= nil and image.type == nil then return image.image end
  return image
end

--- Is this something `encoder` can turn into an image part?
function Image.is_image(value)
  value = unwrap(value)
  if type(value) == "userdata" then return true end
  if type(value) ~= "table" then return false end
  if value.type == "image" or (value.mime and (value.base64 or value.data)) then return true end
  return type(value.getDimensions) == "function"
end

--- A function(image, opts) -> handle that encodes on `jobs`. defaults: format ("jpeg"),
--- quality (75), max_side (1024), ffmpeg, timeout (seconds, 20).
function Image.encoder(jobs, defaults)
  defaults = defaults or {}
  return function(image, opts)
    opts = opts or {}
    image = unwrap(image)
    if type(image) == "table" and image.type == "image" then
      return Actions.done({ mime = image.mime, base64 = image.data, bytes = image.data and #image.data or 0 })
    end
    if type(image) == "table" and image.mime and (image.base64 or image.data) then
      local data = image.base64 or image.data
      return Actions.done({ mime = image.mime, base64 = data, bytes = #data })
    end
    if not Image.is_image(image) then return Actions.failed("bad_image", "not an image: " .. type(image)) end
    if not jobs then return Actions.failed("no_jobs", "encoding an image needs jobs (a modules.core.jobs)") end
    local args = { data = image, format = opts.format or defaults.format or "jpeg",
      quality = opts.quality or defaults.quality or 75, max_side = opts.max_side or defaults.max_side or 1024,
      ffmpeg = defaults.ffmpeg }
    local job = jobs:run("modules.rules.library.image", "encode", args, { timeout = defaults.timeout or 20 })
    local h = Actions.handle({ job = job })
    function h:poll()
      if not job.done then return end
      if job.ok and job.result and not job.result.error then self:finish(job.result)
      else self:fail("encode", (job.result and job.result.error) or tostring(job.error)) end
    end
    function h:cancel() jobs:cancel(job) end
    h:poll()
    return h
  end
end

--- The images an input names: `image` (one) and `images` (a list), in that order.
function Image.collect(input)
  local out = {}
  if input.image ~= nil and input.image ~= "" then out[#out + 1] = input.image end
  if type(input.images) == "table" then
    if Image.is_image(input.images) then out[#out + 1] = input.images
    else for _, image in ipairs(input.images) do out[#out + 1] = image end end
  end
  return out
end

--- Encode a list of images; returns a handle whose result is the list of { mime, base64,
--- bytes, ... } in order. opts as for the encoder, plus max_bytes (a limit on the sum of
--- the base64 sizes: past it the handle fails with code "too_large").
function Image.encode_all(images, encode, opts)
  opts = opts or {}
  local parts = {}
  for index, image in ipairs(images) do parts[index] = encode(image, opts) end
  local h = Actions.handle()
  function h:poll(now)
    local total = 0
    for _, part in ipairs(parts) do
      if not part.done and part.poll then part:poll(now) end
      if not part.done then return end
      if not part.ok then self:fail(part.error.code, part.error.message) return end
      total = total + #(part.result.base64 or "")
    end
    if opts.max_bytes and total > opts.max_bytes then
      self:fail("too_large", string.format("the image%s are %d bytes of base64, over the limit of %d: ask for a smaller width or a lower quality",
        #parts == 1 and "" or "s", total, opts.max_bytes))
      return
    end
    local out = {}
    for index, part in ipairs(parts) do out[index] = part.result end
    self:finish(out)
  end
  function h:cancel()
    for _, part in ipairs(parts) do if not part.done and part.cancel then part:cancel() end end
  end
  h:poll()
  return h
end

return Image
