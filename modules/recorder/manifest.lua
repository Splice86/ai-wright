-- Machine-readable index of modules.recorder, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.recorder.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no I/O), "adapter" (file I/O, run on a worker), "service" (main-thread state)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "recorder"

Manifest.modules = {
  {
    name = "recorder", path = "modules/recorder/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: Recorder.new and lazy access to Store, Format and Rollup.",
    entry = "Recorder.new{jobs, dir, retention, flush_every}; Recorder.Store / Format / Rollup",
    dependencies = { "recorder.recorder" }, tests = "modules/recorder/tests/recorder_suite.lua",
  },
  {
    name = "recorder.recorder", path = "modules/recorder/recorder.lua", kind = "service", deterministic = true,
    summary = "Main-thread recorder: buffers samples per series, flushes in batches, queries history, prefills a charts Series, applies retention; one disk job in flight at a time.",
    entry = "Recorder.new{jobs, dir, retention = {days|seconds, bytes}, flush_every, flush_samples, span, rollups, clock, max_buffered, log}; push(name, t, v); update(); flush(); query{series, t0, t1 | window, resolution, points, into, field} -> handle; load_into(series, {window}); series(); info(name); stats(); bytes(); close(timeout)",
    dependencies = { "core.jobs", "recorder.format", "recorder.rollup" }, tests = "modules/recorder/tests/recorder_suite.lua",
  },
  {
    name = "recorder.store", path = "modules/recorder/store.lua", kind = "adapter", deterministic = true,
    summary = "The disk work as job functions: open (manifest, newest sample, rollup recovery), write (manifest first, append, delete), read (a time range as one ByteData).",
    entry = "jobs:run('modules.recorder.store', 'open'|'write'|'read', args); Store.append(path, resolution, data)",
    dependencies = { "recorder.format", "recorder.rollup", "core.json", "core.fileio" }, tests = "modules/recorder/tests/store_suite.lua",
  },
  {
    name = "recorder.format", path = "modules/recorder/format.lua", kind = "pure", deterministic = true,
    summary = "The segment file format: 16-byte header, 16-byte raw and 40-byte rollup records, torn-tail arithmetic, ByteData decode, segment and file names, safe series names.",
    entry = "Format.header(res); read_header(bytes); records_in(len, res); pack_raw(ts, vs); pack_rollup(r); decode(data, count, res); segment(t, span); file_name(start, res); safe_name(name)",
    dependencies = { "love.data" }, tests = "modules/recorder/tests/format_suite.lua",
  },
  {
    name = "recorder.rollup", path = "modules/recorder/rollup.lua", kind = "pure", deterministic = true,
    summary = "Fold time-ordered samples into fixed-width buckets of min, max, sum and count.",
    entry = "Rollup.new(width, seed); add(state, t, v); take(state); restore(state, taken); open(state)",
    dependencies = { "none" }, tests = "modules/recorder/tests/format_suite.lua",
  },
}

return Manifest
