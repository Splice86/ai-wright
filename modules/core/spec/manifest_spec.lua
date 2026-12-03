local Manifest = require("modules.core.manifest")

return function(t)
  t.test("manifest describes stable modules", function()
    local index = Manifest.describe()
    t.eq(index.audience, "llm")
    t.ok(#index.modules > 10)
    local events = Manifest.get("events")
    t.ok(events)
    t.eq(events.kind, "pure")
    t.eq(events.deterministic, true)
    t.contains(events.tests, "events_spec")
  end)

  t.test("pure modules are discoverable", function()
    local names = Manifest.pure()
    t.ok(#names > 5)
    local found = false
    for _, name in ipairs(names) do if name == "ecs" then found = true end end
    t.eq(found, true)
  end)

  local fileio = require("modules.core.fileio")

  --- The source with comments removed: a rule about code must not trip on its own documentation.
  local function code_of(path)
    local text = fileio.read_all(path)
    if not text then return nil end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
      lines[#lines + 1] = (line:gsub("%-%-.*$", ""))
    end
    return table.concat(lines, "\n")
  end

  t.test("a pure module is pure: no love.*, and it requires only pure modules", function()
    local pure = {}
    for _, name in ipairs(Manifest.pure()) do pure[name] = true end
    for _, name in ipairs(Manifest.pure()) do
      local entry = Manifest.get(name)
      local code = code_of(entry.path)
      t.ok(code, entry.path .. " not found: run the specs from the repository root")
      t.eq(code:match("[^%w_]love%s*[%.%[]"), nil, name .. " is listed as pure but uses love.*")
      for required in code:gmatch('require%(?%s*"modules%.core%.([%w_%.]+)"') do
        t.ok(pure[required], name .. " is pure but requires " .. required .. ", which is not")
      end
      t.eq(code:match("[^%w_]io%.open"), nil, name .. " is listed as pure but opens files")
    end
  end)

  t.test("every path and test file the manifest names exists", function()
    for _, name in ipairs(Manifest.list()) do
      local entry = Manifest.get(name)
      t.ok(fileio.read_all(entry.path), name .. ": no file at " .. entry.path)
      t.ok(fileio.read_all(entry.tests), name .. ": no test file at " .. entry.tests)
    end
  end)

  t.test("the manifest lists what LÖVE already provides", function()
    t.ok(#Manifest.describe().builtins > 10)
    for _, builtin in ipairs(Manifest.builtins) do
      t.ok(builtin.need and builtin.use and builtin.layer, "a builtin entry needs need, use and layer")
    end
  end)

  t.test("manifest entries carry entry points and test paths", function()
    for _, name in ipairs(Manifest.list()) do
      local m = Manifest.get(name)
      t.ok(m.summary, name .. " has no summary")
      t.ok(m.entry, name .. " has no entry")
      t.ok(m.tests, name .. " has no test path")
      t.ok(m.path, name .. " has no path")
    end
  end)
end
