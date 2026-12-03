-- platforms3d: doors that slide open, lifts that rise, platforms that go back and forth.
--
-- A platform is a solid of a `modules.3d.collide3d` world that moves between where it
-- was put and an offset from there. This moves the solid, carries whatever is standing on
-- it, and refuses to move into a body that is in the way (a door does not close on anyone).
--
--   local Platforms3D = require("modules.3d.platforms3d")
--   local platforms = Platforms3D.new({ world = world })
--   platforms:add("door", door_id, { to = { 0, 3, 0 }, speed = 3 })               -- slides up 3 m when opened
--   platforms:add("lift", lift_id, { to = { 0, 6, 0 }, speed = 2, mode = "loop", wait = 1.5 })
--
--   platforms:open("door"); platforms:close("door"); platforms:toggle("door")
--   platforms:update(dt, bodies)          -- every tick; bodies: the mover bodies that can ride or block
--
--   platforms:state("door")               -- "closed" | "opening" | "open" | "closing" | "blocked"
--   platforms:at("lift")                  -- 0 at its start .. 1 at its offset
--
-- Modes: "door" (the default) stays where it is until told; "loop" travels end to end for
-- ever, pausing `wait` seconds at each. What opens a door is the game's business: a
-- `modules.3d.zones3d` zone, a key, a switch.
--
-- Passengers are the bodies whose `ground_id` is the platform's solid, which
-- `modules.3d.mover3d` sets each tick. In a world combined from several kinds of ground,
-- pass `which` (the collide3d world's place in the list) so that an id from another member
-- is not mistaken for it.
--
-- Boundaries: pure Lua, no LÖVE, deterministic (platforms move in the order they were
-- added). `snapshot`/`restore` carry where each one is and which way it is going.
local Platforms3D = {}
Platforms3D.__index = Platforms3D

--- opts.world (a collide3d world), opts.which (its place in a combined world, if any).
function Platforms3D.new(opts)
  assert(type(opts) == "table" and opts.world and opts.world.move, "Platforms3D.new needs a collide3d world")
  return setmetatable({ world = opts.world, which = opts.which, items = {}, order = {} }, Platforms3D)
end

--- Make a solid of the world a platform. opts.to ({ dx, dy, dz }: how far it travels),
--- opts.speed (m/s, default 2), opts.mode ("door" | "loop"), opts.wait (seconds at each
--- end of a loop, default 1).
function Platforms3D:add(name, solid, opts)
  local to = opts.to
  local length = math.sqrt(to[1] ^ 2 + to[2] ^ 2 + to[3] ^ 2)
  assert(length > 0, "a platform needs somewhere to go: opts.to")
  self.items[name] = { name = name, solid = solid, dx = to[1], dy = to[2], dz = to[3], length = length,
    speed = opts.speed or 2, mode = opts.mode or "door", wait = opts.wait or 1, t = 0, goal = opts.mode == "loop" and 1 or 0,
    pause = 0, blocked = false }
  self.order[#self.order + 1] = name
  return self
end

function Platforms3D:open(name) self.items[name].goal = 1; return self end
function Platforms3D:close(name) self.items[name].goal = 0; return self end
function Platforms3D:toggle(name)
  local item = self.items[name]
  item.goal = item.goal == 1 and 0 or 1
  return self
end

--- How far along its travel a platform is: 0 at its start, 1 at its offset.
function Platforms3D:at(name) return self.items[name].t end

function Platforms3D:state(name)
  local item = self.items[name]
  if item.blocked then return "blocked" end
  if item.t == item.goal then return item.t == 0 and "closed" or "open" end
  return item.goal == 1 and "opening" or "closing"
end

--- Move every platform by dt seconds. `bodies` is a list of `modules.3d.mover3d` bodies:
--- those standing on a platform go with it, and one in its way stops it.
function Platforms3D:update(dt, bodies)
  local world = self.world
  bodies = bodies or {}
  for _, name in ipairs(self.order) do
    local item = self.items[name]
    item.blocked = false
    if item.mode == "loop" and item.t == item.goal then
      item.pause = item.pause + dt
      if item.pause >= item.wait then item.pause, item.goal = 0, item.goal == 1 and 0 or 1 end
    end
    if item.t ~= item.goal then
      local step = item.speed * dt / item.length
      local t = item.t + (item.goal > item.t and step or -step)
      if (item.goal > item.t and t > item.goal) or (item.goal < item.t and t < item.goal) then t = item.goal end
      local mx, my, mz = item.dx * (t - item.t), item.dy * (t - item.t), item.dz * (t - item.t)
      world:move(item.solid, mx, my, mz)
      -- passengers go with it; anyone else it has moved into stops it
      local stopped = false
      for _, body in ipairs(bodies) do
        local riding = body.ground_id == item.solid and (self.which == nil or body.ground_world == self.which)
        if not riding then
          local hy = body.height / 2
          if world:stuck(body.x, body.y + hy, body.z, body.radius, hy, body.radius) == item.solid then stopped = true break end
        end
      end
      if stopped then
        world:move(item.solid, -mx, -my, -mz)
        item.blocked = true
      else
        for _, body in ipairs(bodies) do
          if body.ground_id == item.solid and (self.which == nil or body.ground_world == self.which) then
            body.x, body.y, body.z = body.x + mx, body.y + my, body.z + mz
          end
        end
        item.t = t
      end
    end
  end
  return self
end

--- Plain data: where each platform is and where it is heading.
function Platforms3D:snapshot()
  local out = {}
  for index, name in ipairs(self.order) do
    local item = self.items[name]
    out[index] = { name = name, t = item.t, goal = item.goal, pause = item.pause }
  end
  return { version = 1, platforms = out }
end

--- Put platforms (already added, at their starts) where a snapshot had them.
function Platforms3D:restore(data)
  for _, saved in ipairs(data.platforms) do
    local item = self.items[saved.name]
    if item then
      local move = saved.t - item.t
      self.world:move(item.solid, item.dx * move, item.dy * move, item.dz * move)
      item.t, item.goal, item.pause = saved.t, saved.goal, saved.pause or 0
    end
  end
  return self
end

return Platforms3D
