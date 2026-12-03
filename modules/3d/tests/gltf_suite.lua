-- gltf: a model with parts and an animation, built here byte by byte and read back.
local Gltf = require("modules.3d.gltf")
local json = require("modules.core.json")
local math3d = require("modules.3d.math3d")
local mat4, quat = math3d.mat4, math3d.quat

--- A two-part model: a body (a quad) with an arm (a triangle) hung 1 m to its side. One
--- animation, "wave": over a second the arm turns a quarter turn about Z and the body
--- rises 2 m. Returns the JSON text and the binary buffer.
local function robot()
  local floats, shorts = {}, {}
  local function f(...) for _, value in ipairs({ ... }) do floats[#floats + 1] = love.data.pack("string", "<f", value) end end
  local positions_at = 0
  f(0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0)                       -- body: 4 positions
  f(0, 0, 0, 0.5, 0, 0, 0, 0.5, 0)                            -- arm: 3 positions
  f(0, 0.5, 1)                                                 -- times
  local qx, qy, qz, qw = quat.from_axis_angle(0, 0, 1, math.pi / 4)
  local rx, ry, rz, rw = quat.from_axis_angle(0, 0, 1, math.pi / 2)
  f(0, 0, 0, 1, qx, qy, qz, qw, rx, ry, rz, rw)                -- arm rotations
  f(0, 0, 0, 0, 1, 0, 0, 2, 0)                                 -- body translations
  for _, index in ipairs({ 0, 1, 2, 0, 2, 3 }) do shorts[#shorts + 1] = love.data.pack("string", "<H", index) end
  local float_bytes, short_bytes = table.concat(floats), table.concat(shorts)
  local doc = {
    asset = { version = "2.0" },
    buffers = { { byteLength = #float_bytes + #short_bytes } },
    bufferViews = { { buffer = 0, byteOffset = positions_at, byteLength = #float_bytes }, { buffer = 0, byteOffset = #float_bytes, byteLength = #short_bytes } },
    accessors = {
      { bufferView = 0, byteOffset = 0, componentType = 5126, count = 4, type = "VEC3" },
      { bufferView = 0, byteOffset = 48, componentType = 5126, count = 3, type = "VEC3" },
      { bufferView = 0, byteOffset = 84, componentType = 5126, count = 3, type = "SCALAR" },
      { bufferView = 0, byteOffset = 96, componentType = 5126, count = 3, type = "VEC4" },
      { bufferView = 0, byteOffset = 144, componentType = 5126, count = 3, type = "VEC3" },
      { bufferView = 1, byteOffset = 0, componentType = 5123, count = 6, type = "SCALAR" },
    },
    materials = { { name = "steel", pbrMetallicRoughness = { baseColorFactor = { 0.5, 0.6, 0.7, 1 } } } },
    meshes = { { name = "body", primitives = { { attributes = { POSITION = 0 }, indices = 5, material = 0 } } },
               { name = "arm", primitives = { { attributes = { POSITION = 1 } } } } },
    nodes = { { name = "body", mesh = 0, children = { 1 } }, { name = "arm", mesh = 1, translation = { 1, 0, 0 } } },
    animations = { { name = "wave", samplers = { { input = 2, output = 3 }, { input = 2, output = 4 } },
      channels = { { sampler = 0, target = { node = 1, path = "rotation" } }, { sampler = 1, target = { node = 0, path = "translation" } } } } },
  }
  return doc, float_bytes .. short_bytes
end

return function(t)
  local function near3(ax, ay, az, bx, by, bz, message)
    t.near(ax, bx, 1e-5, message); t.near(ay, by, 1e-5, message); t.near(az, bz, 1e-5, message)
  end

  local function as_gltf()
    local doc, bin = robot()
    doc.buffers[1].uri = "data:application/octet-stream;base64," .. love.data.encode("string", "base64", bin)
    return json.encode(doc)
  end

  t.test("a .gltf with its data inline: parts, materials, the node tree and the box round it", function()
    local model = assert(Gltf.parse(as_gltf()))
    t.eq(#model.parts, 2); t.eq(#model.nodes, 2); t.eq(model.triangles, 3)
    t.eq(model.parts[1].material, "steel"); t.eq(model.parts[2].material, "default")
    t.eq(model.parts[1].geometry:triangles(), 2); t.eq(model.parts[1].geometry.vertices[9], 0.5, "the material's colour")
    near3(1, 1, 0, model.parts[1].geometry:position(3))
    t.eq(model.nodes[2].parent, 1); t.eq(model.names.arm, 2)
    near3(1, 0, 0, mat4.transform_point(model.rest[2], 0, 0, 0))
    t.near(model.max_x, 1.5, 1e-6, "the arm, hung a metre out, reaches 1.5"); t.near(model.min_x, 0, 1e-6)
    t.eq(Gltf.animations(model)[1], "wave"); t.near(model.animations.wave.duration, 1, 1e-6); t.eq(model.skinned, false)
  end)

  t.test("a pose is every node's matrix at a moment: parents carry their children", function()
    local model = assert(Gltf.parse(as_gltf()))
    local function at(m, x, y, z, ex, ey, ez, message)
      local px, py, pz = mat4.transform_point(m, x, y, z)
      near3(ex, ey, ez, px, py, pz, message)
    end
    local pose = Gltf.pose(model, "wave", 0, {})
    at(pose[1], 0, 0, 0, 0, 0, 0); at(pose[2], 0.5, 0, 0, 1.5, 0, 0)
    Gltf.pose(model, "wave", 0.5, pose)
    at(pose[1], 0, 0, 0, 0, 1, 0, "the body is half way up")
    local s = math.sqrt(0.5)
    at(pose[2], 0.5, 0, 0, 1 + 0.5 * s, 1 + 0.5 * s, 0, "the arm has turned 45 degrees, and rose with the body")
    Gltf.pose(model, "wave", 0.75, pose)
    local a = math.rad(67.5)
    at(pose[2], 0.5, 0, 0, 1 + 0.5 * math.cos(a), 1.5 + 0.5 * math.sin(a), 0, "between keys the turn is the short way round")
    local same = Gltf.pose(model, "wave", 1.75, pose)
    t.eq(same, pose, "the same tables are reused")
    at(pose[2], 0.5, 0, 0, 1 + 0.5 * math.cos(a), 1.5 + 0.5 * math.sin(a), 0, "time wraps round the clip")
    Gltf.pose(model, "wave", 5, pose, { once = true })
    at(pose[2], 0.5, 0, 0, 1, 2.5, 0, "or stops at its end")
    local ok, err = pcall(Gltf.pose, model, "dance", 0)
    t.eq(ok, false); t.contains(err, "no animation named 'dance'")
  end)

  t.test("a .glb (one binary file) and a .gltf with a .bin beside it read the same", function()
    local doc, bin = robot()
    local text = json.encode(doc)
    while #text % 4 ~= 0 do text = text .. " " end
    while #bin % 4 ~= 0 do bin = bin .. "\0" end
    local glb = "glTF" .. love.data.pack("string", "<I4I4", 2, 12 + 8 + #text + 8 + #bin)
      .. love.data.pack("string", "<I4", #text) .. "JSON" .. text .. love.data.pack("string", "<I4", #bin) .. "BIN\0" .. bin
    local from_glb = assert(Gltf.parse(glb))
    t.eq(from_glb.triangles, 3); near3(1, 1, 0, from_glb.parts[1].geometry:position(3))
    doc.buffers[1].uri = "robot.bin"
    local asked
    local beside = assert(Gltf.parse(json.encode(doc), { read = function(uri) asked = uri; return bin end }))
    t.eq(asked, "robot.bin"); t.eq(beside.triangles, 3)
    t.eq(assert(Gltf.parse(glb, { scale = 2 })).max_x, 3, "scaled: positions and the arm's offset both")
  end)

  t.test("a file that is not a model, or is cut short, is refused with a reason", function()
    local model, why = Gltf.parse("hello")
    t.eq(model, nil); t.contains(why, "not a glTF file")
    model, why = Gltf.parse(json.encode({ asset = { version = "1.0" } }))
    t.eq(model, nil); t.contains(why, "not glTF 2.0")
    local doc, bin = robot()
    doc.buffers[1].uri = "data:application/octet-stream;base64," .. love.data.encode("string", "base64", bin:sub(1, 30))
    model, why = Gltf.parse(json.encode(doc))
    t.eq(model, nil); t.contains(why, "runs past the end of its buffer")
    doc.buffers[1].uri = "missing.bin"
    model, why = Gltf.parse(json.encode(doc))
    t.eq(model, nil); t.contains(why, "could not be read")
  end)

  t.test("a skin: each vertex follows bones by weights, and the bones' matrices come from the pose", function()
    -- a strip 2 m tall with two bones: one at its foot, one half way up. The top vertex follows the upper bone.
    local floats, bytes = {}, {}
    local function f(...) for _, value in ipairs({ ... }) do floats[#floats + 1] = love.data.pack("string", "<f", value) end end
    f(0, 0, 0, 0.2, 0, 0, 0, 2, 0)                                           -- positions: 0
    f(1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0)                                     -- weights: 36
    local identity, up = mat4.new(), mat4.translation(mat4.new(), 0, -1, 0)
    for k = 1, 16 do f(identity[k]) end                                       -- inverse bind matrices: 84
    for k = 1, 16 do f(up[k]) end
    for _, joint in ipairs({ 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0 }) do bytes[#bytes + 1] = string.char(joint) end
    local a, b = table.concat(floats), table.concat(bytes)
    local doc = { asset = { version = "2.0" }, buffers = { { byteLength = #a + #b } },
      bufferViews = { { buffer = 0, byteOffset = 0, byteLength = #a }, { buffer = 0, byteOffset = #a, byteLength = #b } },
      accessors = { { bufferView = 0, byteOffset = 0, componentType = 5126, count = 3, type = "VEC3" },
        { bufferView = 0, byteOffset = 36, componentType = 5126, count = 3, type = "VEC4" },
        { bufferView = 0, byteOffset = 84, componentType = 5126, count = 2, type = "MAT4" },
        { bufferView = 1, byteOffset = 0, componentType = 5121, count = 3, type = "VEC4" } },
      meshes = { { name = "strip", primitives = { { attributes = { POSITION = 0, JOINTS_0 = 3, WEIGHTS_0 = 1 } } } } },
      nodes = { { name = "body", mesh = 0, skin = 0 }, { name = "foot", children = { 2 } }, { name = "knee", translation = { 0, 1, 0 } } },
      skins = { { joints = { 1, 2 }, inverseBindMatrices = 2 } } }
    doc.buffers[1].uri = "data:application/octet-stream;base64," .. love.data.encode("string", "base64", a .. b)
    local model = assert(Gltf.parse(json.encode(doc)))
    local part = model.parts[1]
    t.eq(model.skinned, true); t.eq(part.skin, 1); t.eq(#part.joints, 12); t.eq(part.joints[9], 1, "the top vertex follows bone 2")
    t.eq(part.weights[1], 1); t.eq(#model.skins[1].joints, 2); t.eq(model.skins[1].joints[2], 3)
    -- at rest every bone's matrix is the identity: the skin is where it was modelled
    local joints, count = Gltf.skin(model, 1, model.rest, {})
    t.eq(count, 2)
    for j = 1, 2 do for k = 1, 16 do t.near(joints[j][k], identity[k], 1e-6) end end
    -- bend the knee a quarter turn about Z: the top vertex (a metre above the knee) swings round it
    local pose = Gltf.pose(model, nil, 0, {})
    local qx, qy, qz, qw = quat.from_axis_angle(0, 0, 1, math.pi / 2)
    mat4.compose(pose[3], 0, 1, 0, qx, qy, qz, qw, 1)
    Gltf.skin(model, 1, pose, joints)
    local x, y, z = mat4.transform_point(joints[2], 0, 2, 0)
    near3(-1, 1, 0, x, y, z, "the top of the strip, bent over at the knee")
    x, y, z = mat4.transform_point(joints[1], 0.2, 0, 0)
    near3(0.2, 0, 0, x, y, z, "the foot stays put")
  end)
end
