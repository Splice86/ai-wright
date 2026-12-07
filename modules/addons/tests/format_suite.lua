-- The add-on manifest: what passes, what is refused and why, the defaults, version constraints, the host check,
-- label filters, and that format.json (for hosts that are not Lua) says exactly what format.lua says.
local Format = require("modules.addons.format")
local json = require("modules.core.json")

local GOOD = { name = "room1", version = "1.2.0", description = "The room1 lights" }

local function with(extra)
  local out = {}
  for k, v in pairs(GOOD) do out[k] = v end
  for k, v in pairs(extra) do out[k] = v end
  return out
end

local function same(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

return function(t)
  t.test("a minimal manifest passes, with the defaults filled in and other keys kept", function()
    local m = assert(Format.validate(with({ opened_by = "the core" })))
    t.eq(m.kind, "module"); t.eq(m.entry, "program.lua"); t.eq(#m.labels, 0)
    t.eq(m.files[1], "program.lua"); t.eq(#m.permissions, 0); t.eq(type(m.requires), "table")
    t.eq(m.opened_by, "the core", "a host's own keys are kept")
  end)

  t.test("a full manifest passes", function()
    local m = assert(Format.validate(with({
      kind = "launcher", labels = { "room1", "lights", "room:room1" }, entry = "src/main.lua",
      files = { "src/main.lua", "icons/bulb.png" }, version = "2.0.0-rc.1",
      requires = { ai_wright = ">=1.0", modules = { "modules.core.widgets" } },
      permissions = { "emit", "network" }, needs = { services = { "mqtt" } },
    })))
    t.eq(m.entry, "src/main.lua"); t.eq(m.labels[3], "room:room1")
  end)

  t.test("required fields, types and shapes are refused, one sentence each", function()
    local _, problems = Format.validate({ version = "1.0", description = "" , labels = "x" })
    local text = table.concat(problems, "\n")
    t.contains(text, "name is missing"); t.contains(text, "version is not valid")
    t.contains(text, "description is empty"); t.contains(text, "labels must be a list")
    t.eq(select(2, Format.validate("text"))[1], "the manifest must be a JSON object")
    t.eq(select(2, Format.validate({ 1, 2 }))[1], "the manifest must be a JSON object")
  end)

  t.test("names, labels and permissions keep to their characters", function()
    t.ok(not Format.validate(with({ name = "9lives" })))
    t.ok(not Format.validate(with({ name = "a b" })))
    t.ok(not Format.validate(with({ labels = { "Room1" } })), "labels are lower case")
    t.ok(not Format.validate(with({ permissions = { "rm -rf" } })))
    t.ok(not Format.validate(with({ requires = { ai_wright = "latest" } })))
    t.ok(not Format.validate(with({ requires = { modules = { "a;b" } } })))
    t.ok(not Format.validate(with({ needs = { "a list" } })), "needs is an object")
  end)

  t.test("entry and files stay inside the add-on", function()
    for _, path in ipairs({ "../evil.lua", "/etc/program.lua", "a/../../b.lua", "./program.lua", "a//b.lua" }) do
      t.ok(not Format.validate(with({ entry = path })), path)
      t.ok(not Format.validate(with({ files = { path } })), path)
    end
    t.ok(not Format.validate(with({ entry = "program.txt" })), "the entry is a .lua file")
  end)

  t.test("version constraints: >=, ^ and bare mean the same major, = exactly", function()
    t.ok(Format.satisfies("1.4.0", ">=1.2")); t.ok(Format.satisfies("2.0.0", ">=1.2"))
    t.ok(Format.satisfies("1.4.0", "^1.2")); t.ok(not Format.satisfies("2.0.0", "^1.2"))
    t.ok(Format.satisfies("1.2.0", "1.2")); t.ok(not Format.satisfies("1.1.9", "1.2"))
    t.ok(Format.satisfies("1.2.3", "=1.2.3")); t.ok(not Format.satisfies("1.2.4", "=1.2.3"))
    local ok, why = Format.satisfies("1.0.0", ">=1.1")
    t.eq(ok, false); t.contains(why, "needs ai-wright add-on API >=1.1, this is 1.0.0")
  end)

  t.test("compatible: the API version, the kinds, modules and permissions the host has", function()
    local m = assert(Format.validate(with({ kind = "launcher", requires = { ai_wright = "^1.0", modules = { "x.y" } },
                                            permissions = { "network" } })))
    t.ok(Format.compatible(m, { version = "1.3.0" }), "unchecked parts pass")
    local ok, reasons = Format.compatible(m, { version = "2.0.0", kinds = { "process" },
                                               has = function() return false end, grants = { "emit" } })
    t.eq(ok, false); t.eq(#reasons, 4)
    t.contains(table.concat(reasons, "\n"), "does not run kind \"launcher\"")
    t.contains(table.concat(reasons, "\n"), "needs x.y")
    t.contains(table.concat(reasons, "\n"), "permission network")
    t.ok(Format.compatible(m, { version = "1.0.0", kinds = { "launcher" }, has = function() return true end,
                                grants = { "network" } }))
  end)

  t.test("matches: every label asked for, and the kind", function()
    local m = assert(Format.validate(with({ kind = "launcher", labels = { "room1", "lights" } })))
    t.ok(Format.matches(m, nil)); t.ok(Format.matches(m, { labels = { "room1" } }))
    t.ok(Format.matches(m, { labels = { "lights", "room1" }, kind = "launcher" }))
    t.ok(not Format.matches(m, { labels = { "room1", "camera" } }))
    t.ok(not Format.matches(m, { kind = "process" }))
  end)

  t.test("format.json is format.lua, for hosts that are not Lua", function()
    local text
    local handle = io.open("modules/addons/format.json", "rb")
    if handle then text = handle:read("*a"); handle:close()
    else require("love.filesystem"); text = love.filesystem.read("modules/addons/format.json") end
    local mirror = json.decode(assert(text, "format.json is missing"))
    t.eq(mirror.file, Format.FILE)
    t.ok(same(mirror.fields, Format.fields),
      "format.json differs from format.lua; regenerate it: " .. json.encode({ fields = Format.fields }))
  end)

  t.test("patterns use only what Lua patterns and regular expressions read the same way", function()
    local function walk(rules)
      for _, rule in ipairs(rules) do
        if rule.pattern then
          t.ok(not rule.pattern:find("[%%%(%)|{}\\]"), tostring(rule.key) .. ": " .. rule.pattern)
        end
        if rule.items then walk({ rule.items }) end
        if rule.fields then walk(rule.fields) end
      end
    end
    walk(Format.fields)
  end)
end
