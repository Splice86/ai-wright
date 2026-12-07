-- A picture to base64 for a model: PNG through ImageData:encode, JPEG through ffmpeg (skipped
-- without it), shrunk to max_side; and the encoder over jobs (inline here).
local Jobs = require("modules.core.jobs")
local Image = require("modules.rules.library.image")

local function has_ffmpeg()
  local ok = os.execute("command -v ffmpeg >/dev/null 2>&1")
  return ok == true or ok == 0
end

require("love.image")
require("love.data")

local function picture(w, h)
  local data = love.image.newImageData(w, h)
  data:mapPixel(function(x, y) return x / w, y / h, 0.5, 1 end)
  return data
end

return function(t)
  t.test("PNG, shrunk so no side is larger than max_side", function()
    local result = Image.encode({ data = picture(64, 36), format = "png", max_side = 32 })
    t.eq(result.mime, "image/png")
    t.eq(result.width, 32); t.eq(result.height, 18)
    local bytes = love.data.decode("string", "base64", result.base64)
    t.eq(bytes:sub(2, 4), "PNG")
    t.eq(result.bytes, #bytes)
  end)

  t.test("JPEG through ffmpeg", function()
    if not has_ffmpeg() then return t.skip("ffmpeg is not installed") end
    local result = Image.encode({ data = picture(64, 48), format = "jpeg", quality = 60 })
    t.eq(result.mime, "image/jpeg")
    local bytes = love.data.decode("string", "base64", result.base64)
    t.eq(bytes:byte(1), 0xFF); t.eq(bytes:byte(2), 0xD8)
  end)

  t.test("JPEG's temporary files live in a fresh private directory, removed after", function()
    if package.config:sub(1, 1) == "\\" or not io.popen then return t.skip("POSIX only") end
    local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/ai-wright-image-test.XXXXXXXXXX"')
    local scratch = pipe:read("*l")
    pipe:close()
    local fake, log = scratch .. "/ffmpeg", scratch .. "/args.log"
    -- A stand-in ffmpeg: it writes down its arguments and the mode of its output's directory.
    local file = assert(io.open(fake, "wb"))
    file:write("#!/bin/sh\nfor a; do last=$a; done\nprintf '%s\\n' \"$@\" > '" .. log .. "'\n"
      .. "stat -c 'mode=%a' \"$(dirname \"$last\")\" >> '" .. log .. "'\nprintf 'JPEG' > \"$last\"\n")
    file:close()
    os.execute("chmod 700 '" .. fake .. "'")
    -- Another thread forking while the script was being written can make it "text file busy" for a
    -- moment: try again until it has run.
    local result, written
    for _ = 1, 20 do
      result = Image.encode({ data = picture(4, 4), format = "jpeg", ffmpeg = fake })
      written = io.open(log, "rb")
      if written then break end
      require("love.timer")
      love.timer.sleep(0.05)
    end
    t.ok(written, "the stand-in ffmpeg ran")
    local text = written:read("*a")
    written:close()
    os.remove(log); os.remove(fake); os.remove(scratch)
    local args = {}
    for line in text:gmatch("[^\n]+") do args[#args + 1] = line end
    local input
    for i, a in ipairs(args) do if a == "-i" then input = args[i + 1] end end
    local output = args[#args - 1]
    t.eq(result.mime, "image/jpeg")
    t.ok(input and input:match("/ai%-wright%-image%.%w+/[^/]+$"), "the raw pixels are in a private directory: " .. tostring(input))
    t.eq(input:match("^(.*)/"), output:match("^(.*)/"), "and the JPEG beside them")
    t.eq(args[#args], "mode=700", "only this user can enter it")
    t.eq(io.open(input, "rb"), nil, "the pixels are removed"); t.eq(io.open(output, "rb"), nil, "the JPEG is removed")
    t.eq(os.rename(input:match("^(.*)/"), input:match("^(.*)/")), nil, "the directory is removed")
  end)

  t.test("the encoder runs the job and passes parts through", function()
    local jobs = Jobs.new({ threads = 0 })
    local encode = Image.encoder(jobs, { format = "png" })
    local h = encode({ image = picture(8, 8), width = 8, height = 8 })
    jobs:update(); h:poll()
    t.ok(h.done and h.ok, h.error and h.error.message)
    t.eq(h.result.mime, "image/png")
    local part = encode({ type = "image", mime = "image/jpeg", data = "QUJD" })
    t.eq(part.result.base64, "QUJD")
    t.eq(encode(42).error.code, "bad_image")
    t.eq(Image.fit(1920, 1080, 1024), 1024)
    t.eq(select(2, Image.fit(1920, 1080, 1024)), 576)
  end)
end
