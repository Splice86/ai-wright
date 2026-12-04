-- Machine-readable index of modules.proc, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.proc.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no I/O), "adapter" (native or thread I/O), "service" (main-thread state)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "proc"

-- Native code this package loads, and where it has been run.
-- `arches` are those whose constants were checked against the headers; `tested` is where it has run.
Manifest.native = {
  library = "the C library through LuaJIT FFI (glibc 2.29 or newer for `cwd`, 2.34 or newer to close inherited descriptors)",
  arches = { "x64", "x86", "arm", "arm64" },
  tested = { "Linux x64, glibc 2.43" },
}

Manifest.modules = {
  {
    name = "proc", path = "modules/proc/init.lua", kind = "adapter", deterministic = false,
    summary = "Run another program with an argument list, a time limit, capped output and a result that says exactly how it ended; ending it ends everything it started.",
    entry = "proc.run({argv, timeout, grace, cwd, env, clear_env, input, max_output, on_output}, context) -> result; proc.start(same) -> handle | nil, result; handle:poll(wait) / wait / kill / running / close; proc.available()",
    dependencies = { "proc.posix" }, tests = "modules/proc/tests/proc_suite.lua",
  },
  {
    name = "proc.posix", path = "modules/proc/posix.lua", kind = "adapter", deterministic = false,
    summary = "The Linux FFI binding: posix_spawn with a process group, poll, non-blocking streams, waitpid.",
    entry = "posix.load / spawn / wait / read / send / reap / signal_group / destroy / adopt / sweep / close / environment / now",
    dependencies = { "ffi", "libc" }, tests = "modules/proc/tests/proc_suite.lua",
  },
}

return Manifest
