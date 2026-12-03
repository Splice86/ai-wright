local ECS = require("modules.core.ecs")

local function world()
  local w = ECS.new()
  w:define("position", { default = { x = 0, y = 0 } })
  w:define("velocity", { default = { x = 0, y = 0 } })
  w:define("health", { default = { hp = 10 } })
  return w
end

return function(t)
  t.test("spawn, components, tags and despawn", function()
    local w = world()
    local id = w:spawn({ position = { x = 2, y = 3 }, tag = nil })
    t.ok(w:alive(id))
    t.eq(w:get(id, "position").x, 2)
    t.eq(w:add(id, "velocity"), true)
    t.eq(w:get(id, "velocity").x, 0)
    t.eq(w:set(id, "health", { hp = 4 }), true)
    t.eq(w:get(id, "health").hp, 4)
    w:patch(id, "health", { hp = 1 })
    t.eq(w:get(id, "health").hp, 1)
    w:tag(id, "enemy")
    t.eq(w:has_tag(id, "enemy"), true)
    t.eq(w:remove(id, "health").hp, 1)
    t.eq(w:has(id, "health"), false)
    t.eq(w:despawn(id), true)
    t.eq(w:alive(id), false)
  end)

  t.test("queries filter by components, exclusions and tags", function()
    local w = world()
    local a = w:spawn({ position = {} })
    local b = w:spawn({ position = {}, velocity = {} })
    local c = w:spawn({ position = {}, velocity = {}, health = {} })
    w:tag(c, "target")
    local ids = {}
    for id in w:query({ "position", "velocity" }) do ids[#ids + 1] = id end
    t.eq(#ids, 2)
    t.eq(ids[1], b)
    t.eq(ids[2], c)
    t.eq(w:count_with({ "position", "velocity" }, { without = { "health" } }), 1)
    t.eq(w:first({ "position" }, { tag = "target" }), c)
    local seen = 0
    w:each({ "position" }, function() seen = seen + 1 end)
    t.eq(seen, 3)
    t.ok(a ~= b and b ~= c)
  end)

  t.test("systems run in order and per-entity", function()
    local w = world()
    local id = w:spawn({ position = { x = 0, y = 0 }, velocity = { x = 2, y = 0 } })
    local order = {}
    w:add_system({ name = "later", order = 5, update = function() order[#order + 1] = "later" end })
    w:add_system({ name = "first", order = 1, update = function() order[#order + 1] = "first" end })
    w:add_system({
      name = "movement", order = 3, requires = { "position", "velocity" },
      each = function(entity, position, velocity, dt)
        t.eq(entity, id)
        position.x = position.x + velocity.x * dt
      end,
    })
    w:update(0.5)
    t.eq(#w.errors, 0, w.errors[1] and w.errors[1].error or "system error")
    t.eq(w:get(id, "position").x, 1)
    t.eq(table.concat(order, ","), "first,later")
  end)

  t.test("snapshot and restore preserve entities, components and tags", function()
    local w = world()
    local id = w:spawn({ position = { x = 7, y = 8 }, health = { hp = 3 } })
    w:tag(id, "enemy")
    local snap = w:snapshot()
    w:despawn(id)
    t.eq(w:alive(id), false)
    t.eq(w:restore(snap), true)
    t.eq(w:alive(id), true)
    t.eq(w:get(id, "position").x, 7)
    t.eq(w:get(id, "health").hp, 3)
    t.eq(w:has_tag(id, "enemy"), true)
  end)

  t.test("queries visit ascending IDs, whatever happened before, and after a JSON round trip", function()
    local json = require("modules.core.json")
    local w = world()
    local ids = {}
    for index = 1, 40 do ids[index] = w:spawn({ position = { x = index } }) end
    for index = 1, 40, 3 do w:despawn(ids[index]) end
    w:add(ids[2], "velocity")            -- an old entity gains a component after newer ones
    w:add(ids[30], "velocity")
    w:add(ids[5], "velocity")
    t.eq(table.concat(w:ids({ "velocity" }), ","), "2,5,30")
    local before = table.concat(w:ids({ "position" }), ",")
    local restored = world()
    t.eq(restored:restore(json.decode(json.encode(w:snapshot()))), true)
    t.eq(table.concat(restored:ids({ "position" }), ","), before)
    t.eq(restored:get(ids[2], "position").x, 2)
    t.eq(restored:entity_count(), w:entity_count())
    t.eq(restored:spawn(), 41, "IDs are never reused after a restore")
  end)

  t.test("spawning and despawning inside a loop is safe", function()
    local w = world()
    for index = 1, 6 do w:spawn({ health = { hp = index } }) end
    local visited = {}
    for id, health in w:query({ "health" }) do
      visited[#visited + 1] = id
      if id == 2 then w:despawn(3); w:remove(4, "health") end
      if health.hp == 1 then w:spawn({ health = { hp = 99 } }) end
    end
    t.eq(table.concat(visited, ","), "1,2,5,6", "3 and 4 stopped matching; the newcomer waits for the next query")
    t.eq(w:count_with({ "health" }), 5, "1, 2, 5, 6 and the newcomer")
    local seen = 0
    w:add_system({ name = "reaper", requires = { "health" }, each = function(id) seen = seen + 1; w:despawn(id) end })
    w:update(0)
    t.eq(seen, 5)
    t.eq(w:entity_count(), 1, "only the entity that lost its health component is left")
    t.eq(#w.errors, 0)
  end)

  t.test("heavy churn keeps the columns compact and the order right", function()
    local w = world()
    local keep = {}
    for round = 1, 20 do
      local batch = {}
      for index = 1, 50 do batch[index] = w:spawn({ position = {} }) end
      for index = 1, 50 do if index % 10 ~= 0 then w:despawn(batch[index]) else keep[#keep + 1] = batch[index] end end
    end
    t.eq(table.concat(w:ids({ "position" }), ","), table.concat(keep, ","))
    t.ok(#w.stores.position.ids < 400, "stale slots are reclaimed, got " .. #w.stores.position.ids)
  end)

  t.test("a system with five components and one with a tag filter both run", function()
    local w = ECS.new()
    for _, name in ipairs({ "a", "b", "c", "d", "e" }) do w:define(name) end
    local id = w:spawn({ a = 1, b = 2, c = 3, d = 4, e = 5 })
    local other = w:spawn({ a = 1 })
    w:tag(other, "marked")
    local sum, tagged = 0, {}
    w:add_system({ name = "five", requires = { "a", "b", "c", "d", "e" },
      each = function(_, a, b, c, d, e, dt) sum = a + b + c + d + e + dt end })
    w:add_system({ name = "tagged", requires = { "a" }, tag = "marked",
      each = function(entity) tagged[#tagged + 1] = entity end })
    w:update(0.5)
    t.eq(#w.errors, 0, w.errors[1] and w.errors[1].error)
    t.eq(sum, 15.5)
    t.eq(#tagged, 1)
    t.eq(tagged[1], other)
    t.eq(table.concat(w:system_order(), ","), "five,tagged")
    t.ok(id)
  end)

  t.test("a component validator rejects bad data", function()
    local w = ECS.new()
    w:define("hp", { validate = function(v) return type(v) == "number" and v >= 0, "hp must be >= 0" end })
    local id = w:spawn()
    t.eq(w:add(id, "hp", 3), true)
    local ok, why = w:add(w:spawn(), "hp", -1)
    t.eq(ok, false)
    t.contains(why, "hp")
  end)
  t.test("patch runs the validator and emits component_set, like set", function()
    local Events = require("modules.core.events")
    local bus = Events.new()
    local w = ECS.new({ events = bus })
    w:define("health", { validate = function(v) return type(v.hp) == "number" and v.hp >= 0, "hp must be >= 0" end })
    local sets = {}
    bus:on("component_set", function(payload) sets[#sets + 1] = payload end)
    local id = w:spawn({ health = { hp = 5 } })
    local ok, why = w:patch(id, "health", { hp = -1 })
    t.eq(ok, false); t.contains(why, "hp must be")
    t.eq(w:get(id, "health").hp, 5, "a refused patch leaves the component as it was")
    t.eq(#sets, 0)
    local stored = w:get(id, "health")
    t.eq(w:patch(id, "health", { hp = 2 }), true)
    t.eq(w:get(id, "health"), stored, "patched in place")
    t.eq(stored.hp, 2)
    t.eq(#sets, 1); t.eq(sets[1].id, id); t.eq(sets[1].name, "health"); t.eq(sets[1].value.hp, 2)
  end)

  t.test("clear_entities does not restart ids", function()
    local w = world()
    local a = w:spawn({ position = {} })
    local b = w:spawn({ position = {} })
    w:clear_entities()
    t.eq(w:entity_count(), 0)
    local c = w:spawn({ position = {} })
    t.ok(c > b and c > a, "a new id is never a reused one: " .. tostring(c))
  end)

  -- A system that adds an earlier-ordered one must not re-sort the list under the loop (it would
  -- run twice), and one that removes itself must not make the next system skip a turn.
  t.test("systems may add or remove systems while the world updates", function()
    local world = ECS.new()
    local ran = {}
    world:add_system({ name = "a", order = 10, update = function(w)
      ran[#ran + 1] = "a"
      if not w.added then w.added = true; w:add_system({ name = "early", order = 0, update = function() ran[#ran + 1] = "early" end }) end
    end })
    world:add_system({ name = "once", order = 15, update = function(w) ran[#ran + 1] = "once"; w:remove_system("once") end })
    world:add_system({ name = "b", order = 20, update = function() ran[#ran + 1] = "b" end })
    world:update(0)
    t.eq(table.concat(ran, ","), "a,once,b")
    ran = {}
    world:update(0)
    t.eq(table.concat(ran, ","), "early,a,b")
  end)
end
