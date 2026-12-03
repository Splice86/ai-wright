-- particles3d: effects as data, advanced and handed to a scene, with no window.
local Particles3D = require("modules.3d.particles3d")
local Scene3D = require("modules.3d.scene3d")
local Camera3D = require("modules.3d.camera3d")
local RNG = require("modules.core.rng")

return function(t)
  local function system(opts)
    local particles = Particles3D.new(opts or { rng = RNG.new(7) })
    particles:define("dust", { texture = "puff", count = 20, life = { 0.5, 1 }, speed = { 2, 4 }, spread = 0.4,
      gravity = -6, drag = 1, size = { 0.2, 0.8 }, color = { 0.6, 0.5, 0.4, 0.8 }, fade = { 0.3, 0.3, 0.3, 0 } })
    return particles
  end

  t.test("a burst makes the effect's particles, flying within its spread of the direction", function()
    local particles = system()
    t.eq(particles:burst("dust", 1, 2, 3, { direction = { 0, 0, -1 } }), 20)
    for index = 1, 20 do
      local speed = math.sqrt(particles.vx[index] ^ 2 + particles.vy[index] ^ 2 + particles.vz[index] ^ 2)
      t.ok(speed >= 2 and speed <= 4, "speed " .. speed)
      t.ok(-particles.vz[index] / speed >= math.cos(0.4) - 1e-9, "within 0.4 radians of -Z")
      t.eq(particles.x[index], 1); t.eq(particles.y[index], 2); t.eq(particles.z[index], 3)
    end
    particles:burst("dust", 0, 0, 0, { count = 5 })
    t.eq(particles:count(), 25)
  end)

  t.test("particles move, fall, slow down, and die when their life is over", function()
    local particles = system()
    particles:burst("dust", 0, 0, 0, { direction = { 1, 0, 0 } })
    local vx = particles.vx[1]
    particles:update(0.1)
    t.ok(particles.x[1] > 0.15, "it flew"); t.ok(particles.vy[1] < 0.2, "gravity pulled"); t.ok(particles.vx[1] < vx, "drag slowed it")
    for _ = 1, 4 do particles:update(0.1) end
    t.eq(particles:count(), 20, "none has reached half a second")
    for _ = 1, 3 do particles:update(0.1) end
    t.ok(particles:count() < 20 and particles:count() > 0, "the short-lived ones are gone: " .. particles:count())
    for _ = 1, 4 do particles:update(0.1) end
    t.eq(particles:count(), 0, "and after a second, all of them")
  end)

  t.test("they are drawn as sprites that grow and fade over their life", function()
    local particles = system()
    local scene = Scene3D.new()
    scene:set_camera(Camera3D.new())
    particles:burst("dust", 0, 1, -5, { count = 1 })
    particles:draw(scene)
    local list, n = scene:list("billboard")
    t.eq(n, 1)
    local item = list[1]
    t.eq(item.texture, "puff"); t.eq(item.blend, true); t.eq(item.anchor, "center"); t.eq(item.upright, false); t.eq(item.shadow, false)
    t.near(item.w, 0.2, 1e-9); t.near(item.a, 0.8, 1e-9)
    particles:update(particles.life[1] / 2)
    scene:clear(); particles:draw(scene)
    t.near(item.w, 0.5, 1e-9, "half way between its sizes"); t.near(item.a, 0.4, 1e-9); t.near(item.r, 0.45, 1e-9)
    scene:clear()
    t.eq(particles:draw(scene), 1)
  end)

  t.test("an emitter makes a steady stream at its rate, can move, and stops when told", function()
    local particles = system()
    local emitter = particles:emitter("dust", 0, 0, 0, { rate = 30 })
    for _ = 1, 10 do particles:update(1 / 60) end
    t.eq(particles:count(), 5, "30 a second for a sixth of a second")
    emitter.x = 10
    particles:update(1 / 30)
    t.eq(particles.x[particles:count()], 10 + particles.vx[particles:count()] / 30, "new ones start where it is now")
    emitter:stop()
    local before = particles:count()
    particles:update(0.1)
    t.eq(particles:count(), before, "no more are made; the ones out live on")
    t.eq(#particles.emitters, 0)
  end)

  t.test("the limit drops new particles rather than growing without end, and says how many", function()
    local particles = system({ rng = RNG.new(1), max = 30 })
    particles:burst("dust", 0, 0, 0); particles:burst("dust", 0, 0, 0)
    t.eq(particles:count(), 30); t.eq(particles.dropped, 10)
    particles:clear()
    t.eq(particles:count(), 0)
  end)

  t.test("the same random source gives the same effect; mistakes in a definition are caught", function()
    local a, b = system({ rng = RNG.new(42) }), system({ rng = RNG.new(42) })
    a:burst("dust", 0, 0, 0); b:burst("dust", 0, 0, 0)
    for _ = 1, 20 do a:update(1 / 60); b:update(1 / 60) end
    for index = 1, a:count() do t.eq(b.x[index], a.x[index]); t.eq(b.vy[index], a.vy[index]) end
    local ok, err = pcall(a.define, a, "typo", { texture = "puff", lifetime = 2 })
    t.eq(ok, false); t.contains(err, "unknown field 'lifetime'")
    ok, err = pcall(a.burst, a, "sparks", 0, 0, 0)
    t.eq(ok, false); t.contains(err, "no effect named 'sparks'")
  end)
end
