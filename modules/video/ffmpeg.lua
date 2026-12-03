-- Ffmpeg: what to ask ffmpeg for, and how to read what it says back. Pure: strings and
-- tables in, strings and tables out; nothing here starts a process.
--
--   local argv = Ffmpeg.args({ url = "rtsp://cam.local/stream1", width = 640, height = 360, fps = 15 })
--   -- { "ffmpeg", "-hide_banner", ..., "-rtsp_transport", "tcp", ..., "-i", "rtsp://...",
--   --   "-an", "-sn", "-dn", "-vf", "fps=15,scale=640:360", "-f", "rawvideo", "-pix_fmt", "rgba", "-" }
--   Ffmpeg.frame_bytes(640, 360)          -- 921600: one frame on ffmpeg's stdout
--   Ffmpeg.redact("rtsp://admin:pw@10.0.0.5/x")   -- "rtsp://***@10.0.0.5/x"
--   Ffmpeg.reason(stderr_text)            -- "Connection refused", kind "unreachable"
--
-- The input is a URL (rtsp, http MJPEG, a file, /dev/videoN) or, for anything else ffmpeg can
-- open, `input = { "-f", "lavfi", "-i", "testsrc=size=160x120:rate=15" }` given verbatim.
--
-- Boundaries: pure. The worker (`feed.lua`) runs the command; this only builds and reads text.
local Ffmpeg = {}

--- Bytes in one RGBA frame, or nil and why.
function Ffmpeg.frame_bytes(width, height)
  if type(width) ~= "number" or type(height) ~= "number" or width < 1 or height < 1
    or width % 1 ~= 0 or height % 1 ~= 0 then
    return nil, "width and height must be whole numbers of pixels, at least 1"
  end
  if width > 8192 or height > 8192 then return nil, "width and height must be at most 8192" end
  return width * height * 4
end

local SECRET_PARAM = { "pass", "pwd", "token", "secret", "key", "auth", "sig" }

local function secret_param(name)
  name = name:lower()
  for _, word in ipairs(SECRET_PARAM) do
    if name:find(word, 1, true) then return true end
  end
  return false
end

--- Hide credentials in any text: `scheme://user:pass@host` becomes `scheme://***@host`, and
--- the value of a query parameter that looks secret (password=, pwd=, token=, ...) becomes ***.
function Ffmpeg.redact(text)
  if text == nil then return nil end
  text = tostring(text)
  text = text:gsub("(%a[%w+.-]*://)[^/%s\"']+@", "%1***@")
  text = text:gsub("([?&;])([%w_.-]+)=([^&%s\"']*)", function(sep, name, value)
    if value ~= "" and secret_param(name) then return sep .. name .. "=***" end
    return sep .. name .. "=" .. value
  end)
  return text
end

local function scheme_of(url) return tostring(url):match("^(%a[%w+.-]*)://") end

--- What kind of source a URL is: "rtsp", "http", "device", "file" or "other".
function Ffmpeg.kind(url)
  local scheme = scheme_of(url)
  if scheme then
    scheme = scheme:lower()
    if scheme == "rtsp" or scheme == "rtsps" then return "rtsp" end
    if scheme == "http" or scheme == "https" then return "http" end
    if scheme == "file" then return "file" end
    return "other"
  end
  if tostring(url):match("^/dev/video%d+$") then return "device" end
  return "file"
end

-- Microseconds ffmpeg waits on a silent socket before it gives up and exits.
local IO_TIMEOUT_US = 5000000

--- The input half of the command line: everything up to and including `-i <url>`.
--- opts: url | input (a list, verbatim), input_options (a list put before -i),
--- realtime (read a file at its own pace; default true for files), transport ("tcp"|"udp" for rtsp).
function Ffmpeg.input_args(opts)
  local out = {}
  if opts.input then
    for _, a in ipairs(opts.input) do out[#out + 1] = tostring(a) end
    return out
  end
  local kind = Ffmpeg.kind(opts.url)
  local function add(...) for _, a in ipairs({ ... }) do out[#out + 1] = a end end
  if kind == "rtsp" then
    add("-fflags", "nobuffer", "-flags", "low_delay", "-rtsp_transport", opts.transport or "tcp",
      "-timeout", tostring(IO_TIMEOUT_US))
  elseif kind == "http" or kind == "other" then
    add("-fflags", "nobuffer", "-flags", "low_delay", "-rw_timeout", tostring(IO_TIMEOUT_US))
  elseif kind == "device" then
    add("-f", "v4l2")
  end
  local realtime = opts.realtime
  if realtime == nil then realtime = kind == "file" end
  if realtime then add("-re") end
  for _, a in ipairs(opts.input_options or {}) do out[#out + 1] = tostring(a) end
  add("-i", tostring(opts.url))
  return out
end

--- Check the options a stream needs. Returns true, or nil and why.
function Ffmpeg.check(opts)
  if type(opts) ~= "table" then return nil, "options must be a table" end
  local _, why = Ffmpeg.frame_bytes(opts.width, opts.height)
  if why then return nil, why end
  if opts.input == nil and (type(opts.url) ~= "string" or opts.url == "") then
    return nil, "a stream needs a url (or input = { ffmpeg input arguments })"
  end
  if opts.input ~= nil and type(opts.input) ~= "table" then return nil, "input must be a list of ffmpeg arguments" end
  if opts.fps ~= nil and (type(opts.fps) ~= "number" or opts.fps <= 0 or opts.fps > 240) then
    return nil, "fps must be a number above 0 and at most 240"
  end
  return true
end

--- The whole command line as a list, program first. opts as for `input_args`, plus width,
--- height, fps (a limit; omitted keeps the source rate), frame_limit (stop after this many),
--- ffmpeg (the program; default "ffmpeg").
function Ffmpeg.args(opts)
  local argv = { opts.ffmpeg or "ffmpeg", "-hide_banner", "-nostdin", "-nostats", "-loglevel", "info" }
  for _, a in ipairs(Ffmpeg.input_args(opts)) do argv[#argv + 1] = a end
  local filter = string.format("scale=%d:%d", opts.width, opts.height)
  if opts.fps then filter = "fps=" .. tostring(opts.fps) .. "," .. filter end
  for _, a in ipairs({ "-an", "-sn", "-dn", "-vf", filter }) do argv[#argv + 1] = a end
  if opts.frame_limit then
    argv[#argv + 1] = "-frames:v"; argv[#argv + 1] = tostring(opts.frame_limit)
  end
  for _, a in ipairs({ "-f", "rawvideo", "-pix_fmt", "rgba", "-" }) do argv[#argv + 1] = a end
  return argv
end

--- Quote one word for a POSIX shell.
function Ffmpeg.quote(word)
  return "'" .. tostring(word):gsub("'", "'\\''") .. "'"
end

--- The shell command the worker runs. It prints its own process id on the first line of
--- stdout, then becomes ffmpeg (`exec`), so that id is ffmpeg's and the worker can stop it.
--- stderr is appended to `log_path` (a new file in a private directory, see process.lua;
--- appended, so a trimmed log carries on at its new end), which only this user can read
--- (`umask 077`).
function Ffmpeg.command(argv, log_path)
  local words = {}
  for i, a in ipairs(argv) do words[i] = Ffmpeg.quote(a) end
  return "umask 077; exec 2>>" .. Ffmpeg.quote(log_path) .. "; echo $$; exec " .. table.concat(words, " ")
end

--- The same command line with credentials hidden, for a log.
function Ffmpeg.describe(argv)
  local words = {}
  for i, a in ipairs(argv) do words[i] = Ffmpeg.redact(a) end
  return table.concat(words, " ")
end

-- What ffmpeg says, mapped to a short reason and a kind. First match wins.
local REASONS = {
  { "exec: .-: not found", "missing", "ffmpeg is not installed (not found on the PATH)" },
  { "No such file or directory", "unreachable", nil },
  { "401 Unauthorized", "unauthorized", "the camera refused the user name or password (401)" },
  { "403 Forbidden", "unauthorized", "the camera refused access (403)" },
  { "404 Not Found", "unreachable", "no stream at that path (404)" },
  { "Connection refused", "unreachable", "connection refused" },
  { "Connection timed out", "unreachable", "connection timed out" },
  { "No route to host", "unreachable", "no route to host" },
  { "Network is unreachable", "unreachable", "network is unreachable" },
  { "Name or service not known", "unreachable", "unknown host name" },
  { "Failed to resolve hostname", "unreachable", "unknown host name" },
  { "Immediate exit requested", "stopped", "stopped" },
  { "Exiting normally, received signal", "stopped", "stopped" },
  { "Invalid data found when processing input", "error", "the stream could not be decoded" },
}

--- Turn ffmpeg's stderr into { reason, kind }. kind is "missing", "unauthorized",
--- "unreachable", "stopped", "error" or "ended" (nothing went wrong that ffmpeg said).
--- The reason is redacted and short enough to show.
function Ffmpeg.reason(text)
  text = tostring(text or "")
  for _, rule in ipairs(REASONS) do
    if text:find(rule[1]) then
      local reason = rule[3]
      if not reason then
        local line = nil
        for l in text:gmatch("[^\n]+") do if l:find(rule[1], 1, true) then line = l end end
        reason = line or rule[1]
      end
      return { reason = Ffmpeg.redact(reason), kind = rule[2] }
    end
  end
  -- Otherwise the last line that looks like an error.
  local last = nil
  for line in text:gmatch("[^\n]+") do
    local low = line:lower()
    if low:find("error") or low:find("failed") or low:find("invalid") or low:find("unable") then last = line end
  end
  if last then
    last = last:gsub("^%[[^%]]*%]%s*", ""):gsub("%s+$", "")
    if #last > 160 then last = last:sub(1, 157) .. "..." end
    return { reason = Ffmpeg.redact(last), kind = "error" }
  end
  return { reason = "the stream ended", kind = "ended" }
end

--- What ffmpeg said about the source: { width, height, fps, codec } from the first input
--- video stream line, or nil while it has not said yet.
function Ffmpeg.source_info(text)
  text = tostring(text or "")
  local input = text:match("Input #0.-\n(.*)") or ""
  input = input:match("^(.-)\nOutput #") or input
  local line = input:match("Stream #0:%d+[^\n]-: Video: [^\n]+")
  if not line then return nil end
  local codec = line:match("Video: ([%w_]+)")
  local w, h = line:match("[ ,](%d+)x(%d+)[ ,%[]")
  if not w then w, h = line:match("(%d+)x(%d+)") end
  local fps = line:match("([%d%.]+) fps") or line:match("([%d%.]+) tbr")
  return { width = tonumber(w), height = tonumber(h), fps = tonumber(fps), codec = codec }
end

return Ffmpeg
