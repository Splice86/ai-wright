local Store = require("modules.core.store")

return function(t)
  t.test("defaults, paths, subscription and snapshot", function()
    local store = Store.new({
      defaults = { player = { hp = 10, name = "Ada" }, wave = 0 },
      schema = { ["player.hp"] = "number", ["player.name"] = "string", ["wave"] = "number" },
    })
    t.eq(store:get("player.hp"), 10)
    store:set("player.hp", 4)
    t.eq(store:get("player.hp"), 4)
    store:modify("wave", function(n) return n + 1 end)
    t.eq(store:get("wave"), 1)
    local changed = nil
    local off = store:subscribe(function(path) changed = path end)
    store:set("player.name", "Grace")
    t.eq(changed, "player.name")
    off()
    local snap = store:snapshot()
    store:set("player.hp", 99)
    store:restore(snap)
    t.eq(store:get("player.hp"), 4)
    t.eq(select(1, store:validate()), true)
  end)

  t.test("systems run in order and transactions roll back", function()
    local store = Store.new({ defaults = { n = 0 } })
    local order = {}
    store:add_system({ name = "high", order = 5, update = function(s) s:set("n", s:get("n") + 1); order[#order + 1] = "high" end })
    store:add_system({ name = "low", order = 1, update = function() order[#order + 1] = "low" end })
    store:update(0.1)
    t.eq(table.concat(order, ","), "low,high")
    t.eq(store:get("n"), 1)
    local ok, err = store:transaction(function(s)
      s:set("n", 50)
      error("abort")
    end)
    t.eq(ok, nil)
    t.contains(err, "abort")
    t.eq(store:get("n"), 1)
  end)

  t.test("validation reports bad fields", function()
    local store = Store.new({ defaults = { hp = "oops" }, schema = { hp = "number" } })
    local ok, errors = store:validate()
    t.eq(ok, false)
    t.eq(errors[1].path, "hp")
  end)
  t.test("reset() returns to the defaults given to new, and they stay unchanged", function()
    local defaults = { player = { hp = 100 }, wave = 0 }
    local store = Store.new({ defaults = defaults })
    defaults.wave = 99
    store:set("player.hp", 5)
    store:set("wave", 3)
    store:reset()
    t.eq(store:get("player.hp"), 100)
    t.eq(store:get("wave"), 0, "the caller's later change to its table does not leak in")
    store:set("player.hp", 1)
    store:reset()
    t.eq(store:get("player.hp"), 100, "a mutation after a reset does not alter the defaults")
    store:reset({ other = true })
    t.eq(store:get("other"), true); t.eq(store:get("wave"), nil, "reset(value) is unchanged")
  end)

  -- (AGENTS.md: never call a callback while iterating a list the caller owns.) A subscriber that
  -- unsubscribes itself must not shift the list so the next one is skipped, nor a system that
  -- removes itself skip the next system.
  t.test("subscribers and systems may remove or add themselves while they run", function()
    local store = Store.new({})
    local heard, stop = {}, nil
    stop = store:subscribe(function() heard[#heard + 1] = "A"; stop() end)
    local stop_c
    store:subscribe(function() heard[#heard + 1] = "B"; stop_c() end)       -- removes a later one
    stop_c = store:subscribe(function() heard[#heard + 1] = "C" end)
    store:subscribe(function() heard[#heard + 1] = "D"; store:subscribe(function() heard[#heard + 1] = "new" end) end)
    store:set("x", 1)
    t.eq(table.concat(heard, ","), "A,B,D", "C was removed before its turn; the new one waits")
    heard = {}
    store:set("x", 2)
    t.eq(table.concat(heard, ","), "B,D,new")
    local ran = {}
    store:add_system({ name = "once", update = function(s) ran[#ran + 1] = "once"; s:remove_system("once") end })
    store:add_system({ name = "after", order = 1, update = function(s)
      ran[#ran + 1] = "after"
      if not s.added then s.added = true; s:add_system({ name = "early", order = -1, update = function() ran[#ran + 1] = "early" end }) end
    end })
    store:add_system({ name = "last", order = 2, update = function() ran[#ran + 1] = "last" end })
    store:update(0)
    t.eq(table.concat(ran, ","), "once,after,last")
    ran = {}
    store:update(0)
    t.eq(table.concat(ran, ","), "early,after,last")
  end)

  -- Path parts must not go through tonumber blindly: "nan" would raise (a NaN key), and "0x10" or
  -- "1e3" would become numbers.
  t.test("only plain digits in a path are array indexes", function()
    local store = Store.new({ defaults = { list = { "a", "b" } } })
    t.eq(store:get("list.2"), "b")
    t.eq(pcall(store.set, store, "items.nan", 1), true)
    t.eq(store:get("items.nan"), 1)
    store:set("colors.0x10", "red"); store:set("colors.1e3", "blue")
    t.eq(store:get("colors")["0x10"], "red"); t.eq(store:get("colors")[16], nil)
    t.eq(store:get("colors")["1e3"], "blue"); t.eq(store:get("colors")[1000], nil)
  end)
end
