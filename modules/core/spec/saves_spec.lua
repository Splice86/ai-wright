local Saves = require("modules.core.saves")
local Store = require("modules.core.store")
local helpers = require("modules.core.spec.helpers")

local function fresh(name, opts)
  local dir = helpers.tmp_path("saves-" .. name)
  os.remove(dir .. "/index.json"); os.remove(dir .. "/slot1.json"); os.remove(dir .. "/slot1.json.bak"); os.remove(dir .. "/auto.json")
  opts = opts or {}
  opts.dir = dir
  local stamp = 0
  opts.clock = function() stamp = stamp + 1 return string.format("2026-01-01T00:00:%02dZ", stamp) end
  return Saves.new(opts), dir
end

return function(t)
  t.test("every source is saved and restored, in the order registered", function()
    local saves = fresh("round")
    local program = Store.new({ defaults = { gold = 5, wave = 1 } })
    local order = {}
    local settings = { volume = 0.5 }
    saves:source("store", function() return program:to_table() end, function(data) order[#order + 1] = "store" return program:from_table(data) end)
    saves:source("settings", function() return settings end, function(data) order[#order + 1] = "settings" settings = data return true end)
    local handle = saves:save("slot1", { label = "First", meta = { wave = 1 } })
    t.eq(handle.done, true); t.eq(handle.ok, true, handle.error)
    program:set("gold", 99); settings = { volume = 0 }
    local loading = saves:load("slot1")
    t.eq(loading.ok, true, loading.error)
    t.eq(program:get("gold"), 5); t.eq(settings.volume, 0.5)
    t.eq(table.concat(order, ","), "store,settings")
    t.eq(saves:exists("slot1"), true); t.eq(saves:exists("slot9"), false)
  end)

  t.test("slots are listed newest first, and deleting removes the slot from the list", function()
    local saves = fresh("list")
    saves:source("n", function() return { n = 1 } end, function() return true end)
    saves:save("slot1", { label = "Old" }); saves:save("auto", { label = "Newer", meta = { floor = 2 } })
    local list = saves:list()
    t.eq(#list, 2); t.eq(list[1].slot, "auto"); t.eq(list[1].meta.floor, 2); t.eq(list[2].label, "Old")
    saves:delete("auto")
    t.eq(#saves:list(), 1); t.eq(saves:exists("auto"), false)
  end)

  t.test("failures are reported with their reason and leave nothing half done", function()
    local saves = fresh("fail")
    local value = "original"
    saves:source("a", function() return { v = value } end, function(data) value = data.v return true end)
    saves:source("b", function() return { ok = true } end, function() return false, "wrong shape" end)
    t.eq(saves:save("bad name!").error, "a slot name is letters, digits, _ and -")
    t.contains(saves:load("slot1").error, "no save")
    saves:save("slot1")
    local loading = saves:load("slot1")
    t.eq(loading.ok, false); t.contains(loading.error, "source b refused the save: wrong shape")
    local broken = fresh("raise")
    broken:source("boom", function() error("cannot snapshot") end, function() return true end)
    t.contains(broken:save("slot1").error, "source boom failed")
    t.eq(broken:exists("slot1"), false, "nothing was written")
  end)

  t.test("an old save is migrated step by step; a missing step is an error", function()
    local v1, dir = fresh("migrate", { version = 1 })
    v1:source("data", function() return { hp = 10 } end, function() return true end)
    v1:save("slot1")
    local restored
    local v3 = Saves.new({ dir = dir, version = 3, migrations = {
      [1] = function(data) data.data.mana = 0 return data end,
      [2] = function(data) data.data.hp = data.data.hp * 10 return data end } })
    v3:source("data", function() return {} end, function(data) restored = data return true end)
    t.eq(v3:load("slot1").ok, true)
    t.eq(restored.hp, 100); t.eq(restored.mana, 0)
    local v9 = Saves.new({ dir = dir, version = 9 })
    v9:source("data", function() return {} end, function() return true end)
    t.contains(v9:load("slot1").error, "no migration from save version 1")
  end)

  t.test("with a worker pool the write leaves the frame and the handle finishes on update", function()
    if not (love and love.thread and love.timer) then t.skip("needs love.thread and love.timer") end
    local Jobs = require("modules.core.jobs")
    local jobs = Jobs.new({ threads = 1 })
    local saves = fresh("threads", { jobs = jobs })
    local value = 7
    saves:source("v", function() return { value = value } end, function(data) value = data.value return true end)
    local handle = saves:save("slot1")
    t.eq(handle.done, false, "save returns before the file is written")
    local started = love.timer.getTime()
    while saves:update() > 0 and love.timer.getTime() - started < 10 do love.timer.sleep(0.001) end
    t.eq(handle.ok, true, handle.error)
    value = 0
    local loading = saves:load("slot1")
    while saves:update() > 0 and love.timer.getTime() - started < 10 do love.timer.sleep(0.001) end
    t.eq(loading.ok, true, loading.error); t.eq(value, 7)
    jobs:shutdown()
  end)

  -- The slot "index" must not be saved to index.json, the slot list's own file; a bad name fails
  -- the handle rather than raising out of `save`.
  t.test("the slot name index is reserved, and the slot list survives the attempt", function()
    local saves = fresh("reserved")
    saves:source("n", function() return { n = 1 } end, function() return true end)
    t.eq(saves:save("slot1").ok, true)
    for _, name in ipairs({ "index", "Index", "INDEX" }) do
      local ok, handle = pcall(saves.save, saves, name)
      t.eq(ok, true, "save does not raise")
      t.eq(handle.done, true); t.eq(handle.ok, false)
      t.contains(tostring(handle.error), "reserved")
      t.eq(saves:load(name).ok, false)
      t.eq(saves:delete(name), false)
    end
    t.eq(#saves:list(), 1, "slot1 is still listed")
  end)

  t.test("inline, a raising write fails the handle instead of the caller", function()
    local saves = fresh("inline-raise")
    saves:source("n", function() return { n = 1 } end, function() return true end)
    local real = Saves.write_job
    Saves.write_job = function() error("disk on fire") end
    local ok, handle = pcall(saves.save, saves, "slot1")
    Saves.write_job = real
    t.eq(ok, true)
    t.eq(handle.ok, false); t.contains(tostring(handle.error), "disk on fire")
  end)

  -- Two saves on worker threads read, change and write the index at once; no entry may be lost.
  t.test("saves write one at a time, and every slot reaches the index", function()
    local Jobs = require("modules.core.jobs")
    if not (love and love.thread and love.timer and love.timer.sleep) then t.skip("needs love.thread") end
    local jobs = Jobs.new({ threads = 3 })
    local saves, dir = fresh("serial", { jobs = jobs })
    for n = 1, 6 do os.remove(dir .. "/s" .. n .. ".json"); os.remove(dir .. "/s" .. n .. ".json.bak") end
    saves:source("n", function() return { n = 1 } end, function() return true end)
    local handles = {}
    for n = 1, 6 do handles[n] = saves:save("s" .. n) end
    local in_flight = 0
    for _, pending in ipairs(saves.pending) do if pending.job then in_flight = in_flight + 1 end end
    t.eq(in_flight, 1, "one write at a time")
    t.eq(saves:busy(), true)
    local started = love.timer.getTime()
    while saves:busy() and love.timer.getTime() - started < 10 do saves:update(); love.timer.sleep(0.001) end
    for n = 1, 6 do t.eq(handles[n].ok, true, handles[n].error) end
    t.eq(#saves:list(), 6, "no entry was lost")
    jobs:shutdown()
  end)

  -- A later source refusing must not leave the earlier ones restored: no half-loaded program.
  t.test("a load that a later source refuses puts the earlier sources back", function()
    local saves = fresh("rollback")
    local world, rules = { gold = 5 }, { wave = 1 }
    local refuse = false
    saves:source("world", function() return { gold = world.gold } end, function(d) world.gold = d.gold return true end)
    saves:source("rules", function() return { wave = rules.wave } end, function(d)
      if refuse then return false, "unknown wave" end
      rules.wave = d.wave return true
    end)
    t.eq(saves:save("slot1").ok, true)
    world.gold, rules.wave, refuse = 99, 7, true
    local loading = saves:load("slot1")
    t.eq(loading.ok, false)
    t.contains(tostring(loading.error), "unknown wave")
    t.eq(world.gold, 99, "world was put back to what it held before the load")
    t.eq(rules.wave, 7)
  end)
end
