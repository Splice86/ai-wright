-- A scratch directory for the recorder suites, under TMPDIR, never the save directory.
-- Not a suite (no `_suite` in the name): the suites require it.
local Scratch = {}

local counter = 0

--- A fresh, empty directory path for one test (created by the recorder on open).
function Scratch.dir(tag)
  counter = counter + 1
  local base = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
  local stamp = string.format("%d-%d", os.time(), math.floor(((love and love.timer and love.timer.getTime()) or os.clock()) * 1e6) % 1e9)
  return string.format("%s/ai-wright-recorder-%s-%s-%d", base, tag, stamp, counter)
end

--- Remove a scratch directory made by `Scratch.dir`.
function Scratch.remove(dir)
  if type(dir) == "string" and dir:match("/ai%-wright%-recorder%-[%w%-_]+$") then
    os.execute("rm -rf '" .. dir .. "'")
  end
end

--- True when a file exists.
function Scratch.exists(path)
  local handle = io.open(path, "rb")
  if handle then handle:close() return true end
  return false
end

--- A file's bytes, or nil.
function Scratch.read(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

--- Replace a file's bytes.
function Scratch.write(path, bytes)
  local handle = assert(io.open(path, "wb"))
  handle:write(bytes)
  handle:close()
end

--- Pump a recorder until `handle` (or every queued disk job) is done. Returns the handle.
function Scratch.settle(rec, handle, seconds)
  local deadline = love.timer.getTime() + (seconds or 10)
  while love.timer.getTime() < deadline do
    rec:update()
    if handle and handle.done then return handle end
    if not handle and not rec.current and #rec.queue == 0 then return nil end
    love.timer.sleep(0.001)
  end
  error("the recorder did not settle in time", 2)
end

return Scratch
