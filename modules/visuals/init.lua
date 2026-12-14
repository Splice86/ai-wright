-- visuals: ten animated, music-reactive effects that draw into any rectangle. Guide: docs/VISUALS.md.
--
--   local Visuals = require("modules.visuals")
--   local fire = Visuals.new("fire", { options = { speed = 1.5 }, palette = "ocean", tempo = 100 })
--   fire:update(dt, heard)          -- heard: a beat.detector result, or nil
--   fire:draw(x, y, w, h, alpha)    -- default: the whole window; a sixth argument "add" overlays its light
--   fire:set("speed", 2)            -- true, or false and why
--   fire:mask(imagedata, { size = 0.6 })   -- stars, matrix, fire, plasma, scope form this shape; fire:mask(nil) to stop
--   fire:release()
--
-- opts for new:
--   options    { name = value }: the effect's own settings, by short name ("speed") or full id ("fire.speed")
--   settings   instead of options: an object with get(id), e.g. show.profiles' reader()
--   seed       random seed (default 1)
--   palette    a fx.palette name (default: the effect's own)
--   bg         { r, g, b } behind the effect
--   hue        0..1 colour offset
--   intensity  0..2, how much of the extra effects (default 1)
--   shake      jitter strength on bass wobble (default 1)
--   glow       bloom strength, for effects that glow by themselves (default 0.6)
--   tempo      bpm of gentle self-made kicks while `update` gets no heard (default none)
--   tightness  0..1, how sharply `snap` dies after a kick (default 0.6)
-- All of these except options, settings and seed are plain fields of the player and may be changed at any time.
--
-- The list: Visuals.ids. Each is also a scene file (modules/visuals/scenes/<id>.lua) in the shape show.registry
-- wants, so `Registry.list(fs, "modules/visuals/scenes")` offers them all to a show.
--
-- Boundaries: adapter (LÖVE canvases). Main thread only. It needs modules/fx; "pipes" also needs modules/3d.
local RNG = require("modules.core.rng")
local Heard = require("modules.visuals.heard")

local Visuals = {}
local Player = {}
Player.__index = Player

local FILES = { pipes = "pipes", stars = "starfield", mystify = "mystify", landscape = "landscape", matrix = "matrix",
  fire = "fire", plasma = "plasma", tunnel = "tunnel", fractal = "fractal", scope = "scope" }

Visuals.ids = { "pipes", "stars", "mystify", "landscape", "matrix", "fire", "plasma", "tunnel", "fractal", "scope" }

--- The scene definition ({ id, label, settings, traits, new }) without making one.
function Visuals.def(id)
  local file = FILES[id]
  if not file then return nil, "no visual called " .. tostring(id) end
  local ok, def = pcall(require, "modules.visuals.scenes." .. file)
  if not ok then return nil, tostring(def) end
  return def
end

local function find(player, name)
  local full = player.id .. "." .. name
  return player.specs[full] or player.specs[name]
end

local function fits(spec, value)
  if spec.type == "number" then
    if type(value) ~= "number" or (spec.min and value < spec.min) or (spec.max and value > spec.max) then
      return false, ("expected a number from %s to %s"):format(tostring(spec.min), tostring(spec.max))
    end
  elseif spec.type == "boolean" then
    if type(value) ~= "boolean" then return false, "expected true or false" end
  elseif spec.type == "choice" then
    for _, option in ipairs(spec.options or {}) do
      if value == (type(option) == "table" and option.value or option) then return true end
    end
    return false, "not one of the options"
  end
  return true
end

--- A player, or nil and why.
function Visuals.new(id, opts)
  opts = opts or {}
  local def, why = Visuals.def(id)
  if not def then return nil, why end
  local self = setmetatable({ id = def.id, label = def.label, forms = def.forms or false, specs = {}, order = def.settings, values = {},
    palette = opts.palette, bg = opts.bg, hue = opts.hue, intensity = opts.intensity, shake = opts.shake,
    glow = opts.glow, tempo = opts.tempo, tightness = opts.tightness, state = Heard.new() }, Player)
  for _, spec in ipairs(def.settings) do
    self.specs[spec.id] = spec
    self.values[spec.id] = spec.default
  end
  for name, value in pairs(opts.options or {}) do
    local ok, problem = self:set(name, value)
    if not ok then return nil, problem end
  end
  local reader = opts.settings or { get = function(_, key) return self.values[key] end }
  self.heard = self.state:update(0, nil, {})
  local made, scene = pcall(def.new, { rng = RNG.new(opts.seed or 1), settings = reader })
  if not made then return nil, tostring(scene) end
  self.scene = scene
  return self
end

--- The effect's settings, as data: { { id, label, type, min, max, step, default, options }, ... }.
function Player:options() return self.order end

function Player:get(name)
  local spec = find(self, name)
  if spec then return self.values[spec.id] end
end

--- Has no effect on a player made with opts.settings: change that object instead.
function Player:set(name, value)
  local spec = find(self, name)
  if not spec then return false, self.id .. " has no setting " .. tostring(name) end
  local ok, why = fits(spec, value)
  if not ok then return false, spec.id .. ": " .. why end
  self.values[spec.id] = value
  return true
end

--- Give the effect a shape to form: an ImageData (or an image path) whose alpha is the shape.
--- place = { cx, cy (0..1 of the rect, default centre), size (height as a fraction, default 0.55), rot (radians),
--- yaw (-1..1), color = {r,g,b}, alpha (0..1, how strongly), pulse (0..1) }. Change them any time via
--- player.shape. nil removes it. Returns true, or false and why.
function Player:mask(source, place)
  if source == nil then self.shape = nil; return true end
  if not self.forms then return false, self.id .. " cannot form a shape; put fx.post's lens over it instead" end
  local ok, data, image = pcall(function()
    local data = type(source) == "string" and love.image.newImageData(source) or source
    local image = love.graphics.newImage(data)
    image:setFilter("linear", "linear")
    return data, image
  end)
  if not ok then return false, tostring(data) end
  local shape = { data = data, image = image, cx = 0.5, cy = 0.5, size = 0.55, rot = 0, yaw = 0,
    color = { 1, 1, 1 }, alpha = 1, pulse = 0 }
  for key, value in pairs(place or {}) do shape[key] = value end
  shape.follow = not (place and place.pulse)      -- pulse with the kicks unless the program sets it
  self.shape = shape
  return true
end

--- Text as a shape, for `mask`: an ImageData with `text` in white on clear, in `font` (default: a big one).
--- Call outside draw, or between frames: it renders to its own canvas.
function Visuals.text_shape(text, font)
  local g = love.graphics
  font = font or g.newFont(160)
  local pad = math.ceil(font:getHeight() * 0.1)
  local canvas = g.newCanvas(font:getWidth(text) + pad * 2, font:getHeight() + pad * 2, { dpiscale = 1 })
  g.push("all")
  g.origin()
  g.setScissor()
  g.setShader()
  g.setCanvas(canvas)
  g.clear(0, 0, 0, 0)
  g.setBlendMode("alpha")
  g.setColor(1, 1, 1, 1)
  g.setFont(font)
  g.print(text, pad, pad)
  g.pop()
  local data = canvas:newImageData()
  canvas:release()
  return data
end

function Player:update(dt, input)
  local heard = self.state:update(dt, input, { tempo = self.tempo, tightness = self.tightness })
  heard.palette = heard.palette or self.palette
  heard.bg = heard.bg or self.bg
  heard.hue = heard.hue or self.hue
  heard.fx = heard.fx or self.intensity or 1
  heard.shake = heard.shake or self.shake or 1
  heard.glow = heard.glow or self.glow
  heard.mask = self.shape
  if self.shape and self.shape.follow then self.shape.pulse = heard.snap or 0 end
  self.heard = heard
  self.scene:update(dt, heard)
end

--- Draw into the rectangle (default: the whole current target). `alpha` fades it. blend "add" lays only its light
--- over what is already there, for sparks, stars or a scope over another picture.
function Player:draw(x, y, w, h, alpha, blend)
  local g = love.graphics
  x, y = x or 0, y or 0
  w, h = math.floor(w or g.getWidth()), math.floor(h or g.getHeight())
  if w < 1 or h < 1 then return end
  if not self.canvas or self.w ~= w or self.h ~= h then
    if self.canvas then self.canvas:release() end
    self.canvas, self.w, self.h = g.newCanvas(w, h), w, h
  end
  g.push("all")
  g.origin()
  g.setScissor()
  g.setShader()
  g.setBlendMode("alpha")
  g.setColor(1, 1, 1, 1)
  g.setCanvas(self.canvas)
  g.clear(0, 0, 0, 1)
  self.scene:draw(w, h)
  g.pop()
  g.push("all")
  g.setBlendMode(blend == "add" and "add" or "alpha", "premultiplied")
  local a = alpha or 1
  g.setColor(a, a, a, a)
  g.draw(self.canvas, x, y)
  g.pop()
end

function Player:release()
  if self.scene and self.scene.release then self.scene:release() end
  if self.canvas then self.canvas:release(); self.canvas = nil end
  self.scene = nil
end

return Visuals
