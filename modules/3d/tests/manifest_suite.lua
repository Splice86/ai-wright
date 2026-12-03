-- The 3d manifest: every module it names exists and loads, with its test file beside it.
local Manifest = require("modules.3d.manifest")

return function(t)
  local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close() end
    return file ~= nil
  end

  t.test("every module and test file the manifest names exists, and the module loads", function()
    t.ok(#Manifest.modules > 10)
    for _, m in ipairs(Manifest.modules) do
      t.ok(m.summary and m.entry and m.path and m.tests, m.name .. " needs summary, entry, path and tests")
      t.ok(exists(m.path), m.name .. ": no file at " .. m.path)
      t.ok(exists(m.tests), m.name .. ": no test file at " .. m.tests)
      local ok, why = pcall(require, (m.path:gsub("%.lua$", ""):gsub("/", ".")))
      t.ok(ok, m.name .. ": " .. tostring(why))
    end
  end)
end
