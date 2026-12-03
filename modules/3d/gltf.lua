-- gltf: read a glTF 2.0 model, with its parts and its animation. Pure Lua.
--
-- glTF is what Blender and most tools export. A model is a tree of named nodes (a body, a
-- turret on it, a barrel on that), meshes hung on the nodes, and animations that move the
-- nodes over time. This reads `.gltf` (text, with its data inline or beside it) and `.glb`
-- (one binary file).
--
--   local Gltf = require("modules.3d.gltf")
--   local model, why = Gltf.parse(text, { read = function(uri) return file_contents end })
--   -- model.parts        { { node = 3, material = "steel", geometry = <meshgen builder> }, ... }
--   -- model.nodes        { { name, parent, translation, rotation, scale }, ... }
--   -- model.animations   { walk = { duration = 1.2, channels = ... }, ... }
--   -- model.rest         the nodes' matrices when nothing is playing
--
--   local pose = Gltf.pose(model, "walk", time, pose)     -- one matrix per node, at that moment
--   scene:mesh("robot", x, y, z, { yaw = yaw, pose = pose })   -- modules.3d.scene3d / render3d
--
-- You rarely call `parse`: `modules.core.assets` loads `assets/models/*.gltf` and `*.glb`
-- with it, and the renderer draws a model by id. `pose` is what a game calls, each frame,
-- for each thing that is animated; `time` wraps round the clip's length unless
-- `opts.once` is set.
--
-- Two kinds of model animate. Rigid parts hung on nodes turn, slide and scale: machines,
-- doors, turrets, vehicles, creatures built from separate limbs. And a skin, one mesh bent
-- by bones as a character with a continuous surface has: each vertex follows up to four
-- bones by weights (`part.joints`, `part.weights`, `Gltf.skin`), which the renderer blends
-- on the GPU. A skin may have up to 48 bones.
--
-- Not read: cameras, lights, morph targets, textures (a part's material *name* is used to
-- find an image of that name), sparse accessors and extensions.
--
-- Boundaries: pure Lua, no LÖVE, no file access: it takes the text, and a `read` function
-- for files the model refers to. A problem is returned as nil and a message, never raised.
local json = require("modules.core.json")
local MeshGen = require("modules.3d.meshgen")
local math3d = require("modules.3d.math3d")
local mat4, quat = math3d.mat4, math3d.quat

local Gltf = {}

local floor, byte = math.floor, string.byte

-- -- bytes -------------------------------------------------------------------------------------

local B64 = {}
do
  local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for index = 1, 64 do B64[alphabet:byte(index)] = index - 1 end
end

local function base64(text)
  local out, bits, count = {}, 0, 0
  for index = 1, #text do
    local value = B64[text:byte(index)]
    if value then
      bits, count = bits * 64 + value, count + 6
      if count >= 8 then
        count = count - 8
        local high = floor(bits / 2 ^ count)
        out[#out + 1] = string.char(high)
        bits = bits - high * 2 ^ count
      end
    end
  end
  return table.concat(out)
end

local function u16(data, at) local a, b = byte(data, at, at + 1); return a + b * 256 end
local function u32(data, at) local a, b, c, d = byte(data, at, at + 3); return a + b * 256 + c * 65536 + d * 16777216 end
local function f32(data, at)
  local a, b, c, d = byte(data, at, at + 3)
  local sign = d >= 128 and -1 or 1
  local exponent = (d % 128) * 2 + floor(c / 128)
  local mantissa = (c % 128) * 65536 + b * 256 + a
  if exponent == 0 then return mantissa == 0 and 0 or sign * math.ldexp(mantissa, -149) end
  if exponent == 255 then return mantissa == 0 and sign * math.huge or 0 / 0 end
  return sign * math.ldexp(mantissa + 8388608, exponent - 150)
end

local READ = { [5126] = { f32, 4 }, [5123] = { u16, 2 }, [5125] = { u32, 4 }, [5121] = { function(d, at) return byte(d, at) end, 1 } }
local WIDTH = { SCALAR = 1, VEC2 = 2, VEC3 = 3, VEC4 = 4, MAT4 = 16 }

-- Every number of an accessor, as one flat list, and how many numbers make an element.
local function numbers(doc, buffers, index)
  local accessor = doc.accessors and doc.accessors[index + 1]
  if not accessor then return nil, "accessor " .. tostring(index) .. " does not exist" end
  local view = doc.bufferViews and doc.bufferViews[(accessor.bufferView or -1) + 1]
  if not view then return nil, "accessor " .. index .. " has no buffer view" end
  local data = buffers[view.buffer + 1]
  if not data then return nil, "buffer " .. view.buffer .. " could not be read" end
  local reader, width = READ[accessor.componentType], WIDTH[accessor.type]
  if not reader or not width then return nil, "accessor " .. index .. " has a type this reader does not know" end
  local read, size = reader[1], reader[2]
  local stride = view.byteStride or size * width
  local start = (view.byteOffset or 0) + (accessor.byteOffset or 0) + 1
  if start + (accessor.count - 1) * stride + size * width - 1 > #data then return nil, "accessor " .. index .. " runs past the end of its buffer" end
  local out, n = {}, 0
  for element = 0, accessor.count - 1 do
    local at = start + element * stride
    for component = 0, width - 1 do
      n = n + 1
      out[n] = read(data, at + component * size)
    end
  end
  return out, width
end

-- -- parsing -----------------------------------------------------------------------------------

--- Parse the contents of a .gltf or .glb file. opts.read(uri) returns the contents of a
--- file the model refers to (its .bin); opts.scale multiplies positions.
function Gltf.parse(text, opts)
  opts = opts or {}
  if type(text) ~= "string" then return nil, "Gltf.parse needs the file's contents" end
  local doc, embedded
  if text:sub(1, 4) == "glTF" then
    local at = 13
    while at + 8 <= #text do
      local length, kind = u32(text, at), text:sub(at + 4, at + 7)
      local chunk = text:sub(at + 8, at + 7 + length)
      if kind == "JSON" then doc = chunk elseif kind == "BIN\0" then embedded = chunk end
      at = at + 8 + length
    end
    if not doc then return nil, "the .glb has no JSON part" end
    text = doc
  end
  local ok, parsed = pcall(json.decode, text)
  if not ok or type(parsed) ~= "table" then return nil, "not a glTF file: " .. tostring(parsed) end
  doc = parsed
  if not (doc.asset and tostring(doc.asset.version):sub(1, 1) == "2") then return nil, "not glTF 2.0" end

  local buffers = {}
  for index, buffer in ipairs(doc.buffers or {}) do
    if not buffer.uri then
      buffers[index] = embedded
    elseif buffer.uri:sub(1, 5) == "data:" then
      buffers[index] = base64(buffer.uri:sub((buffer.uri:find(",", 1, true) or 0) + 1))
    elseif opts.read then
      buffers[index] = opts.read(buffer.uri)
    end
  end

  local scale = opts.scale or 1
  local model = { nodes = {}, parts = {}, animations = {}, names = {}, skinned = doc.skins ~= nil and #doc.skins > 0, triangles = 0,
    min_x = math.huge, min_y = math.huge, min_z = math.huge, max_x = -math.huge, max_y = -math.huge, max_z = -math.huge, radius = 0 }

  for index, node in ipairs(doc.nodes or {}) do
    local t, r, s = node.translation or { 0, 0, 0 }, node.rotation or { 0, 0, 0, 1 }, node.scale or { 1, 1, 1 }
    model.nodes[index] = { name = node.name or ("node" .. index), translation = { t[1] * scale, t[2] * scale, t[3] * scale },
      rotation = { r[1], r[2], r[3], r[4] }, scale = { s[1], s[2], s[3] }, matrix = node.matrix, mesh = node.mesh, skin = node.skin, parent = nil }
    model.names[model.nodes[index].name] = index
  end
  for index, node in ipairs(doc.nodes or {}) do
    for _, child in ipairs(node.children or {}) do
      if model.nodes[child + 1] then model.nodes[child + 1].parent = index end
    end
  end
  -- parents before children, so one pass works out the tree
  model.order = {}
  local placed = {}
  local function place(index)
    if placed[index] then return end
    local parent = model.nodes[index].parent
    if parent then place(parent) end
    placed[index] = true
    model.order[#model.order + 1] = index
  end
  for index = 1, #model.nodes do place(index) end

  for node_index, node in ipairs(model.nodes) do
    local mesh = node.mesh and doc.meshes and doc.meshes[node.mesh + 1]
    for _, primitive in ipairs(mesh and mesh.primitives or {}) do
      if (primitive.mode or 4) == 4 then
        local attributes = primitive.attributes or {}
        local positions, why = numbers(doc, buffers, attributes.POSITION or -1)
        if not positions then return nil, "mesh '" .. tostring(mesh.name) .. "': " .. tostring(why) end
        local normals = attributes.NORMAL and numbers(doc, buffers, attributes.NORMAL)
        local uvs = attributes.TEXCOORD_0 and numbers(doc, buffers, attributes.TEXCOORD_0)
        local material = primitive.material and doc.materials and doc.materials[primitive.material + 1]
        local g = MeshGen.new()
        local factor = material and material.pbrMetallicRoughness and material.pbrMetallicRoughness.baseColorFactor
        if factor then g:color(factor[1], factor[2], factor[3], factor[4] or 1) end
        local count = #positions / 3
        for v = 0, count - 1 do
          local x, y, z = positions[v * 3 + 1] * scale, positions[v * 3 + 2] * scale, positions[v * 3 + 3] * scale
          g:vertex(x, y, z, normals and normals[v * 3 + 1] or 0, normals and normals[v * 3 + 2] or 1, normals and normals[v * 3 + 3] or 0,
            uvs and uvs[v * 2 + 1] or 0, uvs and uvs[v * 2 + 2] or 0)
        end
        if primitive.indices then
          local indices, problem = numbers(doc, buffers, primitive.indices)
          if not indices then return nil, "mesh '" .. tostring(mesh.name) .. "': " .. tostring(problem) end
          for index = 1, #indices - 2, 3 do g:triangle(indices[index] + 1, indices[index + 1] + 1, indices[index + 2] + 1) end
        else
          for v = 1, count - 2, 3 do g:triangle(v, v + 1, v + 2) end
        end
        local part = { node = node_index, material = material and material.name or "default", geometry = g }
        -- a skin: which bones move each vertex, and how much
        if node.skin and attributes.JOINTS_0 and attributes.WEIGHTS_0 then
          part.joints, part.weights = numbers(doc, buffers, attributes.JOINTS_0), numbers(doc, buffers, attributes.WEIGHTS_0)
          if part.joints and part.weights then part.skin = node.skin + 1 end
        end
        model.parts[#model.parts + 1] = part
        model.triangles = model.triangles + g:triangles()
      end
    end
  end
  if #model.parts == 0 then return nil, "the file has no triangle meshes" end

  model.skins = {}
  for index, skin in ipairs(doc.skins or {}) do
    local joints, inverse = {}, {}
    for j, node in ipairs(skin.joints or {}) do joints[j] = node + 1 end
    local flat = skin.inverseBindMatrices and numbers(doc, buffers, skin.inverseBindMatrices)
    for j = 1, #joints do
      local m = mat4.new()
      if flat then
        for k = 1, 16 do m[k] = flat[(j - 1) * 16 + k] end
        m[13], m[14], m[15] = m[13] * scale, m[14] * scale, m[15] * scale
      end
      inverse[j] = m
    end
    model.skins[index] = { joints = joints, inverse = inverse }
  end

  for index, animation in ipairs(doc.animations or {}) do
    local clip = { duration = 0, channels = {} }
    for _, channel in ipairs(animation.channels or {}) do
      local sampler = animation.samplers and animation.samplers[channel.sampler + 1]
      local target = channel.target or {}
      if sampler and target.node and (target.path == "translation" or target.path == "rotation" or target.path == "scale") then
        local times = numbers(doc, buffers, sampler.input)
        local values, width = numbers(doc, buffers, sampler.output)
        if times and values then
          if sampler.interpolation == "CUBICSPLINE" then
            -- each key is in-tangent, value, out-tangent: keep the values and blend them straight
            local plain = {}
            for key = 0, #times - 1 do
              for component = 1, width do plain[key * width + component] = values[(key * 3 + 1) * width + component] end
            end
            values = plain
          end
          if target.path == "translation" and scale ~= 1 then for i = 1, #values do values[i] = values[i] * scale end end
          clip.channels[#clip.channels + 1] = { node = target.node + 1, path = target.path, times = times, values = values, width = width,
            step = sampler.interpolation == "STEP" }
          if times[#times] > clip.duration then clip.duration = times[#times] end
        end
      end
    end
    model.animations[animation.name or ("animation" .. index)] = clip
  end

  model.rest = Gltf.pose(model, nil, 0, {})
  -- the box round it, in its rest pose
  for _, part in ipairs(model.parts) do
    local m, v = model.rest[part.node], part.geometry.vertices
    for n = 0, (part.geometry.count - 1) * MeshGen.STRIDE, MeshGen.STRIDE do
      local x, y, z = mat4.transform_point(m, v[n + 1], v[n + 2], v[n + 3])
      model.min_x, model.min_y, model.min_z = math.min(model.min_x, x), math.min(model.min_y, y), math.min(model.min_z, z)
      model.max_x, model.max_y, model.max_z = math.max(model.max_x, x), math.max(model.max_y, y), math.max(model.max_z, z)
      local distance = math.sqrt(x * x + y * y + z * z)
      if distance > model.radius then model.radius = distance end
    end
  end
  return model
end

-- -- animation ---------------------------------------------------------------------------------

-- The value of a channel at a time, written into `into` (3 or 4 numbers).
local function sample(channel, time, into)
  local times, values, width = channel.times, channel.values, channel.width
  local count = #times
  local key = 1
  if time >= times[count] then key = count
  elseif time > times[1] then
    local low, high = 1, count
    while high - low > 1 do
      local middle = floor((low + high) / 2)
      if times[middle] <= time then low = middle else high = middle end
    end
    key = low
  end
  local a = (key - 1) * width
  if key == count or channel.step or time <= times[1] then
    for component = 1, width do into[component] = values[a + component] end
    return
  end
  local t = (time - times[key]) / (times[key + 1] - times[key])
  local b = a + width
  if width == 4 then
    into[1], into[2], into[3], into[4] = quat.slerp(values[a + 1], values[a + 2], values[a + 3], values[a + 4], values[b + 1], values[b + 2], values[b + 3], values[b + 4], t)
  else
    for component = 1, width do into[component] = values[a + component] + (values[b + component] - values[a + component]) * t end
  end
end

local scratch_t, scratch_r, scratch_s, scratch_local = {}, {}, {}, mat4.new()

--- The matrix of every node at a moment of an animation: `out[node_index]`, each a mat4
--- in the model's own space. `name` nil gives the rest pose. Time wraps round the clip
--- unless opts.once. Pass the same `out` each frame and nothing is allocated.
function Gltf.pose(model, name, time, out, opts)
  out = out or {}
  local clip = name and model.animations[name]
  if name and not clip then error("gltf: the model has no animation named '" .. tostring(name) .. "'", 2) end
  if clip and clip.duration > 0 then
    if opts and opts.once then time = math.max(0, math.min(time, clip.duration)) else time = time % clip.duration end
  end
  local moved = model.scratch_moved or {}
  model.scratch_moved = moved
  for index = 1, #model.nodes do moved[index] = nil end
  for _, channel in ipairs(clip and clip.channels or {}) do
    local slot = moved[channel.node]
    if not slot then slot = {}; moved[channel.node] = slot end
    slot[channel.path] = channel
  end
  for _, index in ipairs(model.order) do
    local node, slot = model.nodes[index], moved[index]
    local m = out[index]
    if not m then m = mat4.new(); out[index] = m end
    local local_matrix = scratch_local
    if node.matrix and not slot then
      mat4.copy(local_matrix, node.matrix)
    else
      local t, r, s = node.translation, node.rotation, node.scale
      if slot and slot.translation then sample(slot.translation, time, scratch_t); t = scratch_t end
      if slot and slot.rotation then sample(slot.rotation, time, scratch_r); r = scratch_r end
      if slot and slot.scale then sample(slot.scale, time, scratch_s); s = scratch_s end
      mat4.compose(local_matrix, t[1], t[2], t[3], r[1], r[2], r[3], r[4], s[1], s[2], s[3])
    end
    if node.parent then mat4.multiply(m, out[node.parent], local_matrix) else mat4.copy(m, local_matrix) end
  end
  return out
end

--- The matrices a skin's bones apply to its vertices at a pose: `out[j]` for joint j, and
--- how many. A vertex is moved by a blend of up to four of them, by its weights; the
--- renderer does that on the GPU.
function Gltf.skin(model, index, pose, out)
  local skin = model.skins[index]
  out = out or {}
  for j = 1, #skin.joints do
    local m = out[j]
    if not m then m = mat4.new(); out[j] = m end
    mat4.multiply(m, pose[skin.joints[j]], skin.inverse[j])
  end
  return out, #skin.joints
end

--- The names of a model's animations, sorted.
function Gltf.animations(model)
  local names = {}
  for name in pairs(model.animations) do names[#names + 1] = name end
  table.sort(names)
  return names
end

return Gltf
