-- Machine-readable index of modules.beat, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.beat.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "beat"

Manifest.modules = {
  {
    name = "beat", path = "modules/beat/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to Detector, Input and Hit.",
    entry = "Beat.Detector / Input / Hit",
    dependencies = { "none" }, tests = "modules/beat/tests/detector_suite.lua",
  },
  {
    name = "beat.detector", path = "modules/beat/detector.lua", kind = "pure", deterministic = true,
    summary = "Audio samples to bass level, kick envelope, kick events, BPM, pace, wobble, waveform and history.",
    entry = "Detector.new{sensitivity, wobble_sensitivity, cutoff, min_interval}; feed(samples, count, rate) -> heard; set_sensitivity; set_wobble_sensitivity; bpm(); pace()",
    dependencies = { "none" }, tests = "modules/beat/tests/detector_suite.lua",
  },
  {
    name = "beat.input", path = "modules/beat/input.lua", kind = "adapter", deterministic = false,
    summary = "Recording devices through love.audio, and a fake kick/wub source for running with no sound.",
    entry = "Input.devices(); Input.prefer(names, patterns); Input.open(name) -> input|nil, why; Input.synth(bpm); input:poll() -> samples, count, rate; input:close()",
    dependencies = { "love.audio (or opts.audio)" }, tests = "modules/beat/tests/input_suite.lua",
  },
  {
    name = "beat.hit", path = "modules/beat/hit.lua", kind = "pure", deterministic = true,
    summary = "A hand-played hit: tap for one hard kick, hold to strobe; merged into heard.",
    entry = "Hit.new(); update(dt, down, heard, {power}) -> landed; burst, hold, held, count",
    dependencies = { "none" }, tests = "modules/beat/tests/hit_suite.lua",
  },
}

return Manifest
