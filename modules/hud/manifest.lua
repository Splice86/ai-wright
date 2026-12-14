-- Machine-readable index of modules.hud, in the shape of modules/core/manifest.lua.
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "hud"

Manifest.modules = {
  { name = "hud", path = "modules/hud/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the display pieces.", entry = "Hud.Text / Draw / Terminal",
    dependencies = { "none" }, tests = "modules/hud/tests/hud_suite.lua" },
  { name = "hud.text", path = "modules/hud/text.lua", kind = "pure", deterministic = true,
    summary = "Typing text, spinning digits that settle on the true value, filler hex.",
    entry = "typed(text, seconds, rate); scramble(text, k, tick, seed); hex(row, seed)",
    dependencies = { "none" }, tests = "modules/hud/tests/hud_suite.lua" },
  { name = "hud.draw", path = "modules/hud/draw.lua", kind = "adapter", deterministic = true,
    summary = "Reticle, tick ring, zoom box, readout panel, rulers, hex column, caption.",
    entry = "Draw.new(opts); reticle, ring, zoom_box, readout, panel, rulers, hex_column, caption, text, brackets",
    dependencies = { "hud.text", "love.graphics" }, tests = "modules/hud/tests/hud_suite.lua" },
  { name = "hud.terminal", path = "modules/hud/terminal.lua", kind = "adapter", deterministic = true,
    summary = "A timed boot or login sequence with your own lines.",
    entry = "Terminal.draw(hud, spec, t); line_time(index, count, duration)",
    dependencies = { "hud.draw", "hud.text", "love.graphics" }, tests = "modules/hud/tests/hud_suite.lua" },
}

return Manifest
