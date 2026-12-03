-- Machine-readable index of modules.addons, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.addons.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (files through injected functions, foreign code under a hook)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "addons"

Manifest.modules = {
  {
    name = "addons", path = "modules/addons/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: Addons.VERSION (the add-on API version manifests require) and lazy access to Format, Loader, Slot.",
    entry = "Addons.VERSION; Addons.Format / Loader / Slot",
    dependencies = { "none" }, tests = "modules/addons/tests/slot_suite.lua",
  },
  {
    name = "addons.format", path = "modules/addons/format.lua", kind = "pure", deterministic = true,
    summary = "The add-on manifest (name, version, description, kind, labels, entry, files, requires, permissions, needs) as data, mirrored in format.json for non-Lua hosts; validate with defaults, version constraints, host compatibility, label filters.",
    entry = "Format.fields; Format.validate(m) -> m | nil, problems; Format.compatible(m, {version, kinds, has, grants}) -> true | false, reasons; Format.matches(m, {labels, kind}); Format.satisfies(version, constraint); Format.parse_version",
    dependencies = { "none" }, tests = "modules/addons/tests/format_suite.lua",
  },
  {
    name = "addons.loader", path = "modules/addons/loader.lua", kind = "adapter", deterministic = true,
    summary = "Add-ons in folders: find by name (roots in order), list by label, check the manifest against the host, compile the entry fresh every time (no require cache), kept out of the JIT so a hang can be interrupted.",
    entry = "Loader.new{roots, read, list, manifest = optional|required, host, jit}; find(name); load(name) -> source | nil, reason; list(filter); Loader.has_module",
    dependencies = { "addons.format", "json" }, tests = "modules/addons/tests/loader_suite.lua",
  },
  {
    name = "addons.slot", path = "modules/addons/slot.lua", kind = "adapter", deterministic = false,
    summary = "One add-on at a time on a running host: switch (load and build first, then leave, enter, unload), reload with a state handoff between versions, stop; every call contained by a guard with load and frame hang limits; a failing add-on is unloaded and the slot falls back to what was in front before it.",
    entry = "Slot.new{load, context, methods, hang = {load, frame}, on_fault, clock}; switch(name, params) -> true | false, failure; reload(); stop(); update(dt); draw(...); input(event); status(); object(); ctx(); current(); faults(); snapshot()",
    dependencies = { "guard" }, tests = "modules/addons/tests/slot_suite.lua",
  },
}

return Manifest
