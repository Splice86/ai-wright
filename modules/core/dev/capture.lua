-- Screenshot capture with artifact metadata.
--
-- The backend's capture is asynchronous (LÖVE writes the frame between frames), so
-- callers get a callback rather than a return value. The PNG path is absolute: the
-- bridge and a model need a path they can read, not a save-directory-relative one.
local Capture = {}
Capture.__index = Capture

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function source_root()
  if love and love.filesystem and love.filesystem.getSource then
    local source = love.filesystem.getSource()
    if source and source ~= "" then return source end
  end
  return "."
end

local function absolute(path)
  if path:sub(1, 1) == "/" then return path end
  if path:match("^%a:[/\\]") then return path end
  return source_root():gsub("[/\\]$", "") .. "/" .. path
end

local function safe_name(text)
  return tostring(text or "shot"):gsub("[^%w%._%-]", "-"):sub(1, 80)
end

--- opts.backend, opts.dir, opts.prefix
function Capture.new(opts)
  opts = opts or {}
  return setmetatable({
    backend = assert(opts.backend, "Capture.new needs a backend"),
    dir = opts.dir or ".ai-wright/run/artifacts",
    prefix = opts.prefix or "shot",
    counter = 0,
  }, Capture)
end

--- Capture one frame.
--- opts.label, opts.region (backend-defined), opts.meta
--- done(ok, result_or_error)
function Capture:shot(opts, done)
  opts = opts or {}
  if not self.backend.capture then
    if done then done(false, "the backend cannot capture a screenshot") end
    return nil
  end
  self.counter = self.counter + 1
  local name = string.format("%s-%04d-%s.png", safe_name(self.prefix), self.counter, safe_name(opts.label or "frame"))
  local path = absolute(self.dir .. "/" .. name)
  local width, height
  if self.backend.size then width, height = self.backend.size() end
  local meta = {
    path = path,
    name = name,
    label = opts.label,
    frame = opts.frame,
    scene = opts.scene,
    width = width,
    height = height,
    at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    mono_ms = math.floor(now() * 1000),
  }
  for key, value in pairs(opts.meta or {}) do meta[key] = value end
  self.backend.capture(path, function(ok)
    if done then done(ok == true, ok and meta or ("could not write " .. path)) end
  end)
  return path, meta
end

return Capture
