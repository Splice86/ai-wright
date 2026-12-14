-- The pipes screensaver: pipes growing through a cube, in time to the kick (visuals/rules/pipes, rules/growth).
-- Pipes fade out with age by real transparency; they swell with the kick history and the waveform; the joints are
-- balls or cubes (and pop up on the beat); the colours come from the chosen palette or the classic set.
local Camera3D = require("modules.3d.camera3d")
local Scene3D = require("modules.3d.scene3d")
local Render3D = require("modules.3d.render3d")
local Pipes = require("modules.visuals.rules.pipes")
local Growth = require("modules.visuals.rules.growth")
local Jitter = require("modules.fx.jitter")
local PipesView = require("modules.visuals.pipes_view")
local colors = require("modules.visuals.pipe_colors")

local Visual = {}
Visual.__index = Visual

local function number(id, label, min, max, step, default)
  return { id = id, label = label, type = "number", min = min, max = max, step = step, default = default }
end

local SETTINGS = {
  number("pipes.speed", "Growth speed", 0.25, 3, 0.05, 1),
  number("pipes.count", "Pipes at once", 1, 8, 1, 3),
  { id = "pipes.bend", label = "Bend angle", type = "choice", default = 4, options = {
    { value = 3, label = "120 deg  (360/3)" }, { value = 4, label = "90 deg  (360/4)" }, { value = 5, label = "72 deg  (360/5)" },
    { value = 6, label = "60 deg  (360/6)" }, { value = 8, label = "45 deg  (360/8)" }, { value = 10, label = "36 deg  (360/10)" },
    { value = 12, label = "30 deg  (360/12)" }, { value = 16, label = "22.5 deg  (360/16)" } } },
  number("pipes.fade", "Fade out after (s, 0 = never)", 0, 60, 1, 20),
  number("pipes.zoom", "Camera dive in/out", 0, 1, 0.05, 0.5),
  number("pipes.move", "Camera wander", 0, 1, 0.05, 0.5),
  number("pipes.reset", "Clear after segments", 300, 3000, 100, 1500),
  { id = "pipes.color", label = "Pipe colours", type = "choice", default = "palette", options = {
    { value = "classic", label = "Classic (one colour each)" }, { value = "palette", label = "Palette, one per pipe" },
    { value = "flow", label = "Palette, flowing with age" } } },
  number("pipes.thickness", "Pipe thickness", 0.4, 2.5, 0.05, 1),
  { id = "pipes.joint", label = "Joints", type = "choice", default = "sphere", options = {
    { value = "sphere", label = "Spheres" }, { value = "cube", label = "Cubes" }, { value = "none", label = "None" } } },
  { id = "pipes.beat_balls", label = "Ball joints on the beat", type = "boolean", default = true },
  number("pipes.pulse", "Pipes swell with the music", 0, 1, 0.05, 0.5),
  number("pipes.roll", "Camera roll", 0, 1, 0.05, 0.25),
}

function Visual:update(dt, heard)
  local settings, sim = self.settings, self.sim
  sim:set_pipes(settings:get("pipes.count"))
  sim:set_max_segments(settings:get("pipes.reset"))
  sim:set_bend(settings:get("pipes.bend"))
  sim:tick(dt)
  sim:expire(settings:get("pipes.fade"))
  sim:grow(Growth.cells(heard.energy, dt, settings:get("pipes.speed"), heard.pace))
  self.seconds = self.seconds + dt
  self.jitter:step(dt, heard.wobble, heard.shake)
  if heard.beat and settings:get("pipes.beat_balls") and (heard.fx or 1) > 0 then
    for _, head in ipairs(sim.heads) do
      local t = head.drawn or head.t
      sim.joints[#sim.joints + 1] = { x = head.x + head.dx * t, y = head.y + head.dy * t, z = head.z + head.dz * t,
        pipe = head.pipe, born = sim.time, pop = true }
    end
  end
  if heard.bg then PipesView.sky(self.scene, heard.bg) end
  local look, fx = self.look, heard.fx or 1
  look.fade, look.glow = settings:get("pipes.fade"), heard.glow or 0.6
  look.zoom, look.move, look.roll = settings:get("pipes.zoom"), settings:get("pipes.move"), settings:get("pipes.roll") * fx
  look.color, look.thickness, look.joint = settings:get("pipes.color"), settings:get("pipes.thickness"), settings:get("pipes.joint")
  look.pulse, look.snap = settings:get("pipes.pulse") * fx, heard.snap or 0
  look.palette, look.hue, look.hist, look.wave = heard.palette or "neon", (heard.hue or 0) + self.seconds * 0.01, heard.hist, heard.wave
  PipesView.frame(self.scene, self.camera, sim, colors, self.seconds, self.jitter, look)
end

function Visual:draw(w, h)
  self.renderer:draw(self.scene, 0, 0, w, h)
end

function Visual:release()
  self.renderer:release()
end

return {
  id = "pipes", label = "Pipes", order = 10,
  traits = { calm = 0.4, groove = 0.6, wobble = 0.4, fast = 0.5, intense = 0.5 },
  settings = SETTINGS,
  new = function(ctx)
    local settings = ctx.settings
    local self = setmetatable({ settings = settings, seconds = 0, look = {} }, Visual)
    self.sim = Pipes.new({ rng = ctx.rng, size = 11, bend = settings:get("pipes.bend") })
    self.jitter = Jitter.new(ctx.rng)
    self.renderer = Render3D.new({ msaa = 4 })
    PipesView.install(self.renderer)
    self.scene = Scene3D.new()
    PipesView.environment(self.scene)
    self.camera = Camera3D.new({ fov = math.rad(60), far = 200 })
    -- start with some pipe already grown, so the cube is not empty when this visual is chosen
    self.sim:set_pipes(settings:get("pipes.count"))
    for _ = 1, 12 do self.sim:grow(6) end
    self.look.color, self.look.palette = settings:get("pipes.color"), "neon"
    PipesView.frame(self.scene, self.camera, self.sim, colors, 0, nil, self.look)
    return self
  end,
}
