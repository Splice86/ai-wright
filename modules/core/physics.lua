-- Physics: LÖVE's Box2D behind ids, so the simulation never holds a physics object.
--
-- Use this when a program needs what `modules.core.collide` does not do: bodies that rotate,
-- stack, bounce and slide with friction. Box2D is compiled, tested and already in LÖVE; do
-- not write a solver. Bodies here are boxes and circles; joints, polygons and chains are
-- not wrapped yet (add them to this adapter when a program needs one, rather than reaching
-- past it for `love.physics`).
--
--   local Physics = require("modules.core.physics")
--   local physics = Physics.new({ gravity_y = 900, events = bus })
--
--   physics:add(id, { type = "dynamic", shape = "box", x = 100, y = 50, w = 24, h = 32,
--                     friction = 0.4, restitution = 0.1, fixed_rotation = true })
--   physics:add("floor", { type = "static", shape = "box", x = 400, y = 590, w = 800, h = 20 })
--
--   physics:step(clock.step)                       -- once per fixed simulation step
--   local x, y, angle = physics:position(id)       -- read back into your state
--   physics:impulse(id, 0, -300)                   -- a jump
--   -- after each step the bus hears: contact_began / contact_ended { a = id, b = id, sensor }
--
-- Everything is addressed by the id you gave: an entity id, a string. The Body, Shape and
-- Fixture objects stay inside this module, so the program's state remains plain data that
-- saves, snapshots and crosses to a test.
--
-- **Box2D is not bit-identical across platforms or even runs.** Do not expect a replay to
-- match. Save positions and velocities (`physics:snapshot()`), not the world, and keep
-- anything that must replay exactly (turn order, damage, spawning) in your own rules. If a
-- program must replay exactly, use `collide` and a fixed step instead of this module.
--
-- Positions are the centre of the body, in the same units as the rest of the program;
-- `meter` (default 64) only tells Box2D how big a metre is so its tuning behaves.
--
-- Boundaries: an adapter over `love.physics`. Contacts are collected during the step and
-- reported after it, because Box2D forbids changing the world from inside its callbacks.
local Physics = {}
Physics.__index = Physics

--- opts.gravity_x, opts.gravity_y (default 0, 0), opts.meter (default 64),
--- opts.events (a `modules.core.events` bus for contact facts), opts.sleep (default true),
--- opts.backend (default `love.physics`)
function Physics.new(opts)
  opts = opts or {}
  local backend = opts.backend
  if not backend then
    if not (love and love.physics) then pcall(require, "love.physics") end
    backend = assert(love and love.physics, "Physics.new needs love.physics")
  end
  backend.setMeter(opts.meter or 64)
  local self = setmetatable({
    backend = backend, events = opts.events,
    world = backend.newWorld(opts.gravity_x or 0, opts.gravity_y or 0, opts.sleep ~= false),
    bodies = {}, order = {}, pending = {}, contacts = {},
  }, Physics)
  local function note(kind)
    return function(fixture_a, fixture_b)
      local a, b = fixture_a:getUserData(), fixture_b:getUserData()
      if a ~= nil and b ~= nil then
        self.pending[#self.pending + 1] = { kind = kind, a = a, b = b, sensor = fixture_a:isSensor() or fixture_b:isSensor() }
      end
    end
  end
  self.world:setCallbacks(note("contact_began"), note("contact_ended"))
  return self
end

--- Add a body. spec.type ("dynamic" | "static" | "kinematic"), spec.shape ("box" |
--- "circle"), spec.x, spec.y (centre), spec.w, spec.h or spec.radius, spec.density
--- (default 1), spec.friction, spec.restitution (bounce), spec.sensor (detects, does not
--- block), spec.fixed_rotation, spec.bullet (a fast body that must not tunnel),
--- spec.damping, spec.angle, spec.vx, spec.vy.
--- Returns true, or false and why.
function Physics:add(id, spec)
  if id == nil then return false, "a body needs an id" end
  if self.bodies[id] then return false, "a body with id " .. tostring(id) .. " already exists" end
  local backend = self.backend
  local shape
  if spec.shape == "circle" then
    if not spec.radius then return false, "a circle needs a radius" end
    shape = backend.newCircleShape(spec.radius)
  elseif spec.shape == "box" or spec.shape == nil then
    if not (spec.w and spec.h) then return false, "a box needs w and h" end
    shape = backend.newRectangleShape(spec.w, spec.h)
  else
    return false, "unknown shape: " .. tostring(spec.shape)
  end
  local body = backend.newBody(self.world, spec.x or 0, spec.y or 0, spec.type or "dynamic")
  local fixture = backend.newFixture(body, shape, spec.density or 1)
  fixture:setUserData(id)
  if spec.friction then fixture:setFriction(spec.friction) end
  if spec.restitution then fixture:setRestitution(spec.restitution) end
  if spec.sensor then fixture:setSensor(true) end
  if spec.fixed_rotation then body:setFixedRotation(true) end
  if spec.bullet then body:setBullet(true) end
  if spec.damping then body:setLinearDamping(spec.damping) end
  if spec.angle then body:setAngle(spec.angle) end
  if spec.vx or spec.vy then body:setLinearVelocity(spec.vx or 0, spec.vy or 0) end
  self.bodies[id] = { body = body, fixture = fixture, shape = shape, spec = spec }
  self.order[#self.order + 1] = id
  return true
end

--- Is there a body with this id?
function Physics:has(id) return self.bodies[id] ~= nil end

--- Remove a body. Safe at any time outside `step`.
function Physics:remove(id)
  local entry = self.bodies[id]
  if not entry then return false end
  entry.body:destroy()
  self.bodies[id] = nil
  for index = #self.order, 1, -1 do
    if self.order[index] == id then table.remove(self.order, index) break end
  end
  for key in pairs(self.contacts) do
    if key:find("\0" .. tostring(id) .. "\0", 1, true) then self.contacts[key] = nil end
  end
  return true
end

local function pair_key(a, b)
  local x, y = tostring(a), tostring(b)
  if y < x then x, y = y, x end
  return "\0" .. x .. "\0" .. y .. "\0"
end

--- Advance the world by one fixed step, then report the contacts it produced as facts on
--- the bus. Returns the contacts: { { kind, a, b, sensor } }, in the order they happened.
function Physics:step(dt)
  self.pending = {}
  self.world:update(dt)
  local happened = self.pending
  self.pending = {}
  for _, contact in ipairs(happened) do
    local key = pair_key(contact.a, contact.b)
    self.contacts[key] = contact.kind == "contact_began" or nil
    if self.events then self.events:emit(contact.kind, { a = contact.a, b = contact.b, sensor = contact.sensor }) end
  end
  return happened
end

--- Are these two bodies touching right now?
function Physics:touching(a, b) return self.contacts[pair_key(a, b)] == true end

--- The centre and angle of a body: x, y, angle. nil for an unknown id.
function Physics:position(id)
  local entry = self.bodies[id]
  if not entry then return nil end
  local x, y = entry.body:getPosition()
  return x, y, entry.body:getAngle()
end

--- A body's velocity: vx, vy. nil when there is no such body.
function Physics:velocity(id)
  local entry = self.bodies[id]
  if not entry then return nil end
  return entry.body:getLinearVelocity()
end

--- Set a body's velocity. Returns false when there is no such body.
function Physics:set_velocity(id, vx, vy)
  local entry = self.bodies[id]
  if not entry then return false end
  entry.body:setLinearVelocity(vx, vy)
  entry.body:setAwake(true)
  return true
end

--- A sudden push (a jump, a hit): changes velocity at once, scaled by mass.
function Physics:impulse(id, ix, iy)
  local entry = self.bodies[id]
  if not entry then return false end
  entry.body:applyLinearImpulse(ix, iy)
  return true
end

--- A steady push for this step (wind, thrust): call it every step it applies.
function Physics:force(id, fx, fy)
  local entry = self.bodies[id]
  if not entry then return false end
  entry.body:applyForce(fx, fy)
  return true
end

--- Put a body somewhere else, keeping its velocity unless `stop` is true.
function Physics:teleport(id, x, y, stop)
  local entry = self.bodies[id]
  if not entry then return false end
  entry.body:setPosition(x, y)
  if stop then entry.body:setLinearVelocity(0, 0) end
  entry.body:setAwake(true)
  return true
end

--- Call fn(id, x, y, angle, vx, vy) for every moving body, in the order they were added:
--- how positions get back into the program's own state after a step.
function Physics:sync(fn)
  for _, id in ipairs(self.order) do
    local entry = self.bodies[id]
    if entry.spec.type ~= "static" then
      local x, y = entry.body:getPosition()
      local vx, vy = entry.body:getLinearVelocity()
      fn(id, x, y, entry.body:getAngle(), vx, vy)
    end
  end
  return self
end

--- The first body a segment hits: id, x, y, normal x, normal y, fraction along the segment.
--- nil when it hits nothing. `accept(id)` filters (skip the shooter).
function Physics:raycast(x1, y1, x2, y2, accept)
  local best = nil
  self.world:rayCast(x1, y1, x2, y2, function(fixture, x, y, nx, ny, fraction)
    local id = fixture:getUserData()
    if id == nil or (accept and not accept(id)) then return -1 end      -- ignore this one, keep going
    best = { id, x, y, nx, ny, fraction }
    return fraction                                                      -- clip the ray: look only for nearer hits
  end)
  if not best then return nil end
  return best[1], best[2], best[3], best[4], best[5], best[6]
end

--- The ids of bodies whose bounding boxes touch a rectangle, sorted.
function Physics:query(x, y, w, h)
  local seen, out = {}, {}
  self.world:queryBoundingBox(x, y, x + w, y + h, function(fixture)
    local id = fixture:getUserData()
    if id ~= nil and not seen[id] then seen[id] = true; out[#out + 1] = id end
    return true
  end)
  table.sort(out, function(a, b)
    if type(a) ~= type(b) then return type(a) < type(b) end
    return a < b
  end)
  return out
end

--- Positions and velocities as data: { { id, x, y, angle, vx, vy, spin } }. This, plus the
--- specs the program added the bodies with, is what to save.
function Physics:snapshot()
  local out = {}
  for index, id in ipairs(self.order) do
    local body = self.bodies[id].body
    local x, y = body:getPosition()
    local vx, vy = body:getLinearVelocity()
    out[index] = { id = id, x = x, y = y, angle = body:getAngle(), vx = vx, vy = vy, spin = body:getAngularVelocity() }
  end
  return out
end

--- Put saved positions and velocities back onto bodies that exist. Unknown ids are skipped.
function Physics:restore(snapshot)
  for _, saved in ipairs(snapshot or {}) do
    local entry = self.bodies[saved.id]
    if entry then
      entry.body:setPosition(saved.x, saved.y)
      entry.body:setAngle(saved.angle or 0)
      entry.body:setLinearVelocity(saved.vx or 0, saved.vy or 0)
      entry.body:setAngularVelocity(saved.spin or 0)
      entry.body:setAwake(true)
    end
  end
  return true
end

--- How many bodies there are.
function Physics:count() return #self.order end

--- Destroy the world and every body in it. Call it when the scene ends.
function Physics:destroy()
  self.world:destroy()
  self.bodies, self.order, self.contacts = {}, {}, {}
end

return Physics
