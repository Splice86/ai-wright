-- The promises every portable module makes: repeatable order, failures that are never
-- silent, success that never looks like refusal, and state that survives a save.
local Commands = require("modules.core.commands")
local DoubleBuffer = require("modules.core.double_buffer")
local FSM = require("modules.core.fsm")
local GameInput = require("modules.core.gameinput")
local Pool = require("modules.core.pool")
local RNG = require("modules.core.rng")
local Spatial = require("modules.core.spatial")
local Store = require("modules.core.store")
local Time = require("modules.core.time")
local json = require("modules.core.json")

return function(t)
  t.test("commands: success is truthy, refusal is nil and a reason, from validate or apply", function()
    local state = { gold = 5 }
    local commands = Commands.new({ state = state })
    commands:define("earn", { apply = function(s, p) s.gold = s.gold + p.n end })     -- returns nothing
    commands:define("buy", { apply = function(s, p)
      if s.gold < p.cost then return nil, "not enough gold" end
      s.gold = s.gold - p.cost
      return s.gold
    end })
    t.eq(commands:dispatch("earn", { n = 1 }), true, "apply returned nothing: still a success")
    local result, why = commands:dispatch("buy", { cost = 100 })
    t.eq(result, nil); t.eq(why, "not enough gold")
    t.eq(commands:last().ok, false, "a refusal by apply is recorded as a failure")
    t.eq(commands:dispatch("buy", { cost = 6 }), 0, "a result of 0 is a success")
    commands:enqueue("buy", { cost = 100 }); commands:enqueue("earn", { n = 2 })
    local applied, failed = commands:drain(nil, { continue = true })
    t.eq(applied, 1); t.eq(failed, 1)
    t.eq(commands:pending(), 0)
    t.eq(table.concat(commands:names(), ","), "buy,earn")
  end)

  t.test("commands: history is bounded and silent commands emit no fact", function()
    local heard = 0
    local bus = require("modules.core.events").new()
    bus:on("command", function() heard = heard + 1 end)
    local commands = Commands.new({ state = {}, events = bus, history = 10 })
    commands:define("tick", { apply = function() end })
    for _ = 1, 100 do commands:dispatch("tick", nil, { silent = true }) end
    t.eq(heard, 0)
    t.eq(#commands:history(), 10)
    t.eq(commands:history()[10].seq, 100)
    commands:dispatch("tick")
    t.eq(heard, 1)
  end)

  t.test("rng: small seeds do not all open with the same roll", function()
    local firsts = {}
    for seed = 1, 60 do firsts[RNG.new(seed):int(1, 6)] = true end
    local distinct = 0
    for _ in pairs(firsts) do distinct = distinct + 1 end
    t.eq(distinct, 6, "seeds 1..60 cover every face on the first roll")
    local rng = RNG.new(99)
    local sum = 0
    for _ = 1, 2000 do sum = sum + rng:normal(10, 2) end
    t.near(sum / 2000, 10, 0.2)
    local list = { 1, 2, 3, 4, 5 }
    local sample = rng:sample(list, 3)
    t.eq(#sample, 3); t.eq(#list, 5)
    t.ok(sample[1] ~= sample[2] and sample[2] ~= sample[3] and sample[1] ~= sample[3])
    local value = rng:range(5, 6)
    t.ok(value >= 5 and value < 6)
    local saved = json.decode(json.encode(rng:save()))
    local next_value = rng:next_int()
    local other = RNG.new(1)
    other:restore(saved)
    t.eq(other:next_int(), next_value, "a saved generator continues the same sequence after JSON")
  end)

  t.test("time: a handle cancels itself, and a failing timer is recorded", function()
    local clock = Time.new({ step = 0.1 })
    local fired = 0
    local handle = clock:every(0.1, function() fired = fired + 1 end)
    clock:after(0.1, function() error("timer broke") end)
    clock:step_once(); clock:step_once()
    t.eq(fired, 2)
    t.eq(handle:cancel(), true)
    clock:step_once()
    t.eq(fired, 2)
    t.eq(#clock:errors(), 1)
    t.contains(clock:errors()[1].error, "timer broke")
    t.eq(clock:timer_count(), 0)
  end)

  t.test("store: a failing system is recorded and does not stop the others", function()
    local store = Store.new({ defaults = { n = 0, deep = { list = { 10, 20 } } } })
    store:add_system({ name = "broken", order = 1, update = function() error("system broke") end })
    store:add_system({ name = "counter", order = 2, update = function(s) s:set("n", s:get("n") + 1) end })
    store:update(0.1)
    t.eq(store:get("n"), 1)
    t.eq(#store:errors(), 1)
    t.eq(store:errors()[1].system, "broken")
    t.eq(store:get("deep.list.2"), 20, "a numeric path part indexes an array")
    t.eq(store:get("deep.list.2"), 20, "and the cached path gives the same answer")
    t.eq(store:set_system("broken", false), true)
    store:update(0.1)
    t.eq(#store:errors(), 1)
  end)

  t.test("pool: active objects are visited in a repeatable order and may be released on the way", function()
    local pool = Pool.new({ create = function() return {} end })
    local items = {}
    for index = 1, 5 do items[index] = pool:acquire(); items[index].n = index end
    local seen = {}
    pool:each_active(function(object)
      seen[#seen + 1] = object.n
      if object.n % 2 == 1 then pool:release(object) end
    end)
    t.eq(table.concat(seen, ","), "5,4,3,2,1")
    t.eq(pool:stats().active, 2)
    t.eq(pool:release(items[1]), false, "a double release is refused")
    pool:release_all()
    t.eq(pool:stats().active, 0); t.eq(pool:stats().free, 5)
  end)

  t.test("spatial: queries are sorted, updates inside a cell are free, nearest breaks ties by id", function()
    local grid = Spatial.new({ cell = 64 })
    for _, id in ipairs({ 9, 3, 7, 1 }) do grid:insert(id, 10, 10, 4, 4) end
    grid:insert("rock", 20, 20, 4, 4)
    local ids = grid:query(0, 0, 60, 60)
    t.eq(table.concat(ids, ","), "1,3,7,9,rock")
    local buckets = grid:stats().buckets
    grid:update(3, 12, 12, 4, 4)
    t.eq(grid:stats().buckets, buckets)
    local x = grid:box(3)
    t.eq(x, 12)
    grid:update(3, 300, 10, 4, 4)
    t.eq(table.concat(grid:query(0, 0, 60, 60), ","), "1,7,9,rock")
    t.eq(#grid:query_rect(0, 0, 11, 11), 3, "only boxes that really overlap")
    local id, distance = grid:nearest(0, 0, 100, function(candidate) return candidate ~= 1 end)
    t.eq(id, 7); t.near(distance, math.sqrt(200), 1e-9)
    t.eq(grid:nearest(1000, 1000, 10), nil)
    local reuse = {}
    t.eq(grid:query(0, 0, 60, 60, reuse), reuse, "a query can fill the caller's list")
    grid:insert(5, -70, -70)
    t.eq(grid:query(-80, -80, 20, 20)[1], 5, "negative coordinates work")
  end)

  t.test("fsm: wildcard transitions, recorded errors, and a state that survives a save", function()
    local fsm = FSM.new({
      initial = "idle",
      states = { idle = {}, run = { update = function() error("run broke") end }, dead = {}, menu = {} },
      transitions = {
        { from = "idle", on = "go", to = "run" },
        { from = { "idle", "run" }, on = "rest", to = "idle" },
        { from = "*", on = "die", to = "dead" },
      },
    })
    t.eq(fsm:fire("go"), true)
    fsm:update(0.1)
    t.eq(#fsm:errors(), 1)
    t.eq(fsm:errors()[1].state, "run")
    t.eq(fsm:fire("rest"), true)
    fsm:push("menu", { page = 2 })
    local saved = json.decode(json.encode(fsm:to_table()))
    local other = FSM.new({ states = fsm.states, transitions = fsm.transitions })
    t.eq(other:from_table(saved), true)
    t.eq(other:state(), "menu"); t.eq(other:current_payload().page, 2)
    other:pop()
    t.eq(other:state(), "idle")
    t.eq(other:fire("die"), true)
    local ok, why = other:from_table({ current = "flying" })
    t.eq(ok, false); t.contains(why, "flying")
  end)

  t.test("double buffer: sync copies the read side so a partial step starts from the present", function()
    local buffer = DoubleBuffer.new({ 1, 2, 3 }, { 0, 0, 0 })
    local back = buffer:sync()
    back[2] = 9
    t.eq(buffer:read()[2], 2)
    buffer:swap()
    t.eq(table.concat(buffer:read(), ","), "1,9,3")
  end)

  t.test("program input: mouse and gamepad are keys, and a stick has a round dead zone", function()
    local keys = GameInput.new({ platform = "linux" })
    keys:bind("fire", { "space", "mouse:1", "pad:a" })
    keys:bind("left", { "a", "pad:leftx:neg" })
    keys:bind("right", { "d", "pad:leftx:pos" })
    keys:mousepressed(1)
    t.eq(keys:pressed("fire"), true)
    keys:update(0)
    keys:gamepadpressed("a")
    t.eq(keys:down("fire"), true)
    keys:mousereleased(1)
    t.eq(keys:down("fire"), true, "still held on the pad")
    keys:gamepadreleased("a")
    t.eq(keys:down("fire"), false)
    keys:gamepadaxis("leftx", -0.9)
    t.eq(keys:axis("left", "right"), -1)
    keys:gamepadaxis("leftx", 0.1)
    t.eq(keys:axis("left", "right"), 0)
    local x, y = keys:stick("left")
    t.eq(x, 0); t.eq(y, 0)
    keys:gamepadaxis("leftx", 1); keys:gamepadaxis("lefty", 1)
    x, y = keys:stick("left")
    t.near(math.sqrt(x * x + y * y), 1, 1e-9, "a full diagonal is not faster than a full axis")
    keys:focus_lost()
    x = keys:stick("left")
    t.eq(x, 0)
    t.eq(keys:down("right"), false)
  end)
end
