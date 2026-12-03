-- render3d: draw a `modules.3d.scene3d` with LÖVE.
--
-- The one place the 3D world meets the GPU. It owns the meshes, the shaders and the
-- render targets; the game hands it a scene each frame and gets a picture in a rectangle.
--
--   local Render3D = require("modules.3d.render3d")
--   local renderer = Render3D.new({ assets = assets, sheets = sheets,
--     shadows = { size = 2048, distance = 40 }, msaa = 4 })
--
--   -- every frame
--   renderer:draw(scene, x, y, width, height)       -- anywhere: full window, or a panel of the UI
--
-- Textures and models are not the renderer's: they come from `modules.core.assets`, by the
-- id the scene uses. `scene:billboard("grunt", ...)` draws the image "grunt";
-- `scene:mesh("crate", ...)` draws the model "crate" (assets/models/crate.obj, or one made
-- in code), each of its parts with the image named like the part's material. `sheets` is
-- the same table `modules.core.render` takes ({ grunt = { frame_w = 32, frame_h = 32 } }),
-- so a billboard's `frame` means what it means in 2D.
--
-- Geometry the game builds itself (a level, terrain) is handed over directly:
--
--   renderer:set_mesh("level:brick", geometry, { texture = "brick" })      -- geometry: a meshgen builder
--   renderer:set_mesh("level:brick", new_geometry, { texture = "brick" })  -- again, to replace it
--
-- What it draws, in order: the shadow map (when the scene's sun has `shadows` and the GPU
-- can), the sky, the meshes, the billboards, anything see-through from far to near, the
-- viewmodel, debug lines. `renderer.stats` says what the last frame cost: draws,
-- triangles, meshes, billboards, lights, culled, missing, shadow_draws.
--
-- Options (all optional):
--   shadows      { size = 2048, distance = 40 } or false. `distance` is how far from the
--                camera things still cast and receive the sun's shadow, in metres.
--   msaa         samples for smooth edges (0, 2, 4, 8).
--   pixel_scale  draw at 1/n resolution and scale up with hard pixels: 2 or 3 for a retro look.
--   filter       "nearest" (hard texels, the default) or "linear": applied to each image it draws.
--   assets       a modules.core.assets (default: a new one of its own, at `renderer.assets`).
--   sheets       { [image id] = { frame_w, frame_h, margin, spacing } } for billboards with a `frame`.
--   max_lights   point lights per frame (default 8, the nearest ones win).
--   ao           true or { strength = 0.7, radius = 0.6 }: ambient occlusion from the depth
--                buffer, so corners and the feet of walls darken. Off by default; it turns
--                MSAA off (LÖVE cannot read a multisampled depth buffer) and is applied by
--                `draw`, not `render`.
--   torch        { size = 512 } or false: the cube maps for the two point lights a frame that
--                may cast shadows (`scene:light(..., { shadow = true })`, the nearest two).
--
-- What is out of sight is not drawn. A mesh handed over with `set_mesh` knows the size of
-- its geometry, so an item drawn with it is left out when it is outside the view or beyond
-- a light's reach without the game saying how big it is (`radius` and `center` on the item
-- still win: land tiles and posed models give them). A shadow-casting point light draws
-- each mesh only into the faces of its cube the mesh can be seen through, and a light more
-- than four times its reach from the eye casts no shadows that frame.
--
-- Skinned models (`modules.3d.gltf`, or a table of the same shape) are bent on the GPU:
-- `scene:mesh(id, x, y, z, { pose = pose })`.
--
-- Things that are missing stay visible instead of crashing or vanishing: a mesh id that is
-- neither handed over nor a model in the assets is drawn as a magenta box, a billboard with no texture as a plain rectangle
-- in its tint (so a game can be played with no art at all), and both are counted in
-- `stats.missing`.
--
-- It draws into its own canvas and then into the rectangle, so it needs no depth buffer on
-- the window and it leaves every LÖVE setting as it found it. `draw` also sets the scene's
-- camera viewport to the rectangle, so `camera:to_screen` and `camera:ray` agree with what
-- is on screen.
--
-- After a reload, or when the GPU objects must go: `renderer:release()` (and
-- `assets:release()`), then make a new one and hand over the built geometry again. The
-- renderer holds no game state, so nothing is lost.
--
-- Boundaries: an adapter. Main thread only. It reads the scene and never changes what the
-- items mean. `opts.graphics` replaces `love.graphics` (a test passes a recorder).
local math3d = require("modules.3d.math3d")
local MeshGen = require("modules.3d.meshgen")
local Mesh3D = require("modules.3d.mesh3d")
local Shaders3D = require("modules.3d.shaders3d")
local Assets = require("modules.core.assets")
local Models = require("modules.3d.models")
local Sheet = require("modules.core.sheet")
local Gltf = require("modules.3d.gltf")
local mat4, vec3 = math3d.mat4, math3d.vec3

local Render3D = {}
Render3D.__index = Render3D

local floor, ceil, tan, sqrt, max, abs = math.floor, math.ceil, math.tan, math.sqrt, math.max, math.abs

-- A batching UI backend holds the frame's widget draws until a flush; the 3D picture drawn
-- here must not slide under widgets drawn before it. Only a loaded LÖVE backend can hold any.
local function flush_ui()
  local host = package.loaded["modules.core.backend.love"]
  if host and host.flush then host.flush() end
end

--- What this GPU can do for 3D: { glsl3, shadows, msaa (max samples), reason }.
function Render3D.capabilities(graphics)
  graphics = graphics or love.graphics
  local supported = graphics.getSupported and graphics.getSupported() or {}
  local formats = graphics.getCanvasFormats and graphics.getCanvasFormats() or {}
  local limits = graphics.getSystemLimits and graphics.getSystemLimits() or {}
  local caps = { glsl3 = supported.glsl3 == true, msaa = limits.canvasmsaa or 0 }
  caps.shadows = caps.glsl3 and formats.depth24 == true
  local types = graphics.getTextureTypes and graphics.getTextureTypes() or {}
  caps.torch = types.cube == true and (formats.r16f == true or formats.rgba16f == true)
  caps.torch_format = formats.r16f and "r16f" or "rgba16f"
  if not caps.shadows then
    caps.reason = not caps.glsl3 and "no GLSL 3: shadows are off" or "no readable depth canvas: shadows are off"
  end
  return caps
end

function Render3D.new(opts)
  opts = opts or {}
  local graphics = opts.graphics or love.graphics
  local self = setmetatable({
    graphics = graphics,
    caps = Render3D.capabilities(graphics),
    msaa = opts.msaa or 0, pixel_scale = max(1, floor(opts.pixel_scale or 1)),
    filter = opts.filter or "nearest", max_lights = math.min(opts.max_lights or 8, Shaders3D.MAX_LIGHTS),
    shadow_size = 0, shadow_distance = 40,
    assets = opts.assets or Assets.new({ loaders = Models.loaders() }), sheets = opts.sheets or {},
    meshes = {}, prepared = setmetatable({}, { __mode = "k" }), shaders = nil,
    stats = { draws = 0, triangles = 0, meshes = 0, billboards = 0, lights = 0, culled = 0, missing = 0, shadow_draws = 0, width = 0, height = 0 },
    -- scratch, reused every frame
    m_model = mat4.new(), m_light_view = mat4.new(), m_light_proj = mat4.new(), m_light_vp = mat4.new(),
    m_inverse_view = mat4.new(), m_vm_proj = mat4.new(), m_vm_vp = mat4.new(), m_part = mat4.new(),
    lights = {}, blended = {}, light_pos = {}, light_color = {}, vec = { 0, 0, 0 }, vec4 = { 0, 0, 0, 0 },
    vec2 = { 0, 0 }, vec4_identity = { 0, 0, 1, 1 }, joints = {},
  }, Render3D)
  local shadows = opts.shadows
  if shadows == nil then shadows = {} end
  if shadows and self.caps.shadows and not opts.basic then
    self.shadow_size = shadows.size or 2048
    self.shadow_distance = shadows.distance or 40
  end
  if opts.basic then self.caps = { glsl3 = false, shadows = false, torch = false, msaa = self.caps.msaa, reason = "basic mode was asked for" } end
  -- ambient occlusion from the depth buffer: off unless asked for. It needs a depth buffer
  -- that can be read, which LÖVE cannot give together with multisampling, so it turns MSAA off.
  if opts.ao and self.caps.glsl3 and not opts.basic then
    self.ao = { strength = type(opts.ao) == "table" and opts.ao.strength or 0.7, radius = type(opts.ao) == "table" and opts.ao.radius or 0.6 }
    self.msaa = 0
  end
  -- a shadow-casting point light: a cube of this size (0: off)
  self.torch_size = 0
  if opts.torch ~= false and self.caps.torch then self.torch_size = type(opts.torch) == "table" and opts.torch.size or 512 end
  for index = 1, Shaders3D.MAX_LIGHTS do
    self.light_pos[index], self.light_color[index] = { 0, 0, 0, 1 }, { 0, 0, 0 }
  end
  return self
end

-- -- resources -----------------------------------------------------------------------------

local function build_shaders(self)
  if self.shaders then return end
  local g = self.graphics
  local opts = { glsl3 = self.caps.glsl3, shadows = self.shadow_size > 0, max_lights = Shaders3D.MAX_LIGHTS, torch = self.torch_size > 0 }
  self.shaders = {}
  for _, name in ipairs(Shaders3D.names()) do
    local ok, shader = pcall(g.newShader, Shaders3D.build(name, opts))
    if not ok then error("render3d: the '" .. name .. "' shader did not compile on this GPU:\n" .. tostring(shader), 0) end
    self.shaders[name] = shader
  end
  -- a white pixel, for anything drawn without a texture
  self.white = g.newCanvas(1, 1)
  g.push("all")
  g.setCanvas(self.white); g.clear(1, 1, 1, 1)
  g.pop()
  -- the quad every billboard is drawn with: x -0.5..0.5, y 0..1, facing +Z
  local quad = MeshGen.new():quad(-0.5, 0, 0, 0.5, 0, 0, 0.5, 1, 0, -0.5, 1, 0)
  self.quad = Mesh3D.new(quad, { graphics = g })
  local box = MeshGen.new():box(-0.5, 0, -0.5, 0.5, 1, 0.5, { uv = "face" })
  self.placeholder = Mesh3D.new(box, { graphics = g })
  self.placeholder:setTexture(self.white)
  if self.torch_size > 0 then
    self.torch_maps = {}
    for index = 1, 2 do                                           -- two lights a frame may cast shadows
      self.torch_maps[index] = g.newCanvas(self.torch_size, self.torch_size, { type = "cube", format = self.caps.torch_format })
      self.torch_maps[index]:setFilter("linear", "linear")
    end
  end
  if self.shadow_size > 0 then
    self.shadow_map = g.newCanvas(self.shadow_size, self.shadow_size, { format = "depth24", readable = true })
    self.shadow_map:setDepthSampleMode("gequal")          -- LÖVE 11's sense is the reverse of GL's "lequal"
    self.shadow_map:setFilter("linear", "linear")
  end
end

local function send(shader, name, ...)
  if shader:hasUniform(name) then shader:send(name, ...) end
end

-- The image for an id, from the assets, with the renderer's filter applied the first
-- time it is seen. nil when there is none (or no GPU to hold one).
local function image_for(self, id, tiled)
  if not id then return nil end
  local image = self.assets:get("image", id)
  if type(image) ~= "userdata" and not (type(image) == "table" and image.setFilter) then return nil end
  if not self.prepared[image] then
    self.prepared[image] = true
    image:setFilter(self.filter, self.filter)
    if tiled and image.setWrap then image:setWrap("repeat", "repeat") end
  end
  return image
end

local function make_part(self, geometry, texture, opts)
  local mesh = Mesh3D.new(geometry, { graphics = self.graphics, usage = opts and opts.usage, joints = opts and opts.joints, weights = opts and opts.weights })
  local part = { mesh = mesh, texture = texture, owned = true, triangles = #geometry.indices / 3 }
  if mesh then mesh:setTexture(image_for(self, texture, true) or self.white) end
  return part
end

local function free_entry(entry)
  for _, part in ipairs(entry.parts) do
    if part.owned and part.mesh then part.mesh:release() end
  end
  for _, level in ipairs(entry.levels or {}) do
    for _, part in ipairs(level.parts) do
      if part.owned and part.mesh then part.mesh:release() end
    end
  end
end

-- The parts to draw for an entry seen from the eye: its own, or a coarser set when it has
-- them and is far enough away.
local function parts_for(self, entry, item)
  local levels = entry.levels
  if not levels then return entry.parts end
  local dx, dy, dz = item.cx - self.eye_x, item.cy - self.eye_y, item.cz - self.eye_z
  local distance = sqrt(dx * dx + dy * dy + dz * dz)
  local parts = entry.parts
  for index = 1, #levels do
    if distance >= levels[index].distance then parts = levels[index].parts else break end
  end
  return parts
end

--- Hand over (or replace) geometry the game built, under an id. `geometry` is a
--- `modules.3d.meshgen` builder, or a LÖVE Mesh you made yourself. opts: `texture` (an
--- image id in the assets), `color = { r, g, b, a }`, `emissive` (0..1), `cull` ("back" by
--- default, "none" for thin two-sided things), `shadow = false`, `usage` ("dynamic" for
--- something rebuilt often), `triplanar = 0.5` (texture it by world position from three
--- sides, that many repeats a metre: for ground with no texture coordinates of its own,
--- such as voxels and steep land), and `lod = { 40, 120 }`: beyond each of these distances a
--- coarser copy is drawn instead. The copies are made here (`MeshGen:simplified`), so any
--- mesh can be given them: a voxel chunk, a building, a rock.
function Render3D:set_mesh(id, geometry, opts)
  opts = opts or {}
  build_shaders(self)
  if self.meshes[id] then free_entry(self.meshes[id]) end
  local entry = { color = opts.color or { 1, 1, 1, 1 }, emissive = opts.emissive or 0, cull = opts.cull or "back",
    shadow = opts.shadow ~= false, parts = {}, triplanar = opts.triplanar or 0 }
  if type(geometry) == "table" and geometry.vertices then
    entry.parts[1] = make_part(self, geometry, opts.texture, opts)
    -- the ball it fits in, so that an item drawn with it can be left out when it is out of
    -- view or out of a light's reach without the game having to say how big it is
    if geometry.count > 0 then
      local x0, y0, z0, x1, y1, z1 = geometry:bounds()
      entry.bx, entry.by, entry.bz = (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2
      entry.br = sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2 + (z1 - z0) ^ 2) / 2
    end
    if opts.lod and geometry.count > 0 then
      -- coarser copies for when it is far away, made here and chosen by distance when drawn
      local x0, y0, z0, x1, y1, z1 = geometry:bounds()
      local extent = max(x1 - x0, y1 - y0, z1 - z0)
      local detail = opts.lod_detail or { 10, 5, 3 }          -- cubes across the mesh at each step
      entry.levels = {}
      for index, distance in ipairs(opts.lod) do
        local coarse = geometry:simplified(extent / (detail[index] or detail[#detail]))
        entry.levels[index] = { distance = distance, parts = { make_part(self, coarse, opts.texture, opts) } }
      end
    end
  else
    -- a Mesh made elsewhere (from a worker's packed data, say): `owned` hands it over to be released with the rest
    entry.parts[1] = { mesh = geometry, texture = opts.texture, owned = opts.owned == true, triangles = opts.triangles or 0 }
    if geometry then geometry:setTexture(image_for(self, opts.texture, true) or self.white) end
  end
  self.meshes[id] = entry
  return self
end

-- A mesh id nobody handed over: look for a model of that name in the assets and upload it.
local function from_assets(self, id)
  local model = self.assets:get("model", id)
  if type(model) ~= "table" or model.placeholder then return nil end
  local entry = { color = { 1, 1, 1, 1 }, emissive = 0, cull = "back", shadow = true, parts = {}, generation = self.assets.generation }
  if model.vertices then
    entry.parts[1] = make_part(self, model, nil)                    -- a bare builder, made in code
  else
    for index, part in ipairs(model.parts or {}) do
      entry.parts[index] = make_part(self, part.geometry, part.material, part.skin and { joints = part.joints, weights = part.weights } or nil)
      entry.parts[index].node = part.node                        -- which node of the model it hangs on, if it has nodes
      entry.parts[index].skin = part.skin                        -- or which skin bends it
    end
    entry.rest = model.rest                                       -- where the nodes are when nothing is playing
    entry.model = model
  end
  self.meshes[id] = entry
  return entry
end

--- Forget a mesh handed over with `set_mesh` and free it. An item that still names it draws nothing.
function Render3D:remove_mesh(id)
  if self.meshes[id] then free_entry(self.meshes[id]) end
  self.meshes[id] = nil
  return self
end

--- Has a mesh been handed over under this id?
function Render3D:has_mesh(id) return self.meshes[id] ~= nil end

--- Free every GPU object the renderer made. The assets are not its to free
--- (`assets:release()`). The renderer cannot be used afterwards; make a new one.
function Render3D:release()
  for id in pairs(self.meshes) do self:remove_mesh(id) end
  for _, map in ipairs(self.torch_maps or {}) do map:release() end
  self.torch_maps = nil
  for _, name in ipairs({ "canvas", "depth_canvas", "shadow_map", "white", "quad", "placeholder" }) do
    if self[name] and self[name].release then self[name]:release() end
    self[name] = nil
  end
  for _, shader in pairs(self.shaders or {}) do if shader.release then shader:release() end end
  self.shaders = nil
  return self
end

local function ensure_canvas(self, width, height)
  local w, h = max(1, ceil(width / self.pixel_scale)), max(1, ceil(height / self.pixel_scale))
  if self.canvas and self.canvas_w == w and self.canvas_h == h then return end
  if self.canvas then self.canvas:release() end
  local msaa = math.min(self.msaa, self.caps.msaa or 0)
  self.canvas = self.graphics.newCanvas(w, h, { msaa = msaa > 1 and msaa or 0 })
  if self.depth_canvas then self.depth_canvas:release(); self.depth_canvas = nil end
  if self.ao then self.depth_canvas = self.graphics.newCanvas(w, h, { format = "depth24", readable = true }) end
  self.canvas:setFilter(self.pixel_scale > 1 and "nearest" or "linear", self.pixel_scale > 1 and "nearest" or "linear")
  self.canvas_w, self.canvas_h = w, h
end

-- -- passes --------------------------------------------------------------------------------

-- Put one part of a mesh where it belongs before it is drawn: bent by its skin's bones,
-- or at its node, or simply at the item's place. Returns true when it was skinned (the
-- caller switches skinning off again afterwards).
local function place_part(self, shader, entry, item, part, pose)
  if part.skin and pose and entry.model then
    local joints, count = Gltf.skin(entry.model, part.skin, pose, self.joints)
    send(shader, "uSkinned", 1)
    send(shader, "uJoints", "column", unpack(joints, 1, math.min(count, Shaders3D.MAX_JOINTS)))
    send(shader, "uModel", "column", item.matrix)
    return true
  end
  if pose and part.node then send(shader, "uModel", "column", mat4.multiply(self.m_part, item.matrix, pose[part.node])) end
  return false
end

-- The entry to draw for a mesh id: handed over, or a model from the assets (uploaded on
-- first use, and again if the assets were released since). false: nothing by that name.
local function entry_for(self, id)
  local entry = self.meshes[id]
  if entry and entry.generation and entry.generation ~= self.assets.generation then
    free_entry(entry)
    entry = nil
    self.meshes[id] = nil
  end
  if entry == nil then
    entry = from_assets(self, id) or false
    if entry == false then self.meshes[id] = nil end
  end
  return entry
end

local function draw_mesh_item(self, shader, item, stats, lit)
  local g = self.graphics
  local entry = entry_for(self, item.mesh)
  if not entry then
    -- nothing by that name: a magenta box, so it is seen and counted
    stats.missing = stats.missing + 1
    if lit then
      g.setColor(1, 0, 1, 1)
      send(shader, "uEmissive", 1)
    end
    g.setMeshCullMode("back")
    send(shader, "uModel", "column", item.matrix)
    g.draw(self.placeholder)
    stats.draws, stats.triangles = stats.draws + 1, stats.triangles + 12
    return
  end
  if lit then
    local color = entry.color
    g.setColor(item.r * color[1], item.g * color[2], item.b * color[3], item.a * (color[4] or 1))
    send(shader, "uEmissive", max(entry.emissive, item.emissive or 0))
    if (entry.triplanar or 0) ~= self.triplanar_sent then
      self.triplanar_sent = entry.triplanar or 0
      send(shader, "uTriplanar", self.triplanar_sent)
    end
  end
  g.setMeshCullMode(entry.cull)
  send(shader, "uModel", "column", item.matrix)
  local parts = parts_for(self, entry, item)
  local pose = item.pose or entry.rest
  for index = 1, #parts do
    local part = parts[index]
    if part.mesh then
      local skinned = place_part(self, shader, entry, item, part, pose)
      g.draw(part.mesh)
      if skinned then send(shader, "uSkinned", 0) end
      stats.draws, stats.triangles = stats.draws + 1, stats.triangles + part.triangles
    end
  end
end

-- The texture and the part of it a billboard shows.
local function billboard_source(self, item, uv)
  local image = image_for(self, item.texture, false)
  uv[1], uv[2], uv[3], uv[4] = item.u0, item.v0, item.u1 - item.u0, item.v1 - item.v0
  local sheet = item.frame and self.sheets[item.texture]
  if sheet and image then
    local u0, v0, u1, v1 = Sheet.uv(sheet, item.frame, image:getDimensions())
    uv[1], uv[2], uv[3], uv[4] = u0, v0, u1 - u0, v1 - v0
  end
  return image
end

local function shadow_pass(self, scene, stats)
  local g, camera, env = self.graphics, scene.camera, scene.env
  local sun = env.sun
  if self.shadow_size == 0 or not sun or not sun.shadows then return false end
  local dx, dy, dz = vec3.normalize(sun.direction[1], sun.direction[2], sun.direction[3])
  local reach = self.shadow_distance
  local fx, fy, fz = camera:forward()
  local cx, cy, cz = camera.x + fx * reach * 0.5, camera.y + fy * reach * 0.5, camera.z + fz * reach * 0.5
  -- Snap the centre to the shadow map's texel grid, so shadows do not crawl as the camera moves.
  local view = mat4.look_at(self.m_light_view, -dx, -dy, -dz, 0, 0, 0)
  local texel = 2 * reach / self.shadow_size
  local rx, ry, rz, ux, uy, uz = view[1], view[5], view[9], view[2], view[6], view[10]
  local along_r, along_u = cx * rx + cy * ry + cz * rz, cx * ux + cy * uy + cz * uz
  local off_r, off_u = along_r - floor(along_r / texel) * texel, along_u - floor(along_u / texel) * texel
  cx, cy, cz = cx - rx * off_r - ux * off_u, cy - ry * off_r - uy * off_u, cz - rz * off_r - uz * off_u
  local back = reach * 3
  mat4.look_at(view, cx - dx * back, cy - dy * back, cz - dz * back, cx, cy, cz)
  mat4.ortho(self.m_light_proj, -reach, reach, -reach, reach, 0.1, back * 2)
  -- About a centimetre of slack, as a fraction of the light's depth range. More than that and light
  -- leaks along the edges where a wall meets a ceiling.
  self.shadow_bias = 0.012 / (back * 2 - 0.1)
  mat4.multiply(self.m_light_vp, self.m_light_proj, view)
  self.shadow_texel_world = texel

  local shader = self.shaders.depth
  g.setCanvas({ depthstencil = self.shadow_map })
  g.clear(false, false, true)
  g.setShader(shader)
  g.setDepthMode("lequal", true)
  g.setColor(1, 1, 1, 1)
  send(shader, "uViewProj", "column", self.m_light_vp)
  send(shader, "uUV", self.vec4_identity)
  send(shader, "uAlphaTest", 0)
  local limit = reach * 1.8
  local list, n = scene:list("mesh")
  for index = 1, n do
    local item = list[index]
    local entry = item.shadow and entry_for(self, item.mesh)
    if entry and entry.shadow then
      local near = true
      if item.radius then
        local ox, oy, oz = item.cx - cx, item.cy - cy, item.cz - cz
        near = sqrt(ox * ox + oy * oy + oz * oz) - item.radius < limit
      end
      if near then
        g.setMeshCullMode("none")
        send(shader, "uModel", "column", item.matrix)
        local parts = parts_for(self, entry, item)
        local pose = item.pose or entry.rest
        for part_index = 1, #parts do
          local part = parts[part_index]
          if part.mesh then
            local skinned = place_part(self, shader, entry, item, part, pose)
            g.draw(part.mesh)
            if skinned then send(shader, "uSkinned", 0) end
            stats.shadow_draws = stats.shadow_draws + 1
          end
        end
      end
    end
  end
  -- sprites cast the shape of their picture, turned to face the sun
  list, n = scene:list("billboard")
  send(shader, "uAlphaTest", 0.5)
  g.setMeshCullMode("none")
  local uv = self.vec4
  for index = 1, n do
    local item = list[index]
    if item.shadow and not item.blend then
      local ox, oy, oz = item.x - cx, item.y - cy, item.z - cz
      if sqrt(ox * ox + oy * oy + oz * oz) < limit then
        self.quad:setTexture(billboard_source(self, item, uv) or self.white)
        send(shader, "uUV", uv)
        send(shader, "uModel", "column", scene:billboard_matrix(item, self.m_model, dx, dz))
        g.draw(self.quad)
        stats.shadow_draws = stats.shadow_draws + 1
      end
    end
  end
  return true
end

-- The six ways a cube map looks, as OpenGL defines them: the direction and which way is up.
local FACES = { { 1, 0, 0, 0, -1, 0 }, { -1, 0, 0, 0, -1, 0 }, { 0, 1, 0, 0, 0, 1 }, { 0, -1, 0, 0, 0, -1 }, { 0, 0, 1, 0, -1, 0 }, { 0, 0, -1, 0, -1, 0 } }

-- Draw how far one light sees in every direction, for the meshes within its reach.
local function torch_pass(self, scene, light, stats, map)
  local g, shader = self.graphics, self.shaders.range
  local v = self.vec4
  g.setShader(shader)
  g.setDepthMode("lequal", true)
  g.setMeshCullMode("none")
  g.setColor(1, 1, 1, 1)
  v[1], v[2], v[3], v[4] = light.x, light.y, light.z, light.radius
  send(shader, "uLight", v)
  mat4.perspective(self.m_light_proj, math.pi / 2, 1, 0.05, light.radius)
  local list, n = scene:list("mesh")
  local sprites, sprite_count = scene:list("billboard")
  local uv = { 0, 0, 1, 1 }
  for face = 1, 6 do
    local f = FACES[face]
    mat4.look_at(self.m_light_view, light.x, light.y, light.z, light.x + f[1], light.y + f[2], light.z + f[3], f[4], f[5], f[6])
    g.setCanvas({ { map, face = face }, depth = true })
    g.clear(1, 1, 1, 1, true, true)
    send(shader, "uViewProj", "column", mat4.multiply(self.m_vm_vp, self.m_light_proj, self.m_light_view))
    send(shader, "uUV", self.vec4_identity)
    send(shader, "uAlphaTest", 0)
    for index = 1, n do
      local item = list[index]
      local entry = item.shadow and entry_for(self, item.mesh)
      if entry and entry.shadow then
        local near = true
        if item.radius then
          local ox, oy, oz = item.cx - light.x, item.cy - light.y, item.cz - light.z
          near = sqrt(ox * ox + oy * oy + oz * oz) - item.radius < light.radius
          if near then
            -- and only in the faces of the cube it can be seen through: each looks down one
            -- axis and sees what is nearer that axis than the other two
            local along = ox * f[1] + oy * f[2] + oz * f[3]
            local reach = item.radius * 1.4143
            local a = f[1] ~= 0 and abs(oy) or abs(ox)
            local b = f[3] ~= 0 and abs(oy) or abs(oz)
            near = along + reach > a and along + reach > b and along > -item.radius
          end
        end
        if near then
          send(shader, "uModel", "column", item.matrix)
          local parts = parts_for(self, entry, item)
          local pose = item.pose or entry.rest
          for part_index = 1, #parts do
            local part = parts[part_index]
            if part.mesh then
              local skinned = place_part(self, shader, entry, item, part, pose)
              g.draw(part.mesh)
              if skinned then send(shader, "uSkinned", 0) end
              stats.shadow_draws = stats.shadow_draws + 1
            end
          end
        end
      end
    end
    -- sprites cast the shape of their picture, turned to face the light
    send(shader, "uAlphaTest", 0.5)
    for index = 1, sprite_count do
      local item = sprites[index]
      if item.shadow and not item.blend then
        local ox, oz = item.x - light.x, item.z - light.z
        if ox * ox + oz * oz < light.radius * light.radius and ox * ox + oz * oz > 0.01 then
          self.quad:setTexture(billboard_source(self, item, uv) or self.white)
          uv[3], uv[4] = uv[3], uv[4]
          send(shader, "uUV", uv)
          send(shader, "uModel", "column", scene:billboard_matrix(item, self.m_model, ox, oz))
          g.draw(self.quad)
          stats.shadow_draws = stats.shadow_draws + 1
        end
      end
    end
  end
end

local function frame_uniforms(self, shader, scene, shadowed)
  local camera, env = scene.camera, scene.env
  local v = self.vec
  send(shader, "uFlipY", -1)
  v[1], v[2], v[3] = camera.x, camera.y, camera.z
  send(shader, "uCamera", v)
  send(shader, "uAmbient", env.ambient or { 0.2, 0.2, 0.2 })
  local sun = env.sun
  if sun then
    local dx, dy, dz = vec3.normalize(sun.direction[1], sun.direction[2], sun.direction[3])
    v[1], v[2], v[3] = -dx, -dy, -dz
    send(shader, "uSunDir", v)
    send(shader, "uSunColor", sun.color or { 1, 1, 1 })
  else
    v[1], v[2], v[3] = 0, 1, 0
    send(shader, "uSunDir", v)
    v[1], v[2], v[3] = 0, 0, 0
    send(shader, "uSunColor", v)
  end
  local fog, f = env.fog, self.vec4
  if fog then
    f[1], f[2], f[3], f[4] = fog.near or 10, fog.far or 100, 1, 0
    send(shader, "uFog", f)
    send(shader, "uFogColor", fog.color or { 0.5, 0.5, 0.5 })
  else
    f[1], f[2], f[3], f[4] = 0, 1, 0, 0
    send(shader, "uFog", f)
  end
  local count = self.light_count
  send(shader, "uTorchIndex", self.torch_index or -1)
  send(shader, "uTorchIndex2", self.torch_index2 or -1)
  if self.torch_maps then
    send(shader, "uTorchMap", self.torch_maps[1])
    send(shader, "uTorchMap2", self.torch_maps[2])
  end
  local h = self.vec2
  h[1], h[2] = fog and fog.base or 0, fog and fog.thins or 0
  send(shader, "uFogHeight", h)
  for index = 1, count do
    local light, p, c = self.lights[index], self.light_pos[index], self.light_color[index]
    p[1], p[2], p[3], p[4] = light.x, light.y, light.z, light.radius
    c[1], c[2], c[3] = light.r, light.g, light.b
  end
  send(shader, "uLightCount", count)
  if count > 0 then
    send(shader, "uLightPos", unpack(self.light_pos, 1, count))
    send(shader, "uLightColor", unpack(self.light_color, 1, count))
  end
  send(shader, "uShadowOn", shadowed and 1 or 0)
  if shadowed then
    send(shader, "uLightVP", "column", self.m_light_vp)
    send(shader, "uShadowMap", self.shadow_map)
    send(shader, "uShadowTexel", 1 / self.shadow_size)
    send(shader, "uNormalBias", self.shadow_texel_world * 1.5)
    send(shader, "uShadowBias", self.shadow_bias)
  end
  return count
end

local function draw_billboard(self, shader, scene, item, stats)
  local g, uv = self.graphics, self.vec4
  local texture = billboard_source(self, item, uv)
  if not texture then stats.missing = stats.missing + 1 end
  self.quad:setTexture(texture or self.white)
  send(shader, "uUV", uv)
  send(shader, "uEmissive", item.emissive or 0)
  send(shader, "uShadowPush", item.w * 0.5 + 0.1)
  send(shader, "uModel", "column", scene:billboard_matrix(item, self.m_model))
  g.setColor(item.r, item.g, item.b, item.a)
  g.draw(self.quad)
  stats.draws, stats.triangles, stats.billboards = stats.draws + 1, stats.triangles + 2, stats.billboards + 1
end

--- Draw the scene into the renderer's canvas at this size and return the canvas. Use
--- `draw` unless you want the picture for something else (a texture, a screenshot).
function Render3D:render(scene, width, height)
  local g, camera = self.graphics, scene.camera
  assert(camera, "render3d: the scene has no camera (scene:set_camera)")
  build_shaders(self)
  ensure_canvas(self, width, height)
  local stats = self.stats
  stats.draws, stats.triangles, stats.meshes, stats.billboards, stats.missing, stats.shadow_draws = 0, 0, 0, 0, 0, 0
  stats.width, stats.height = self.canvas_w, self.canvas_h
  -- an item that did not say how big it is takes the size of its mesh, where its matrix puts it
  do
    local list, n = scene:list("mesh")
    for index = 1, n do
      local item = list[index]
      if not item.radius then
        local entry = self.meshes[item.mesh]
        if entry and entry.br then
          local m = item.matrix
          item.cx, item.cy, item.cz = mat4.transform_point(m, entry.bx, entry.by, entry.bz)
          local sx, sy, sz = m[1] * m[1] + m[2] * m[2] + m[3] * m[3], m[5] * m[5] + m[6] * m[6] + m[7] * m[7], m[9] * m[9] + m[10] * m[10] + m[11] * m[11]
          item.radius = entry.br * sqrt(max(sx, sy, sz))
        end
      end
    end
  end
  stats.culled = scene:cull()
  self.eye_x, self.eye_y, self.eye_z = camera.x, camera.y, camera.z

  g.push("all")
  g.origin()
  g.setScissor()
  g.setBlendMode("alpha")

  local shadowed = shadow_pass(self, scene, stats)
  -- which lights count this frame, and whether one of them casts shadows
  self.light_count = scene:nearest_lights(camera.x, camera.y, camera.z, self.max_lights, self.lights)
  self.torch_index, self.torch_index2 = nil, nil
  if self.torch_size > 0 then
    for index = 1, self.light_count do
      local light = self.lights[index]
      -- (a light far beyond its own reach from the eye still lights its patch of ground,
      -- but its shadows there are a few pixels: not worth six views of the scene)
      local away = sqrt((light.x - camera.x) ^ 2 + (light.y - camera.y) ^ 2 + (light.z - camera.z) ^ 2)
      if light.shadow and away < light.radius * 4 then
        if not self.torch_index then
          self.torch_index = index - 1
          torch_pass(self, scene, self.lights[index], stats, self.torch_maps[1])
        else
          self.torch_index2 = index - 1
          torch_pass(self, scene, self.lights[index], stats, self.torch_maps[2])
          break
        end
      end
    end
  end

  -- sky
  local env = scene.env
  local sky = env.sky or {}
  local horizon, top = sky.horizon or { 0.5, 0.6, 0.7 }, sky.top or { 0.2, 0.4, 0.8 }
  if self.depth_canvas then g.setCanvas({ self.canvas, depthstencil = self.depth_canvas }) else g.setCanvas({ self.canvas, depth = true }) end
  g.clear(horizon[1], horizon[2], horizon[3], 1, true, true)
  g.setDepthMode("always", false)
  g.setColor(1, 1, 1, 1)
  if camera.projection_kind ~= "ortho" then
    local shader, v = self.shaders.sky, self.vec
    g.setShader(shader)
    local t = tan(camera.fov / 2)
    local aspect = self.canvas_w / self.canvas_h
    v[1], v[2], v[3] = camera:forward(); send(shader, "uForward", v)
    local rx, ry, rz = camera:right(); v[1], v[2], v[3] = rx * t * aspect, ry * t * aspect, rz * t * aspect; send(shader, "uRight", v)
    local ux, uy, uz = camera:up(); v[1], v[2], v[3] = ux * t, uy * t, uz * t; send(shader, "uUp", v)
    local size = self.vec2
    size[1], size[2] = self.canvas_w, self.canvas_h
    send(shader, "uSize", size)
    send(shader, "uTop", top); send(shader, "uHorizon", horizon)
    local sun = env.sun
    if sun then
      local dx, dy, dz = vec3.normalize(sun.direction[1], sun.direction[2], sun.direction[3])
      v[1], v[2], v[3] = -dx, -dy, -dz; send(shader, "uSunDir", v)
      send(shader, "uSunColor", sun.color or { 1, 1, 1 })
    else
      send(shader, "uSunColor", { 0, 0, 0 })
    end
    g.rectangle("fill", 0, 0, self.canvas_w, self.canvas_h)
  end

  -- meshes
  local shader = self.shaders.lit
  g.setShader(shader)
  g.setDepthMode("lequal", true)
  -- Clip-space Y is flipped for the canvas, which reverses every triangle's winding; LÖVE
  -- already reverses the front face while a Canvas is active, so the two cancel.
  g.setFrontFaceWinding("ccw")
  stats.lights = frame_uniforms(self, shader, scene, shadowed)
  send(shader, "uViewProj", "column", camera:view_projection())
  send(shader, "uUV", self.vec4_identity)
  send(shader, "uWrap", 0)
  send(shader, "uAlphaTest", 0)
  send(shader, "uShadowPush", 0)
  send(shader, "uTriplanar", 0)
  self.triplanar_sent = 0
  local list, n = scene:list("mesh")
  for index = 1, n do
    local item = list[index]
    if item.visible then
      draw_mesh_item(self, shader, item, stats, true)
      stats.meshes = stats.meshes + 1
    end
  end

  -- billboards: solid ones first, then the see-through ones from far to near
  list, n = scene:list("billboard")
  if self.triplanar_sent ~= 0 then send(shader, "uTriplanar", 0); self.triplanar_sent = 0 end
  if n > 0 then
    g.setMeshCullMode("none")
    send(shader, "uWrap", 1)
    send(shader, "uAlphaTest", 0.5)
    for index = 1, n do
      local item = list[index]
      if item.visible and not item.blend then draw_billboard(self, shader, scene, item, stats) end
    end
    local count = scene:blended_back_to_front(self.blended)
    if count > 0 then
      send(shader, "uAlphaTest", 0.01)
      g.setDepthMode("lequal", false)
      for index = 1, count do draw_billboard(self, shader, scene, self.blended[index], stats) end
      g.setDepthMode("lequal", true)
    end
    send(shader, "uWrap", 0)
    send(shader, "uAlphaTest", 0)
    send(shader, "uShadowPush", 0)
    send(shader, "uUV", self.vec4_identity)
  end

  -- the viewmodel: over everything already drawn, with its own lens
  list, n = scene:list("viewmodel")
  if n > 0 then
    g.clear(false, false, true)
    local inverse = mat4.invert(self.m_inverse_view, camera:view())
    for index = 1, n do
      local item = list[index]
      mat4.perspective(self.m_vm_proj, item.fov or math.rad(55), self.canvas_w / self.canvas_h, 0.01, 10)
      send(shader, "uViewProj", "column", mat4.multiply(self.m_vm_vp, self.m_vm_proj, camera:view()))
      local world = mat4.multiply(self.m_model, inverse, item.matrix)
      local saved = item.matrix
      item.matrix = world
      draw_mesh_item(self, shader, item, stats, true)
      item.matrix = saved
    end
  end

  -- debug lines, flat over the picture
  list, n = scene:list("line")
  if n > 0 then
    g.setShader()
    g.setDepthMode("always", false)
    local sx, sy = self.canvas_w / camera.width, self.canvas_h / camera.height
    for index = 1, n do
      local item = list[index]
      local ax, ay = camera:to_screen(item.ax, item.ay, item.az)
      local bx, by = camera:to_screen(item.bx, item.by, item.bz)
      if ax and bx then
        g.setColor(item.r, item.g, item.b, item.a)
        g.line((ax - camera.viewport_x) * sx, (ay - camera.viewport_y) * sy, (bx - camera.viewport_x) * sx, (by - camera.viewport_y) * sy)
      end
    end
  end

  g.pop()
  return self.canvas
end

--- Draw the scene into a rectangle of whatever is being drawn to (the window, by
--- default). Returns `renderer.stats`.
function Render3D:draw(scene, x, y, width, height)
  local g = self.graphics
  flush_ui()
  if not width then
    x, y = x or 0, y or 0
    width, height = g.getDimensions()
  end
  if scene.camera then scene.camera:set_viewport(x, y, width, height) end
  local canvas = self:render(scene, width, height)
  local r, gr, b, a = g.getColor()
  local mode, alpha = g.getBlendMode()
  g.setColor(1, 1, 1, 1)
  g.setBlendMode("alpha", "premultiplied")
  local previous = self.ao and g.getShader and g.getShader() or nil
  if self.ao and self.depth_canvas and scene.camera and scene.camera.projection_kind ~= "ortho" then
    local shader, camera, v = self.shaders.ao, scene.camera, self.vec2
    g.setShader(shader)
    send(shader, "uDepth", self.depth_canvas)
    v[1], v[2] = camera.near, camera.far; send(shader, "uPlanes", v)
    local t = tan(camera.fov / 2)
    v[1], v[2] = t * self.canvas_w / self.canvas_h, t; send(shader, "uProject", v)
    v[1], v[2] = 1 / self.canvas_w, 1 / self.canvas_h; send(shader, "uTexel", v)
    send(shader, "uRadius", self.ao.radius); send(shader, "uStrength", self.ao.strength)
  end
  g.draw(canvas, x, y, 0, width / self.canvas_w, height / self.canvas_h)
  if self.ao then g.setShader(previous) end
  g.setBlendMode(mode, alpha)
  g.setColor(r, gr, b, a)
  return self.stats
end

return Render3D
