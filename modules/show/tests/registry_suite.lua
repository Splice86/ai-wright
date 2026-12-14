local Registry = require("modules.show.registry")
local Fs = require("modules.core.fs")

local function new() return { made = true } end

return function(t)
  t.test("scenes come in order, and broken ones are reported instead of vanishing", function()
    local fs = Fs.memory({ ["x/scenes/b.lua"] = "", ["x/scenes/a.lua"] = "", ["x/scenes/broken.lua"] = "",
      ["x/scenes/empty.lua"] = "", ["x/scenes/twin.lua"] = "", ["x/scenes/notes.txt"] = "" })
    local mods = {
      ["x.scenes.a"] = { id = "a", order = 20, new = new },
      ["x.scenes.b"] = { id = "b", label = "Bee", order = 10, new = new },
      ["x.scenes.empty"] = {},
      ["x.scenes.twin"] = { id = "a", new = new },
    }
    local entries, problems = Registry.list(fs, "x/scenes/", function(name)
      return mods[name] or error("boom " .. name)
    end)
    t.eq(#entries, 2)
    t.eq(entries[1].id, "b"); t.eq(entries[1].label, "Bee")
    t.eq(entries[2].id, "a"); t.eq(entries[2].label, "a")
    t.eq(#problems, 3)
    t.eq(Registry.new(entries[1], {}).made, true)
  end)
end
