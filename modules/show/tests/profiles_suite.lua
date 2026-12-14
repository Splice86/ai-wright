local Profiles = require("modules.show.profiles")
local Settings = require("modules.core.settings")

local BASE = {
  { id = "window.full", type = "boolean", default = false },
  { id = "post.glow", type = "number", min = 0, max = 2, default = 0.5, scope = "scene" },
}
local ENTRIES = {
  { id = "a", settings = { { id = "a.speed", type = "number", min = 0, max = 10, default = 1 } } },
  { id = "b", settings = { { id = "b.size", type = "number", min = 0, max = 10, default = 2 } } },
}

local function memory()
  local file = {}
  return { read = function() return file.data end, write = function(data) file.data = data; return true end }, file
end

local function open(store)
  local schema = Profiles.schema(BASE, ENTRIES)
  local settings = Settings.new({ schema = schema })
  local profiles = Profiles.new({ settings = settings, schema = schema, store = store })
  profiles:load()
  return profiles, settings
end

return function(t)
  t.test("each scene keeps its own values, across a save and load", function()
    local store = memory()
    local profiles, settings = open(store)
    profiles:show("a"); settings:set("post.glow", 1.5); settings:set("window.full", true)
    profiles:show("b"); t.eq(profiles:get("post.glow"), 0.5, "b starts from the default")
    settings:set("post.glow", 0.1)
    profiles:show("a"); t.eq(profiles:get("post.glow"), 1.5)
    t.ok(profiles:save())
    local again = open(store)
    t.eq(again:get("window.full"), true)
    again:show("b"); t.near(again:get("post.glow"), 0.1, 1e-9)
    again:show("a"); t.near(again:get("post.glow"), 1.5, 1e-9)
  end)

  t.test("overrides show through get and the reader, not in the saved value", function()
    local profiles, settings = open(memory())
    profiles:show("a")
    local reader = profiles:reader()
    profiles:override({ ["a.speed"] = 7 })
    t.eq(reader:get("a.speed"), 7); t.eq(settings:get("a.speed"), 1); t.eq(profiles:view():get("a.speed"), 1)
    profiles:show("b")
    t.eq(profiles:get("a.speed"), 1, "changing scene clears the overrides")
  end)

  t.test("the view lists only the current scene's settings", function()
    local profiles = open(memory())
    profiles:show("a")
    local view = profiles:view()
    t.eq(#view:in_section("a"), 1); t.eq(#view:in_section("b"), 0)
    for _, section in ipairs(view:sections()) do t.ok(section ~= "b") end
  end)

  t.test("a saved value that no longer fits falls back to the default", function()
    local store, file = memory()
    file.data = { version = 1, values = {}, profiles = { a = { ["post.glow"] = 99 } } }
    local profiles = open(store)
    profiles:show("a")
    t.eq(profiles:get("post.glow"), 0.5)
  end)
end
