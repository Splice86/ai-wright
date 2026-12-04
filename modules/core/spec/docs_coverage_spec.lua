-- Every public function in the listed modules has a comment above it or a mention in its
-- module's header. The check itself is `modules/core/spec/docs_coverage.lua`; extend the
-- list below as more modules get their docstring pass.
local DocsCoverage = require("modules.core.spec.docs_coverage")

local function under(prefix, names)
  local out = {}
  for _, name in ipairs(names) do out[#out + 1] = prefix .. name .. ".lua" end
  return out
end

local FILES = {}
local function add(list) for _, path in ipairs(list) do FILES[#FILES + 1] = path end end

add(under("modules/core/", {
  -- program-side modules
  "desktop", "ecs", "gameinput", "control", "events", "fsm", "store", "time", "utf8x", "rng",
  "spatial", "commands", "double_buffer", "dirty", "persist", "pool", "field", "audit",
  -- demo and services
  "sheet", "mathx", "tween", "grid",
  "heap", "collide", "camera", "anim", "content", "scenes", "fs", "assets", "audio", "jobs",
  "replay", "profile", "imagediff", "saves", "reactions", "drawlist", "render", "batch", "i18n",
  "settings", "physics", "json", "host", "guard", "notify", "crash", "gio",
}))
add(under("modules/core/dev/", {
  "bridge", "capture", "context", "init", "ledger", "overlay", "protocol", "reload",
  "testing", "testkit", "testrun", "test_worker", "text", "watchdog", "fuzz",
}))
add(under("modules/3d/", {
  "math3d", "camera3d", "collide3d", "mover3d", "meshgen", "scene3d", "mesh3d", "render3d",
  "shaders3d", "level3d", "voxel", "voxelmesh", "particles3d", "verlet", "terrain3d", "nav3d",
  "zones3d", "platforms3d", "gltf", "meshjobs", "obj", "models",
}))
add(under("modules/llm/", {
  "agent", "client", "conversation", "credentials", "manifest", "message", "providers",
  "tools", "transcript", "sse", "transport",
}))
add(under("modules/db/", { "init", "db", "conn", "sqlite", "manifest" }))
add(under("modules/tray/", { "init", "tray", "protocol", "host", "manifest" }))
add(under("modules/proc/", { "init", "posix", "manifest" }))
add(under("modules/tray/helpers/", { "menu", "sni", "run" }))
add({ "modules/demo3d/art.lua", "modules/web/update.lua", "modules/web/oauth.lua" })

return function(t)
  t.test("the checker: a comment, a run under one, or a header mention documents a function", function()
    local missing = DocsCoverage.scan(table.concat({
      "-- Thing: the header names `named` and calls thing:called().",
      "local M = {}",
      "--- Documented.",
      "function M.a() end",
      "function M.b() end",          -- in a run under a comment
      "",
      "function M.c() end",          -- missing
      "function M:named() end",
      "function M:called() end",
      "function M:value() end",      -- missing: not a mention form
      "M.d = function() end",        -- missing
      "function M._private() end",
      "  function M.indented() end", -- not top level
      "return M",
    }, "\n"))
    local names = {}
    for _, m in ipairs(missing) do names[#names + 1] = m.name .. "@" .. m.line end
    t.eq(table.concat(names, ","), "M.c@7,M:value@10,M.d@11")
  end)

  DocsCoverage.check(t, FILES)
end
