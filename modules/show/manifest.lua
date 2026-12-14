-- Machine-readable index of modules.show, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.show.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "show"

Manifest.modules = {
  {
    name = "show", path = "modules/show/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to Registry, Profiles, Director and Drift.",
    entry = "Show.Registry / Profiles / Director / Drift",
    dependencies = { "none" }, tests = "modules/show/tests/registry_suite.lua",
  },
  {
    name = "show.registry", path = "modules/show/registry.lua", kind = "adapter", deterministic = true,
    summary = "Finds scene files in a folder, orders them, reports broken ones.",
    entry = "Registry.list(fs, dir) -> entries, problems; Registry.new(entry, ctx)",
    dependencies = { "core.fs (passed in)" }, tests = "modules/show/tests/registry_suite.lua",
  },
  {
    name = "show.profiles", path = "modules/show/profiles.lua", kind = "pure", deterministic = true,
    summary = "Settings remembered per scene over core.settings, with a temporary override layer and a filtered view.",
    entry = "Profiles.schema(base, entries); Profiles.new{settings, schema, store}; load(); save(); show(id); get(id); override(values); reader(); view()",
    dependencies = { "core.settings (passed in)" }, tests = "modules/show/tests/profiles_suite.lua",
  },
  {
    name = "show.director", path = "modules/show/director.lua", kind = "pure", deterministic = true,
    summary = "Auto mode: picks the scene whose traits suit the music; cuts on drops, calms on breakdowns.",
    entry = "Director.new{rng}; update(dt, heard, entries, current, {drop}) -> id|nil, cut; features",
    dependencies = { "rng (passed in)" }, tests = "modules/show/tests/director_suite.lua",
  },
  {
    name = "show.drift", path = "modules/show/drift.lua", kind = "pure", deterministic = true,
    summary = "Wanders numeric settings slowly around their saved values.",
    entry = "Drift.new{rng, rising, skip}; update(dt, specs, base_of, {intensity, amount}) -> {id=value}; shake(); Drift.POST_RISING",
    dependencies = { "rng (passed in)" }, tests = "modules/show/tests/drift_suite.lua",
  },
}

return Manifest
