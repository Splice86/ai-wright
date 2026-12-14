-- Machine-readable index of modules.fx, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.fx.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "fx"

Manifest.modules = {
  {
    name = "fx", path = "modules/fx/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the effects.",
    entry = "Fx.Post / Bloom / Palette / Jitter / Pulse / Backdrop / Looks / Shape / Transition / Grade",
    dependencies = { "none" }, tests = "modules/fx/tests/looks_suite.lua",
  },
  {
    name = "fx.post", path = "modules/fx/post.lua", kind = "adapter", deterministic = false,
    summary = "Full-screen shader pass: mirror, pixelate, colour split, glitch, scanlines, hue, trails, glow, zoom, swirl, ripple, tile, invert, posterise, flash, mask lens, still for crossfades.",
    entry = "Post.new(); begin(w, h); finish(params, heard); freeze(); draw_frozen(alpha); release()",
    dependencies = { "fx.bloom", "love.graphics" }, tests = "modules/fx/tests/post_suite.lua",
  },
  {
    name = "fx.bloom", path = "modules/fx/bloom.lua", kind = "adapter", deterministic = true,
    summary = "Glow round the bright parts of a picture.",
    entry = "Bloom.new(); begin(w, h); finish(amount); release()",
    dependencies = { "love.graphics" }, tests = "modules/fx/tests/post_suite.lua",
  },
  {
    name = "fx.palette", path = "modules/fx/palette.lua", kind = "pure", deterministic = true,
    summary = "Named cosine colour ramps, for Lua and for shaders.",
    entry = "Palette.color(name, t) -> r,g,b; params(name); options; names",
    dependencies = { "none" }, tests = "modules/fx/tests/palette_suite.lua",
  },
  {
    name = "fx.jitter", path = "modules/fx/jitter.lua", kind = "pure", deterministic = true,
    summary = "A shake and flicker that follows bass wobble.",
    entry = "Jitter.new(rng); step(dt, wobble, strength); shift, x, y, flicker",
    dependencies = { "rng (passed in)" }, tests = "modules/fx/tests/jitter_suite.lua",
  },
  {
    name = "fx.pulse", path = "modules/fx/pulse.lua", kind = "pure", deterministic = true,
    summary = "Shockwave rings, spin, flash and symmetry steps driven by kicks.",
    entry = "Pulse.new(rng); update(dt, heard); rings, spin, flash, symmetry, kicks",
    dependencies = { "rng (passed in)" }, tests = "modules/fx/tests/pulse_suite.lua",
  },
  {
    name = "fx.backdrop", path = "modules/fx/backdrop.lua", kind = "pure", deterministic = true,
    summary = "A background colour that flashes and changes hue with the bass.",
    entry = "Backdrop.new(rng); update(dt, heard, {flash, hue_shift, flicker}); color, hue; Backdrop.hsv(h, s, v)",
    dependencies = { "rng (passed in)" }, tests = "modules/fx/tests/backdrop_suite.lua",
  },
  {
    name = "fx.looks", path = "modules/fx/looks.lua", kind = "pure", deterministic = true,
    summary = "Morphing sequence of fx.post parameter sets.",
    entry = "Looks.at(t, first) -> params; Looks.COUNT, LENGTH, MORPH",
    dependencies = { "none" }, tests = "modules/fx/tests/looks_suite.lua",
  },
  {
    name = "fx.shape", path = "modules/fx/shape.lua", kind = "pure", deterministic = true,
    summary = "Reads the shape in any image as scattered points, a coverage grid or outline polylines, and places them on screen.",
    entry = "Shape.points(data, rng, {count}); grid(data, cols, rows); outline(data, {detail}); place(x, y, cx, cy, height, rot, yaw)",
    dependencies = { "rng (points, passed in)" }, tests = "modules/fx/tests/shape_suite.lua",
  },
  {
    name = "fx.transition", path = "modules/fx/transition.lua", kind = "adapter", deterministic = true,
    summary = "Change from one canvas to another: glitch, flicker, scan wipe, blocks.",
    entry = "Transition.new(opts); draw(kind, from, to, progress, t); release()",
    dependencies = { "love.graphics" }, tests = "modules/fx/tests/transition_suite.lua",
  },
  {
    name = "fx.grade", path = "modules/fx/grade.lua", kind = "adapter", deterministic = true,
    summary = "Three-colour scanner look with lit edges, sweep, lines and a momentary tear.",
    entry = "Grade.new(); draw(picture, x, y, params); Grade.DEFAULTS; release()",
    dependencies = { "love.graphics" }, tests = "modules/fx/tests/transition_suite.lua",
  },
}

return Manifest
