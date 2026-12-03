local Events = require("modules.core.events")

local function available()
  if not (love and love.physics) then pcall(require, "love.physics") end
  return love ~= nil and love.physics ~= nil
end

return function(t)
  if not available() then t.skip("needs love.physics") end
  local Physics = require("modules.core.physics")

  t.test("a body falls onto a floor, rests there, and the contact is reported as a fact", function()
    local bus = Events.new()
    local contacts = {}
    bus:on("contact_began", function(payload) contacts[#contacts + 1] = tostring(payload.a) .. "+" .. tostring(payload.b) end)
    local physics = Physics.new({ gravity_y = 900, events = bus })
    t.eq(physics:add("floor", { type = "static", shape = "box", x = 200, y = 300, w = 400, h = 20 }), true)
    t.eq(physics:add(7, { type = "dynamic", shape = "box", x = 200, y = 100, w = 20, h = 20, fixed_rotation = true }), true)
    for _ = 1, 240 do physics:step(1 / 60) end
    local x, y = physics:position(7)
    t.near(x, 200, 0.5); t.near(y, 280, 1.5, "resting on top of the floor")
    t.eq(#contacts, 1)
    t.eq(physics:touching(7, "floor"), true); t.eq(physics:touching("floor", 7), true)
    local vx, vy = physics:velocity(7)
    t.near(vy, 0, 1)
    t.ok(vx)
    physics:destroy()
  end)

  t.test("ids, not objects: bad specs are refused, and removal forgets the body", function()
    local physics = Physics.new({})
    local ok, why = physics:add("a", { shape = "box", x = 0, y = 0 })
    t.eq(ok, false); t.contains(why, "w and h")
    ok, why = physics:add("a", { shape = "blob" })
    t.contains(why, "unknown shape")
    physics:add("a", { shape = "circle", radius = 5, x = 0, y = 0 })
    ok, why = physics:add("a", { shape = "circle", radius = 5 })
    t.contains(why, "already exists")
    t.eq(physics:count(), 1)
    t.eq(physics:remove("a"), true); t.eq(physics:remove("a"), false)
    t.eq(physics:position("a"), nil); t.eq(physics:impulse("a", 1, 1), false)
    physics:destroy()
  end)

  t.test("impulses move a body; sync, snapshot and restore carry positions as data", function()
    local physics = Physics.new({})
    physics:add("ball", { shape = "circle", radius = 5, x = 0, y = 0 })
    physics:add("wall", { type = "static", shape = "box", x = 500, y = 0, w = 10, h = 100 })
    physics:impulse("ball", 1, 0)                                   -- a light ball: about 50 units a second
    for _ = 1, 30 do physics:step(1 / 60) end
    local seen = {}
    physics:sync(function(id, x) seen[#seen + 1] = id; t.ok(x > 0) end)
    t.eq(table.concat(seen, ","), "ball", "static bodies are not synced")
    local saved = physics:snapshot()
    local x_then = physics:position("ball")
    for _ = 1, 30 do physics:step(1 / 60) end
    t.ok(physics:position("ball") > x_then)
    physics:restore(saved)
    t.near(physics:position("ball"), x_then, 1e-6)
    physics:teleport("ball", -100, 0, true)
    t.near(physics:position("ball"), -100, 1e-6); t.near(physics:velocity("ball"), 0, 1e-6)
    physics:destroy()
  end)

  t.test("a ray finds the nearest body and a box query lists what is inside, by id", function()
    local physics = Physics.new({})
    physics:add("near", { type = "static", shape = "box", x = 100, y = 0, w = 20, h = 20 })
    physics:add("far", { type = "static", shape = "box", x = 200, y = 0, w = 20, h = 20 })
    physics:add(3, { type = "static", shape = "circle", radius = 5, x = 0, y = 300 })
    local id, x, _, nx = physics:raycast(0, 0, 400, 0)
    t.eq(id, "near"); t.near(x, 90, 0.1); t.eq(nx, -1)
    t.eq(physics:raycast(0, 0, 400, 0, function(candidate) return candidate ~= "near" end), "far")
    t.eq(physics:raycast(0, 100, 400, 100), nil)
    t.eq(table.concat(physics:query(50, -50, 200, 100), ","), "far,near")
    t.eq(#physics:query(-10, 290, 20, 20), 1)
    physics:destroy()
  end)

  t.test("a sensor reports a contact without blocking", function()
    local physics = Physics.new({})
    physics:add("zone", { type = "static", shape = "box", x = 100, y = 0, w = 40, h = 40, sensor = true })
    physics:add("runner", { shape = "circle", radius = 5, x = 0, y = 0, vx = 300, vy = 0 })
    local began, ended, sensor = 0, 0, false
    for _ = 1, 60 do
      for _, contact in ipairs(physics:step(1 / 60)) do
        if contact.kind == "contact_began" then began = began + 1; sensor = contact.sensor else ended = ended + 1 end
      end
    end
    t.eq(began, 1); t.eq(ended, 1); t.eq(sensor, true)
    t.ok(physics:position("runner") > 150, "it passed straight through")
    physics:destroy()
  end)
end
