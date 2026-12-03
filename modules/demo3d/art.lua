-- The demo's placeholder media, made in code: a few small textures, the weapon's shape and
-- four sounds.
--
-- There are no media files. A real game puts them under assets/ and `assets:scan("assets")`
-- finds them; this declares the same ids with `make` functions instead, so the demo needs
-- nothing but the toolkit. Everything else (the renderer, the audio) asks the assets for
-- an id and cannot tell the difference.
--
-- An adapter: the `make` functions need LÖVE. With no window they are never called.
local MeshGen = require("modules.3d.meshgen")
local mat4 = require("modules.3d.math3d").mat4

local Art = {}

local floor, abs = math.floor, math.abs

local function noise(x, y)
  return (love.math.noise(x * 0.9 + 3.1, y * 0.9 + 7.7) - 0.5) * 0.14
end

local PAINTERS = {
  brick = function(x, y)
    local row = floor(y / 8)
    local mortar = (y % 8 == 0) or ((x + row * 8) % 16 == 0)
    local v = (mortar and 0.52 or 0.78) + noise(x, y)
    return v * 0.95, v * 0.55, v * 0.45, 1
  end,
  stone = function(x, y)
    local edge = (x % 16 == 0) or (y % 16 == 0)
    local v = (edge and 0.42 or 0.62) + noise(x, y)
    return v, v, v * 1.05, 1
  end,
  plaster = function(x, y)
    local v = 0.8 + noise(x, y)
    return v, v * 0.97, v * 0.9, 1
  end,
  wood = function(x, y)
    local plank = (x % 8 == 0) and -0.18 or 0
    local v = 0.62 + plank + noise(x * 0.25, y * 2.2) * 1.4
    return v, v * 0.7, v * 0.45, 1
  end,
  -- a soft round blob, for particles: white, fading out to its edge
  puff = function(x, y)
    local dx, dy = (x - 15.5) / 15.5, (y - 15.5) / 15.5
    local d = math.sqrt(dx * dx + dy * dy)
    local alpha = d >= 1 and 0 or (1 - d) ^ 1.5
    return 1, 1, 1, alpha
  end,
  -- soil: pale, so the terrain's own colours (earth, rock) show through it
  earth = function(x, y)
    local v = 0.86 + noise(x * 1.7, y * 1.7) * 1.3 - ((x * 7 + y * 13) % 11 == 0 and 0.18 or 0)
    return v, v, v, 1
  end,
  -- a monster, in white and grey so a definition's colour can tint it. Two frames side by
  -- side (a sprite sheet): the second leans, so it sways as it walks.
  grunt = function(px, y)
    local frame = px >= 32 and 1 or 0
    local x = px - frame * 32
    local cx, cy = x - 15.5 - frame * (y - 17) * 0.12, y - 17
    local body = cx * cx / 105 + cy * cy / 200 <= 1
    local horn = y < 8 and (abs(abs(cx) - 7) < 1.6 + (8 - y) * 0.05) and y > 1
    if not body and not horn then return 0, 0, 0, 0 end
    if y >= 9 and y <= 13 and abs(abs(cx) - 4.5) < 2 then return 1.0, 0.95, 0.35, 1 end       -- eyes
    if y >= 20 and y <= 22 and abs(cx) < 5 and (x % 2 == 0) then return 0.95, 0.95, 0.9, 1 end -- teeth
    local shade = 0.72 + noise(x, y) - abs(cx) * 0.012
    return shade, shade, shade, 1
  end,
}

--- The colour of each terrain material (`modules.3d.voxelmesh`): 1 earth, 2 rock.
Art.TERRAIN_PALETTE = { [1] = { 0.50, 0.36, 0.22 }, [2] = { 0.46, 0.46, 0.50 } }

--- The same for a cave in open land: turf on top, rock beneath. The turf is exactly the
--- colour `modules.3d.terrain3d` gives level grass, so the join with the land does not show.
Art.CAVE_PALETTE = { [1] = { 0.30, 0.50, 0.22 }, [2] = { 0.42, 0.40, 0.38 } }

--- The sprite sheets: which images are grids of frames.
Art.SHEETS = { grunt = { frame_w = 32, frame_h = 32 } }
Art.SIZES = { grunt = { 64, 32 } }

--- The names of the textures this makes.
function Art.textures()
  local names = {}
  for name in pairs(PAINTERS) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- The weapon held in view, as geometry (pure: no LÖVE needed for this part).
function Art.weapon()
  local g = MeshGen.new()
  g:color(0.42, 0.45, 0.50):box(-0.035, -0.045, -0.46, 0.035, 0.045, 0.02)         -- barrel
  g:color(0.30, 0.32, 0.36):box(-0.05, -0.06, -0.20, 0.05, 0.06, 0.06)             -- body
  g:color(0.55, 0.38, 0.22):box(-0.032, -0.19, -0.06, 0.032, -0.05, 0.03)          -- grip
  g:color(1.0, 0.75, 0.25):box(-0.015, 0.045, -0.44, 0.015, 0.06, -0.40)           -- sight
  return g
end

--- A flag on a pole, as a skinned model: the cloth is one mesh and five bones along it
--- bend it (`modules.demo3d.view` poses them; the renderer does the bending on the GPU).
--- The same shape a glTF file with a skin loads as. Pure: no LÖVE needed.
Art.FLAG = { bones = 5, length = 1.8, height = 1.0, pole = 5.2 }
--- The flag's model: `{ rest, skins, parts }`, as `modules.3d.render3d` draws them. `Art.FLAG` is its measurements.
function Art.flag()
  local F = Art.FLAG
  local columns, piece = 12, F.length / (F.bones - 1)
  local cloth = MeshGen.new():color(0.85, 0.2, 0.16)
  local joints, weights = {}, {}
  local top, bottom = F.pole - 0.1, F.pole - 0.1 - F.height
  for side = 1, 2 do                                          -- both faces, so it is seen from either side
    for column = 0, columns - 1 do
      local x0, x1 = column / columns * F.length, (column + 1) / columns * F.length
      local first = cloth.count
      if side == 1 then cloth:quad(x0, bottom, 0, x1, bottom, 0, x1, top, 0, x0, top, 0)
      else cloth:quad(x1, bottom, 0, x0, bottom, 0, x0, top, 0, x1, top, 0) end
      -- each corner follows the bones where it is along the cloth
      for index = first + 1, cloth.count do
        local x = cloth:position(index)
        local bone = math.min(F.bones - 2, math.floor(x / piece - 1e-9))
        if bone < 0 then bone = 0 end
        local t = x / piece - bone
        local n = (index - 1) * 4
        joints[n + 1], joints[n + 2], joints[n + 3], joints[n + 4] = bone, bone + 1, 0, 0
        weights[n + 1], weights[n + 2], weights[n + 3], weights[n + 4] = 1 - t, t, 0, 0
      end
    end
  end
  local pole = MeshGen.new():color(0.55, 0.5, 0.45):cylinder(0, 0, 0, 0.05, F.pole, { sides = 8 })
  -- node 1 is the model itself (the pole hangs on it); nodes 2.. are the bones, each a piece further along the cloth
  local rest, skin = { mat4.new() }, { joints = {}, inverse = {} }
  for bone = 1, F.bones do
    rest[bone + 1] = mat4.translation(mat4.new(), (bone - 1) * piece, 0, 0)
    skin.joints[bone], skin.inverse[bone] = bone + 1, mat4.translation(mat4.new(), -(bone - 1) * piece, 0, 0)
  end
  return { rest = rest, skins = { skin }, skinned = true,
    parts = { { node = 1, material = "plaster", geometry = pole }, { node = 1, skin = 1, material = "plaster", geometry = cloth, joints = joints, weights = weights } } }
end

-- A short sound from arithmetic: `wave(t, progress)` gives a sample in -1..1.
local function synth(seconds, wave)
  local rate = 22050
  local count = floor(seconds * rate)
  local data = love.sound.newSoundData(count, rate, 16, 1)             -- mono, so it can be placed in space
  for index = 0, count - 1 do
    local t = index / rate
    data:setSample(index, math.max(-1, math.min(1, wave(t, index / count))))
  end
  return love.audio.newSource(data)
end

local SOUNDS = {
  shot = function() return synth(0.16, function(t, p) return ((love.math.noise(t * 9000) - 0.5) * 1.6 + math.sin(t * 700 * (1 - p))) * (1 - p) ^ 2 * 0.7 end) end,
  hit = function() return synth(0.10, function(t, p) return math.sin(t * 2 * math.pi * (520 - 300 * p)) * (1 - p) * 0.6 end) end,
  death = function() return synth(0.45, function(t, p) return math.sin(t * 2 * math.pi * (240 - 170 * p)) * (1 - p) * 0.7 end) end,
  ouch = function() return synth(0.22, function(t, p) return (love.math.noise(t * 1500) - 0.5) * (1 - p) * 1.2 end) end,
}

--- How each sound is played: `modules.core.audio` definitions. Positions are in metres.
Art.SOUND_SPECS = {
  shot = { volume = 0.5, voices = 4, near = 2, far = 60 },
  hit = { volume = 0.6, voices = 4, near = 2, far = 40 },
  death = { volume = 0.8, voices = 3, near = 3, far = 50 },
  ouch = { volume = 0.7, voices = 2 },
}

--- Declare everything the demo shows and plays in an assets instance.
function Art.declare(assets)
  local images, sounds = {}, {}
  for _, name in ipairs(Art.textures()) do
    local size = Art.SIZES[name] or { 32, 32 }
    images[name] = { make = function()
      local data = love.image.newImageData(size[1], size[2])
      data:mapPixel(function(x, y) return PAINTERS[name](x, y) end)
      return love.graphics.newImage(data)
    end }
  end
  for name, make in pairs(SOUNDS) do sounds[name] = { make = make } end
  assets:declare({ image = images, sound = sounds, model = { weapon = { make = Art.weapon }, flag = { make = Art.flag } } })
  return assets
end

--- Hand a renderer the level's geometry, one mesh per material, each wearing the image
--- named like the material.
function Art.install_level(renderer, level)
  for _, material in ipairs(level.materials) do
    renderer:set_mesh("level:" .. material, level.geometry[material], { texture = material })
  end
  return renderer
end

return Art
