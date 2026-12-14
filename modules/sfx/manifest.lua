-- Machine-readable index of modules.sfx, in the shape of modules/core/manifest.lua.
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "sfx"

Manifest.modules = {
  { name = "sfx", path = "modules/sfx/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the sound pieces.", entry = "Sfx.Synth / Mix / Play",
    dependencies = { "none" }, tests = "modules/sfx/tests/sfx_suite.lua" },
  { name = "sfx.synth", path = "modules/sfx/synth.lua", kind = "pure", deterministic = true,
    summary = "Beeps, boops, chatter, lock and confirm tones, whoosh, riser, thump, zap, static, ambient hum.",
    entry = "Synth.make(name, opts) -> samples; names; RATE",
    dependencies = { "none" }, tests = "modules/sfx/tests/sfx_suite.lua" },
  { name = "sfx.mix", path = "modules/sfx/mix.lua", kind = "pure", deterministic = true,
    summary = "Places cues on a timeline and encodes a WAV.",
    entry = "Mix.render(cues, duration) -> samples; wav(samples) -> bytes",
    dependencies = { "sfx.synth" }, tests = "modules/sfx/tests/sfx_suite.lua" },
  { name = "sfx.play", path = "modules/sfx/play.lua", kind = "adapter", deterministic = true,
    summary = "A buffer as a LÖVE SoundData or Source.", entry = "Play.data(buffer); Play.source(buffer)",
    dependencies = { "love.sound", "love.audio" }, tests = "modules/sfx/tests/sfx_suite.lua" },
}

return Manifest
