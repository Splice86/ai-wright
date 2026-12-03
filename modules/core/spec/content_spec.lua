local Content = require("modules.core.content")
local Fs = require("modules.core.fs")

local function registry()
  local content = Content.new()
  content:kind("item", { fields = { name = "string", price = { type = "number", min = 0 } } })
  content:kind("entity", { fields = {
    name = "string",
    hp = { type = "integer", min = 1, default = 10 },
    faction = { type = "string", one_of = { "player", "enemy" } },
    drops = { type = "list", of = "string", ref = "item", default = {} },
    sprite = { type = "string", optional = true },
  } })
  return content
end

local function folder(files) return Fs.memory(files) end

return function(t)
  t.test("a definition gets its defaults and its id; a copy is private", function()
    local content = registry()
    local grunt = content:add("entity", "grunt", { name = "Grunt", faction = "enemy" })
    t.eq(grunt.id, "grunt"); t.eq(grunt.hp, 10)
    local mine = content:copy("entity", "grunt")
    mine.hp = 1
    mine.drops[1] = "x"
    t.eq(content:get("entity", "grunt").hp, 10)
    t.eq(#content:get("entity", "grunt").drops, 0, "a default table is not shared between definitions")
    local missing, why = content:get("entity", "dragon")
    t.eq(missing, nil); t.contains(why, "dragon")
  end)

  t.test("typos, missing fields, wrong types and ranges are reported with the field", function()
    local content = registry()
    local def, errors = content:add("entity", "bad", { nmae = "Typo", hp = 0.5, faction = "pirate", drops = { 1 } })
    t.eq(def, nil)
    local text = Content.format(errors)
    t.contains(text, "entity bad.name: missing")
    t.contains(text, "entity bad.nmae: unknown field")
    t.contains(text, "bad.hp: expected integer")
    t.contains(text, "must be one of player, enemy")
    t.contains(text, "item 1: expected string")
    t.eq(content:has("entity", "bad"), false, "a refused definition is not stored")
    local _, again = content:add("item", "sword", { name = "Sword", price = -1 })
    t.contains(Content.format(again), "at least 0")
  end)

  t.test("content is data: a function is refused, and a file gets no globals", function()
    local content = registry()
    local def, errors = content:add("item", "trap", { name = "Trap", price = 1, on_use = function() end })
    t.eq(def, nil)
    t.contains(Content.format(errors), "plain data")
    local stored, load_errors = content:load_dir("item", "content/items", folder({
      ["content/items/sword.lua"] = 'return { name = "Sword", price = 10 }',
      ["content/items/cheat.lua"] = 'return { name = "Cheat", price = require("os").time() }',
      ["content/items/broken.lua"] = 'return {',
      ["content/items/readme.txt"] = 'not content',
    }))
    t.eq(stored, 1)
    t.eq(#load_errors, 2, "one bad file does not stop the others")
    t.contains(Content.format(load_errors), "no globals")
    t.contains(Content.format(load_errors), "content/items/broken.lua")
    t.eq(content:get("item", "sword").price, 10)
  end)

  t.test("a folder per kind loads in id order, subfolders included, and references are checked", function()
    local content = registry()
    local fs = folder({
      ["program/content/items/potion.lua"] = 'return { name = "Potion", price = 5 }',
      ["program/content/entities/grunt.lua"] = 'return { name = "Grunt", faction = "enemy", drops = { "potion" } }',
      ["program/content/entities/bosses/ogre.lua"] = 'return { name = "Ogre", faction = "enemy", hp = 90, drops = { "crown" } }',
    })
    t.eq(content:load_dir("item", "program/content/items", fs), 1)
    t.eq(content:load_dir("entity", "program/content/entities/", fs), 2)
    t.eq(table.concat(content:ids("entity"), ","), "grunt,ogre")
    t.eq(content:all("entity")[2].hp, 90)
    local ok, errors = content:validate()
    t.eq(ok, false)
    t.eq(#errors, 1)
    t.contains(Content.format(errors), "entity ogre.drops: no item named crown")
    t.eq(content:describe().entity, 2)
  end)

  t.test("duplicate ids and unknown kinds are errors, not overwrites", function()
    local content = registry()
    content:add("item", "sword", { name = "Sword", price = 1 })
    local def, errors = content:add("item", "sword", { name = "Other", price = 2 })
    t.eq(def, nil); t.contains(Content.format(errors), "duplicate id")
    t.eq(content:get("item", "sword").name, "Sword")
    def, errors = content:add("spell", "fire", {})
    t.contains(Content.format(errors), "unknown kind")
    t.ok(#content:errors() >= 2)
  end)

  -- A definition that refers to itself is reported and not copied: a stack overflow would
  -- escape load_dir and lose every later file.
  t.test("a definition that refers to itself is reported, and the other files still load", function()
    local content = Content.new()
    content:kind("item", { open = true, fields = { name = "string" } })
    local ok, stored, errors = pcall(content.load_dir, content, "item", "items", folder({
      ["items/a_loop.lua"] = 'local t = { name = "loop" }; t.self = t; return t',
      ["items/b_sword.lua"] = 'return { name = "Sword" }',
    }))
    t.eq(ok, true, tostring(stored))
    t.eq(stored, 1)
    t.eq(content:has("item", "b_sword"), true)
    t.eq(content:has("item", "a_loop"), false)
    t.eq(#errors, 1, "one error, not one per field")
    t.contains(errors[1].error, "refers to itself")
  end)
end
