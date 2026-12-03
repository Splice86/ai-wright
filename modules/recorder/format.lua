-- recorder.format: the on-disk format, as functions. Segment files, their header and records,
-- where a sample's segment and bucket start, and how a series name becomes a file name.
--
--   local Format = require("modules.recorder.format")
--   Format.header(Format.RAW)                        -- the 16 bytes a raw segment starts with
--   Format.pack_raw({ 1, 2 }, { 20.5, 20.6 })        -- 32 bytes: two (t, v) records
--   Format.segment(1700000123, 86400)                -- 1699920000: the day it belongs to
--   Format.safe_name("Room1/temp")                 -- "room1_temp-3c1f0a2b"
--
-- A segment file is a 16-byte header, then fixed-size little-endian records:
--
--   header  "AILREC01" (8 bytes), uint32 record size, uint32 resolution (0 = raw, else seconds)
--   raw     float64 t, float64 value                                   16 bytes
--   rollup  float64 bucket start, float64 min, max, sum, count          40 bytes (mean = sum / count)
--
-- A file whose length after the header is not a whole number of records ends in a torn
-- record (the process stopped mid-write); readers ignore the tail and the next append
-- rewrites the file without it.
--
-- Boundaries: pure data arithmetic over `love.data.pack`/`unpack` (present on the main thread
-- and on every worker). No files, no state.
local Format = {}

Format.MAGIC = "AILREC01"
Format.HEADER = 16
Format.RAW = 0
Format.RAW_SIZE = 16
Format.ROLLUP_SIZE = 40

--- The record size for a resolution (0 = raw, else a rollup's bucket width in seconds).
function Format.record_size(resolution)
  return resolution == Format.RAW and Format.RAW_SIZE or Format.ROLLUP_SIZE
end

--- The 16-byte header of a segment file for this resolution.
function Format.header(resolution)
  return love.data.pack("string", "<c8I4I4", Format.MAGIC, Format.record_size(resolution), resolution)
end

--- Check a file's first bytes. Returns the resolution it declares, or nil and why.
function Format.read_header(bytes)
  if type(bytes) ~= "string" or #bytes < Format.HEADER then return nil, "torn header" end
  local magic, size, resolution = love.data.unpack("<c8I4I4", bytes, 1)
  if magic ~= Format.MAGIC then return nil, "not a recorder segment" end
  if size ~= Format.record_size(resolution) then return nil, "unexpected record size" end
  return resolution
end

--- How many whole records a file of `bytes` length holds, and how many bytes of torn record
--- trail them.
function Format.records_in(bytes, resolution)
  local body = math.max(0, bytes - Format.HEADER)
  local size = Format.record_size(resolution)
  local whole = math.floor(body / size)
  return whole, body - whole * size
end

-- love.data.pack takes a fixed format; pack in chunks of this many values.
local CHUNK = 128
local formats = {}
local function format_of(count)
  local f = formats[count]
  if not f then
    f = "<" .. string.rep("d", count)
    formats[count] = f
  end
  return f
end

-- Pack a flat list of doubles, CHUNK at a time.
local function pack_doubles(flat, n)
  local parts = {}
  for i = 1, n, CHUNK do
    local last = math.min(n, i + CHUNK - 1)
    parts[#parts + 1] = love.data.pack("string", format_of(last - i + 1), unpack(flat, i, last))
  end
  return table.concat(parts)
end

--- Raw records for parallel arrays t[i], v[i] (i = from..to, default all), as a string.
function Format.pack_raw(ts, vs, from, to)
  from, to = from or 1, to or #ts
  local flat, n = {}, 0
  for i = from, to do
    flat[n + 1], flat[n + 2] = ts[i], vs[i]
    n = n + 2
  end
  return pack_doubles(flat, n)
end

--- Rollup records for a struct of arrays { t, min, max, sum, count }, as a string.
function Format.pack_rollup(r)
  local flat, n = {}, 0
  for i = 1, #r.t do
    flat[n + 1], flat[n + 2], flat[n + 3], flat[n + 4], flat[n + 5] = r.t[i], r.min[i], r.max[i], r.sum[i], r.count[i]
    n = n + 5
  end
  return pack_doubles(flat, n)
end

--- Decode `count` records of `per` doubles starting at byte `pos` of a string, calling
--- `each(a, b, c, d, e)` for each record. Used by the worker; the main thread decodes a
--- ByteData with `Format.decode`.
function Format.each(bytes, pos, count, per, each)
  local per_chunk = math.floor(CHUNK / per)
  local done = 0
  while done < count do
    local k = math.min(per_chunk, count - done)
    local vals = { love.data.unpack(format_of(k * per), bytes, pos) }
    pos = vals[k * per + 1]
    for j = 0, k - 1 do
      local o = j * per
      each(vals[o + 1], vals[o + 2], vals[o + 3], vals[o + 4], vals[o + 5])
    end
    done = done + k
  end
  return pos
end

--- The time of record `i` (1-based) of a segment body string at byte offset `base`.
function Format.time_at(bytes, base, i, size)
  return (love.data.unpack("<d", bytes, base + (i - 1) * size))
end

-- Typed reads of a ByteData through the FFI where LuaJIT has it: several times faster than
-- love.data.unpack, which matters because this runs on the main thread. Falls back to unpack
-- where there is no FFI or the host is big-endian. See docs/NATIVE.md, "Sharing memory between
-- threads".
local ffi_doubles = nil
do
  local ok, ffi = pcall(require, "ffi")
  if ok and ffi and ffi.abi and ffi.abi("le") then
    ffi_doubles = function(data) return ffi.cast("const double*", data:getFFIPointer()) end
  end
end

Format.ffi = ffi_doubles ~= nil

--- Decode a ByteData of records into a struct of arrays. Raw: { t = {}, v = {} };
--- rollup: { t, min, max, mean, samples }. `count` is the number of records it holds.
function Format.decode(data, count, resolution)
  local raw = resolution == Format.RAW
  local per = raw and 2 or 5
  local out = raw and { t = {}, v = {} } or { t = {}, min = {}, max = {}, mean = {}, samples = {} }
  if count == 0 then return out end
  local ts = out.t
  if ffi_doubles and data.getFFIPointer then
    local p = ffi_doubles(data)
    if raw then
      local vs = out.v
      for i = 1, count do
        local o = (i - 1) * 2
        ts[i], vs[i] = p[o], p[o + 1]
      end
    else
      local lo, hi, mean, samples = out.min, out.max, out.mean, out.samples
      for i = 1, count do
        local o = (i - 1) * 5
        ts[i], lo[i], hi[i], samples[i] = p[o], p[o + 1], p[o + 2], p[o + 4]
        mean[i] = p[o + 3] / p[o + 4]
      end
    end
    return out
  end
  local i = 0
  local bytes = data:getString()
  if raw then
    local vs = out.v
    Format.each(bytes, 1, count, 2, function(t, v) i = i + 1; ts[i], vs[i] = t, v end)
  else
    local lo, hi, mean, samples = out.min, out.max, out.mean, out.samples
    Format.each(bytes, 1, count, 5, function(t, a, b, sum, n)
      i = i + 1
      ts[i], lo[i], hi[i], mean[i], samples[i] = t, a, b, sum / n, n
    end)
  end
  return out
end

--- The start of the segment (or bucket) of width `span` that time `t` falls in.
function Format.segment(t, span)
  return math.floor(t / span) * span
end

--- The file name of a segment: "<start>.raw" or "<start>.r<seconds>".
function Format.file_name(start, resolution)
  local suffix = resolution == Format.RAW and "raw" or ("r" .. string.format("%d", resolution))
  return string.format("%.0f", start) .. "." .. suffix
end

-- djb2, kept below 2^32 so it is exact in a double.
local function hash(text)
  local h = 5381
  for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
  return string.format("%08x", h)
end

--- A file-system-safe directory name for a series name: lower-case letters, digits, `-` and
--- `_`, at most 48 characters, then `-` and a hash of the name whenever that changed anything,
--- so "Room1" and "room1" (or "a/b" and "a_b") never share a folder, even on a
--- case-insensitive disk.
function Format.safe_name(name)
  local safe = name:lower():gsub("[^%w%-_]", "_"):sub(1, 48)
  if safe ~= name or safe == "" then safe = safe .. "-" .. hash(name) end
  return safe
end

return Format
