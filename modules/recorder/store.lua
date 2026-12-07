-- recorder.store: the recorder's disk work, as job functions for a worker thread.
--
--   jobs:run("modules.recorder.store", "open",  { dir, span, rollups })
--   jobs:run("modules.recorder.store", "write", { dir, manifest, widths, series, deletes })
--   jobs:run("modules.recorder.store", "read",  { dir, safe, segments, resolution, t0, t1 })
--
-- `open` reads the manifest, finds each series' newest sample, and rebuilds any rollup bucket
-- that the last run closed but did not write (a crash, or the bucket still filling at close):
-- rollups are derived data and are always recomputed from the raw records. `write` writes
-- the manifest first (atomically), then appends records, then deletes the segments retention
-- dropped, so a listed segment can be missing or short but a written one is never unlisted.
-- `read` returns the records in a time range as one ByteData (the format's records,
-- concatenated), which crosses back to the main thread without a copy.
--
-- Layout under `dir`:
--   recorder.json                 { format, version, span, series = [{ name, dir, segments }] }
--   <safe>/<start>.raw            raw records of one segment (see recorder.format)
--   <safe>/<start>.r60, .r3600    rollup records of the same segment
--
-- Boundaries: file I/O through `io` on real paths (a save directory or a scratch folder).
-- Each call is a pure function of its arguments and the files; nothing is kept between calls,
-- so any worker can run any call.
pcall(require, "love.data")
local Format = require("modules.recorder.format")
local Rollup = require("modules.recorder.rollup")
local json = require("modules.core.json")
local fileio = require("modules.core.fileio")

local Store = {}

Store.MANIFEST = "recorder.json"
Store.FORMAT = "ai-wright.recorder"
Store.VERSION = 1

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function path_of(dir, safe, start, resolution)
  return dir .. "/" .. safe .. "/" .. Format.file_name(start, resolution)
end

local function file_size(path)
  local handle = io.open(path, "rb")
  if not handle then return 0 end
  local size = handle:seek("end")
  handle:close()
  return size or 0
end

-- A segment file's records: the whole file as a string, how many whole records it holds, and
-- the byte offset of the first. A missing, torn-header or foreign file holds none.
local function records(path, resolution)
  local bytes = fileio.read_all(path)
  if not bytes then return nil, 0 end
  local declared = Format.read_header(bytes)
  if declared ~= resolution then return nil, 0 end
  local count = Format.records_in(#bytes, resolution)
  return bytes, count, Format.HEADER + 1
end

--- Append `data` (whole records) to a segment file, creating it with its header, and
--- repairing it first if it ends in a torn record or has no valid header. `expect`, when
--- given, is the file's length as of the last write the caller saw succeed: bytes past it
--- are from a write that was not confirmed (it failed, or timed out while its worker went on)
--- and are dropped before appending, so a retry of that write never duplicates records.
--- Returns the bytes of torn record dropped, the bytes past `expect` dropped, and the
--- file's new length.
function Store.append(path, resolution, data, folder, expect)
  local size = Format.record_size(resolution)
  local handle = io.open(path, "rb")
  local length = handle and handle:seek("end") or 0
  local head = handle and length >= Format.HEADER and (handle:seek("set", 0) and handle:read(Format.HEADER)) or nil
  if handle then handle:close() end
  local stale = 0
  if expect and length > expect then
    stale, length = length - expect, expect
    if length < Format.HEADER then head = nil end
  end
  if length == 0 or Format.read_header(head) ~= resolution then
    if length >= Format.HEADER then os.rename(path, path .. ".corrupt") end
    local out = io.open(path, "wb")
    if not out and folder then
      fileio.ensure_dir(folder)
      out = io.open(path, "wb")
    end
    if not out then error("cannot write " .. path, 0) end
    local header = Format.header(resolution)
    out:write(header, data)
    out:close()
    return length > 0 and length < Format.HEADER and length or 0, stale, #header + #data
  end
  local torn = (length - Format.HEADER) % size
  if torn ~= 0 or stale > 0 then
    -- The last run stopped mid-record, or an unconfirmed write left records past `expect`.
    -- Keep the whole records up to there, drop the rest, then append.
    local bytes = fileio.read_all(path)
    local keep = bytes:sub(1, length - torn)
    if not fileio.write_atomic(path, keep .. data) then error("cannot rewrite " .. path, 0) end
    return torn, stale, #keep + #data
  end
  local out = io.open(path, "ab")
  if not out then error("cannot append to " .. path, 0) end
  local ok = out:write(data)
  out:close()
  if not ok then error("cannot append to " .. path, 0) end
  return 0, 0, length + #data
end

-- Bytes on disk for one segment, over every resolution.
local function segment_bytes(dir, safe, start, widths)
  local total = file_size(path_of(dir, safe, start, Format.RAW))
  for _, w in ipairs(widths) do total = total + file_size(path_of(dir, safe, start, w)) end
  return total
end

-- Group parallel arrays by segment and append each run. `pack(from, to)` makes the bytes.
-- `expect` ({ [start] = { [resolution] = bytes } }, or nil) and `lengths` (filled in the same
-- shape) carry `Store.append`'s confirmed lengths; `ctx`, a job's, stops a cancelled write
-- before its next file. Returns torn bytes dropped and stale bytes dropped.
local function append_runs(dir, safe, span, ts, resolution, pack, expect, touched, lengths, ctx)
  local i, n = 1, #ts
  local repaired, stale = 0, 0
  while i <= n do
    local seg = Format.segment(ts[i], span)
    local j = i
    while j < n and Format.segment(ts[j + 1], span) == seg do j = j + 1 end
    -- A write that timed out is cancelled before its retry is started: it must not append
    -- behind the retry's back.
    if ctx and ctx.cancelled and ctx.cancelled() then error("cancelled", 0) end
    local known = expect and ((expect[seg] and expect[seg][resolution]) or 0) or nil
    local torn, dropped, length = Store.append(path_of(dir, safe, seg, resolution), resolution, pack(i, j),
      dir .. "/" .. safe, known)
    repaired, stale = repaired + torn, stale + dropped
    if lengths then
      lengths[seg] = lengths[seg] or {}
      lengths[seg][resolution] = length
    end
    touched[seg] = true
    i = j + 1
  end
  return repaired, stale
end

local function sub_rollup(r, from, to)
  local out = { t = {}, min = {}, max = {}, sum = {}, count = {} }
  for i = from, to do
    local k = i - from + 1
    out.t[k], out.min[k], out.max[k], out.sum[k], out.count[k] = r.t[i], r.min[i], r.max[i], r.sum[i], r.count[i]
  end
  return out
end

local function write_manifest(dir, manifest)
  local ok, why = fileio.ensure_dir(dir)
  if not ok then error(why, 0) end
  local text = json.encode({
    format = Store.FORMAT, version = Store.VERSION, span = manifest.span,
    series = json.array(manifest.series),
  })
  if not fileio.write_atomic(dir .. "/" .. Store.MANIFEST, text .. "\n") then
    error("cannot write " .. dir .. "/" .. Store.MANIFEST, 0)
  end
end

--- Write a batch. args: dir, span, widths (rollup widths), manifest (written first when
--- given), series = { { safe, t = {}, v = {}, rollups = { [width] = { t, min, max, sum, count } },
--- expect = { [start] = { [resolution] = bytes } } } }, deletes = { { safe, start } }.
--- `expect` is each file's length as of the last confirmed write (a file it does not list is
--- expected empty); without it a file is appended to as it is. Returns { done = series entries
--- fully written, error = why or nil, samples, repaired (torn bytes dropped), stale (bytes of
--- unconfirmed earlier writes dropped), sizes = { [entry] = { [start] = bytes } }, lengths =
--- { [entry] = { [start] = { [resolution] = bytes } } }, seconds }. A cancelled job (`ctx`)
--- stops before its next file.
function Store.write(args, ctx)
  local started = now()
  local result = { done = 0, samples = 0, repaired = 0, stale = 0, sizes = {}, lengths = {} }
  local dir, span, widths = args.dir, args.span, args.widths or {}
  local ok, why = pcall(function()
    if args.manifest then write_manifest(dir, args.manifest) end
  end)
  if not ok then
    result.error = tostring(why)
    result.seconds = now() - started
    return result
  end
  for index, entry in ipairs(args.series or {}) do
    ok, why = pcall(function()
      local touched, lengths = {}, {}
      local ts, vs = entry.t, entry.v
      local function count(torn, stale)
        result.repaired, result.stale = result.repaired + torn, result.stale + stale
      end
      if ts and #ts > 0 then
        count(append_runs(dir, entry.safe, span, ts, Format.RAW,
          function(a, b) return Format.pack_raw(ts, vs, a, b) end, entry.expect, touched, lengths, ctx))
      end
      for _, w in ipairs(widths) do
        local r = entry.rollups and entry.rollups[w]
        if r and #r.t > 0 then
          count(append_runs(dir, entry.safe, span, r.t, w,
            function(a, b) return Format.pack_rollup(sub_rollup(r, a, b)) end, entry.expect, touched, lengths, ctx))
        end
      end
      local sizes = {}
      for seg in pairs(touched) do sizes[seg] = segment_bytes(dir, entry.safe, seg, widths) end
      result.sizes[index] = sizes
      result.lengths[index] = lengths
      result.samples = result.samples + (ts and #ts or 0)
    end)
    if not ok then
      result.error = tostring(why)
      result.seconds = now() - started
      return result
    end
    result.done = index
  end
  for _, gone in ipairs(args.deletes or {}) do
    os.remove(path_of(dir, gone.safe, gone.start, Format.RAW))
    for _, w in ipairs(widths) do os.remove(path_of(dir, gone.safe, gone.start, w)) end
  end
  result.seconds = now() - started
  return result
end

-- First record index whose time is >= t (count + 1 when none).
local function lower(bytes, base, count, size, t)
  local lo, hi = 1, count + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if Format.time_at(bytes, base, mid, size) < t then lo = mid + 1 else hi = mid end
  end
  return lo
end

-- Last record index whose time is <= t (0 when none).
local function upper(bytes, base, count, size, t)
  local lo, hi = 1, count + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if Format.time_at(bytes, base, mid, size) <= t then lo = mid + 1 else hi = mid end
  end
  return lo - 1
end

--- Read the records with t0 <= t <= t1 (for a rollup: buckets whose start is in
--- [bucket of t0, t1]) from the listed segments, oldest first. args: dir, safe, segments
--- (ascending starts), resolution (0 = raw, or a rollup width), t0, t1.
--- Returns { data = ByteData or nil when empty, count, resolution, bytes, seconds }.
function Store.read(args)
  local started = now()
  local resolution = args.resolution or Format.RAW
  local size = Format.record_size(resolution)
  local t0 = args.t0 or -math.huge
  local t1 = args.t1 or math.huge
  if resolution ~= Format.RAW and t0 > -math.huge then t0 = Format.segment(t0, resolution) end
  local parts, count = {}, 0
  for _, start in ipairs(args.segments or {}) do
    local bytes, n, base = records(path_of(args.dir, args.safe, start, resolution), resolution)
    if bytes and n > 0 then
      local a = lower(bytes, base, n, size, t0)
      local b = upper(bytes, base, n, size, t1)
      if a <= b then
        parts[#parts + 1] = bytes:sub(base + (a - 1) * size, base + b * size - 1)
        count = count + (b - a + 1)
      end
    end
  end
  local text = table.concat(parts)
  local data = #text > 0 and love.data.newByteData(text) or nil
  return { data = data, count = count, resolution = resolution, bytes = #text, seconds = now() - started }
end

-- The time of the newest record in a series' files of one resolution, or nil.
local function newest(dir, safe, segments, resolution)
  local size = Format.record_size(resolution)
  for i = #segments, 1, -1 do
    local bytes, n, base = records(path_of(dir, safe, segments[i], resolution), resolution)
    if bytes and n > 0 then return Format.time_at(bytes, base, n, size) end
  end
  return nil
end

-- Rebuild a rollup's buckets after the newest one written, from the raw records. Writes the
-- closed ones; returns the one still filling.
local function recover(dir, safe, segments, span, width)
  local last = newest(dir, safe, segments, width)
  local from = last and last + width or -math.huge
  local state = Rollup.new(width)
  for _, start in ipairs(segments) do
    if start + span > from then
      local bytes, n, base = records(path_of(dir, safe, start, Format.RAW), Format.RAW)
      if bytes and n > 0 then
        local a = lower(bytes, base, n, Format.RAW_SIZE, from)
        if a <= n then
          Format.each(bytes, base + (a - 1) * Format.RAW_SIZE, n - a + 1, 2, function(t, v) Rollup.add(state, t, v) end)
        end
      end
    end
  end
  local closed = Rollup.take(state)
  if #closed.t > 0 then
    append_runs(dir, safe, span, closed.t, width,
      function(a, b) return Format.pack_rollup(sub_rollup(closed, a, b)) end, nil, {})
  end
  return Rollup.open(state), #closed.t
end

--- Open a recorder directory. args: dir, span (used when there is no manifest yet), rollups
--- (widths). Returns { span, series = { { name, safe, segments, last_t, sizes = { [start] =
--- bytes }, lengths = { [start] = { [resolution] = bytes } }, open = { [width] = bucket } } },
--- rebuilt (rollup buckets recomputed), seconds }.
function Store.open(args)
  local started = now()
  local dir, widths = args.dir, args.rollups or {}
  local ok, why = fileio.ensure_dir(dir)
  if not ok then error(why, 0) end
  local text = fileio.read_all(dir .. "/" .. Store.MANIFEST)
  local result = { span = args.span, series = {}, rebuilt = 0 }
  if not text then
    result.seconds = now() - started
    return result
  end
  local parsed, manifest = pcall(json.decode, text)
  if not parsed or type(manifest) ~= "table" or manifest.format ~= Store.FORMAT then
    error("not a recorder manifest: " .. dir .. "/" .. Store.MANIFEST, 0)
  end
  if (tonumber(manifest.version) or 0) > Store.VERSION then
    error("recorder manifest version " .. tostring(manifest.version) .. " is newer than this build", 0)
  end
  local span = tonumber(manifest.span) or args.span
  result.span = span
  for _, entry in ipairs(manifest.series or {}) do
    local segments = {}
    for i, start in ipairs(entry.segments or {}) do segments[i] = tonumber(start) end
    table.sort(segments)
    local item = { name = entry.name, safe = entry.dir, segments = segments, sizes = {}, lengths = {}, open = {} }
    item.last_t = newest(dir, entry.dir, segments, Format.RAW)
    for _, w in ipairs(widths) do
      local bucket, rebuilt = recover(dir, entry.dir, segments, span, w)
      item.open[w] = bucket
      result.rebuilt = result.rebuilt + rebuilt
    end
    for _, start in ipairs(segments) do
      item.sizes[start] = segment_bytes(dir, entry.dir, start, widths)
      local lengths = { [Format.RAW] = file_size(path_of(dir, entry.dir, start, Format.RAW)) }
      for _, w in ipairs(widths) do lengths[w] = file_size(path_of(dir, entry.dir, start, w)) end
      item.lengths[start] = lengths
    end
    result.series[#result.series + 1] = item
  end
  result.seconds = now() - started
  return result
end

return Store
