-- render3d and mesh3d against a stand-in for love.graphics: what gets drawn, in what order,
-- with no GPU. What it looks like is checked with screenshots (docs/3D.md).
local Render3D = require("modules.3d.render3d")
local Mesh3D = require("modules.3d.mesh3d")
local Shaders3D = require("modules.3d.shaders3d")
local Scene3D = require("modules.3d.scene3d")
local Camera3D = require("modules.3d.camera3d")
local MeshGen = require("modules.3d.meshgen")
local Assets = require("modules.core.assets")

--- A love.graphics that writes down what it was asked to do.
local function recorder(opts)
  opts = opts or {}
  local log = { calls = {}, sent = {}, released = 0, shaders = {}, uvs = {} }
  local function object(kind, extra)
    local o = extra or {}
    o.kind = kind
    return setmetatable(o, { __index = function(_, name)
      return function(self, ...)
        if name == "release" then log.released = log.released + 1 end
        if name == "hasUniform" then return true end
        if name == "send" then
          log.sent[(...)] = { select(2, ...) }
          if (...) == "uUV" then                      -- the renderer reuses one table: keep what it said at the time
            local uv = select(2, ...)
            log.uvs[#log.uvs + 1] = { uv[1], uv[2], uv[3], uv[4] }
          end
        end
        if name == "setTexture" then self.texture = (...) end
        if name == "getDimensions" then return self.w or 1, self.h or 1 end
        return self
      end
    end })
  end
  local g = {}
  g.getSupported = function() return { glsl3 = opts.glsl3 ~= false } end
  g.getCanvasFormats = function() return { depth24 = true } end
  g.getSystemLimits = function() return { canvasmsaa = 8 } end
  g.getDimensions = function() return 800, 600 end
  g.getColor = function() return 1, 1, 1, 1 end
  g.getBlendMode = function() return "alpha", "alphamultiply" end
  g.newShader = function(source) log.shaders[#log.shaders + 1] = source; return object("shader") end
  g.newCanvas = function(w, h, settings) return object("canvas", { w = w, h = h, settings = settings }) end
  g.newMesh = function(_, vertices) return object("mesh", { vertices = vertices }) end
  g.draw = function(what) log.calls[#log.calls + 1] = { "draw", what } end
  g.setCanvas = function(target) log.calls[#log.calls + 1] = { "canvas", target } end
  log.image = function(w, h) return object("image", { w = w or 32, h = h or 32 }) end
  return setmetatable(g, { __index = function(_, name)
    return function(...) log.calls[#log.calls + 1] = { name, ... } end
  end }), log
end

local function draws(log, kind)
  local count = 0
  for _, call in ipairs(log.calls) do
    if call[1] == "draw" and (not kind or call[2].kind == kind) then count = count + 1 end
  end
  return count
end

return function(t)
  local function setup(opts)
    local g, log = recorder(opts)
    opts = opts or {}
    opts.graphics = g
    local renderer = Render3D.new(opts)
    local scene = Scene3D.new()
    scene:set_camera(Camera3D.new({ x = 0, y = 1.6, z = 0, far = 100 }))
    renderer:set_mesh("crate", MeshGen.new():box(-0.5, 0, -0.5, 0.5, 1, 0.5))
    return renderer, scene, log, g
  end

  t.test("the shader sources are built for what the GPU can do", function()
    local lit = Shaders3D.build("lit", { glsl3 = true, shadows = true })
    t.contains(lit, "#pragma language glsl3"); t.contains(lit, "#define SHADOWS 1"); t.contains(lit, "#define MAX_LIGHTS 8")
    t.eq(lit:find("#pragma language glsl3", 1, true), 1, "the pragma must be the first line")
    local basic = Shaders3D.build("lit", { glsl3 = false, shadows = true })
    t.eq(basic:find("#pragma", 1, true), nil); t.eq(basic:find("#define SHADOWS", 1, true), nil, "no shadows without GLSL 3")
    for _, name in ipairs(Shaders3D.names()) do t.ok(#Shaders3D.build(name) > 100) end
    local ok, err = pcall(Shaders3D.build, "water")
    t.eq(ok, false); t.contains(err, "no program named 'water'")
  end)

  t.test("packing writes the builder's numbers as bytes, with indices from zero", function()
    local g = MeshGen.new():color(1, 0.5, 0, 1):box(0, 0, 0, 1, 2, 3)
    local data, index_data, index_type, count, total = Mesh3D.pack(g)
    if not data then return t.skip("no JIT here: meshes are built from tables instead") end
    t.eq(count, 24); t.eq(total, 36); t.eq(index_type, "uint16")
    t.eq(data:getSize(), 24 * Mesh3D.BYTES)
    local ffi = require("ffi")
    local floats = ffi.cast("const float*", data:getFFIPointer())
    t.near(floats[0], g.vertices[1], 1e-6); t.near(floats[2], g.vertices[3], 1e-6); t.near(floats[5], g.vertices[6], 1e-6)
    local bytes = ffi.cast("const uint8_t*", data:getFFIPointer())
    t.eq(bytes[32], 255); t.eq(bytes[33], 128); t.eq(bytes[34], 0); t.eq(bytes[35], 255)
    local indices = ffi.cast("const uint16_t*", index_data:getFFIPointer())
    t.eq(indices[0], g.indices[1] - 1); t.eq(indices[35], g.indices[36] - 1)
    t.eq(Mesh3D.new(MeshGen.new(), { graphics = recorder() }), nil, "an empty builder makes no mesh")
  end)

  t.test("a frame draws each visible mesh and billboard once, after the shadow map", function()
    local renderer, scene, log = setup()
    scene:mesh("crate", 0, 0, -5, { radius = 1 })
    scene:mesh("crate", 2, 0, -8, { radius = 1 })
    scene:billboard("grunt", -2, 0, -6, 1, 1.8)
    scene:light(0, 2, -4, 1, 0.5, 0.2, 6)
    log.calls = {}
    local stats = renderer:draw(scene, 10, 20, 640, 360)
    t.eq(stats.meshes, 2); t.eq(stats.billboards, 1); t.eq(stats.draws, 3); t.eq(stats.lights, 1)
    t.eq(stats.shadow_draws, 3, "two crates and the sprite cast")
    t.eq(stats.triangles, 12 + 12 + 2); t.eq(stats.width, 640); t.eq(stats.height, 360)
    t.eq(draws(log, "mesh"), 3 + 3, "shadow pass, then the picture")
    t.eq(draws(log, "canvas"), 1, "and the canvas is drawn into the rectangle once")
    t.eq(log.calls[#log.calls - 2][1], "draw"); t.eq(log.calls[#log.calls - 2][2].kind, "canvas")
    t.eq(scene.camera.viewport_x, 10); t.eq(scene.camera.width, 640, "the camera now matches the rectangle")
    t.eq(log.sent.uLightCount[1], 1); t.eq(log.sent.uShadowOn[1], 1)
  end)

  t.test("what the camera cannot see is not drawn, but still casts if it is near", function()
    local renderer, scene, log = setup()
    scene:mesh("crate", 0, 0, -5, { radius = 1 })
    scene:mesh("crate", 0, 0, 5, { radius = 1 })                 -- behind
    log.calls = {}
    local stats = renderer:draw(scene, 0, 0, 640, 360)
    t.eq(stats.meshes, 1); t.eq(stats.culled, 1); t.eq(stats.shadow_draws, 2)
  end)

  t.test("no shadows when the sun does not ask, when switched off, or without GLSL 3", function()
    local renderer, scene = setup()
    scene:mesh("crate", 0, 0, -5)
    scene:set_environment({ sun = { direction = { 0, -1, 0 }, color = { 1, 1, 1 }, shadows = false } })
    t.eq(renderer:draw(scene, 0, 0, 320, 200).shadow_draws, 0)
    renderer, scene = setup({ shadows = false })
    scene:mesh("crate", 0, 0, -5)
    t.eq(renderer:draw(scene, 0, 0, 320, 200).shadow_draws, 0)
    local log
    renderer, scene, log = setup({ glsl3 = false })
    scene:mesh("crate", 0, 0, -5)
    t.eq(renderer:draw(scene, 0, 0, 320, 200).shadow_draws, 0)
    t.eq(renderer.caps.shadows, false); t.contains(renderer.caps.reason, "no GLSL 3")
    t.eq(log.shaders[1]:find("#pragma", 1, true), nil, "and the shaders were built without it")
  end)

  t.test("missing things are drawn as placeholders and counted", function()
    local renderer, scene, log = setup({ shadows = false })
    scene:mesh("never registered", 0, 0, -5)
    scene:billboard("no such texture", 1, 0, -5, 1, 1)
    log.calls = {}
    local stats = renderer:draw(scene, 0, 0, 320, 200)
    t.eq(stats.missing, 2); t.eq(stats.draws, 2)
    t.eq(renderer:has_mesh("never registered"), false)
  end)

  t.test("only the nearest lights are sent when there are more than the limit", function()
    local renderer, scene, log = setup({ max_lights = 2, shadows = false })
    for index = 1, 5 do scene:light(0, 1, -index * 10, index, 0, 0, 5) end
    t.eq(renderer:draw(scene, 0, 0, 320, 200).lights, 2)
    t.eq(#log.sent.uLightPos, 2); t.eq(log.sent.uLightPos[1][3], -10)
  end)

  t.test("see-through sprites come after the solid ones, and the viewmodel after everything", function()
    local renderer, scene, log = setup({ shadows = false })
    renderer:set_mesh("gun", MeshGen.new():box(0, 0, 0, 0.1, 0.1, 0.4))
    scene:billboard("smoke", 0, 0, -4, 1, 1, { blend = true })
    scene:billboard("grunt", 0, 0, -6, 1, 1)
    scene:mesh("crate", 0, 0, -9)
    scene:viewmodel("gun", 0.2, -0.2, -0.4)
    log.calls = {}
    renderer:draw(scene, 0, 0, 320, 200)
    local order = {}
    for _, call in ipairs(log.calls) do
      if call[1] == "draw" and call[2].kind == "mesh" then order[#order + 1] = call[2] end
    end
    t.eq(#order, 4)
    t.eq(order[1], renderer.meshes.crate.parts[1].mesh); t.eq(order[2], renderer.quad); t.eq(order[3], renderer.quad)
    t.eq(order[4], renderer.meshes.gun.parts[1].mesh)
  end)

  t.test("pixel_scale draws small and scales up; the canvas is rebuilt only when the size changes", function()
    local renderer, scene = setup({ pixel_scale = 4, shadows = false })
    local stats = renderer:draw(scene, 0, 0, 640, 360)
    t.eq(stats.width, 160); t.eq(stats.height, 90)
    local canvas = renderer.canvas
    renderer:draw(scene, 0, 0, 640, 360)
    t.eq(renderer.canvas, canvas)
    renderer:draw(scene, 0, 0, 800, 360)
    t.ok(renderer.canvas ~= canvas)
  end)

  t.test("replacing a mesh frees the old one; release frees everything", function()
    local renderer, _, log = setup()
    local before = log.released
    renderer:set_mesh("crate", MeshGen.new():sphere(0, 0, 0, 1))
    t.eq(log.released, before + 1)
    renderer:set_mesh("empty", MeshGen.new())
    t.eq(renderer:has_mesh("empty"), true, "an empty builder is registered and simply draws nothing")
    renderer:remove_mesh("empty")
    renderer:release()
    t.ok(log.released >= before + 5, "meshes, shaders and canvases")
    t.eq(next(renderer.meshes), nil)
  end)

  t.test("a scene with no camera is refused with a reason", function()
    local renderer = setup()
    local ok, err = pcall(renderer.draw, renderer, Scene3D.new(), 0, 0, 100, 100)
    t.eq(ok, false); t.contains(err, "the scene has no camera")
  end)

  t.test("textures and models come from the assets by id; sprite sheets give a frame its part of the image", function()
    local g, log = recorder()
    local made = 0
    local assets = Assets.new({ loaders = {
      image = function(entry) return log.image(entry.w, entry.h) end,
      model = function() error("a model here is always made in code") end,
    } })
    assets:declare({
      image = { grunt = { path = "grunt.png", w = 128, h = 32 }, wood = { path = "wood.png" } },
      model = {
        post = { make = function() made = made + 1; return MeshGen.new():cylinder(0, 0, 0, 0.2, 2, { segments = 6 }) end },
        cart = { make = function()
          return { parts = { { material = "wood", geometry = MeshGen.new():box(0, 0, 0, 1, 1, 2) },
                             { material = "iron", geometry = MeshGen.new():box(0, 1, 0, 1, 1.1, 2) } } }
        end },
      },
    })
    local renderer = Render3D.new({ graphics = g, assets = assets, shadows = false, sheets = { grunt = { frame_w = 32, frame_h = 32 } } })
    local scene = Scene3D.new()
    scene:set_camera(Camera3D.new({ far = 100 }))
    scene:mesh("post", 0, 0, -5); scene:mesh("post", 2, 0, -5); scene:mesh("cart", -2, 0, -6)
    scene:billboard("grunt", 0, 0, -8, 1, 1, { frame = 3 })
    local stats = renderer:draw(scene, 0, 0, 320, 200)
    t.eq(stats.missing, 0); t.eq(made, 1, "a model is uploaded once however often it is drawn")
    t.eq(stats.draws, 2 + 2 + 1, "two posts, a cart of two parts, a sprite")
    t.eq(renderer.meshes.cart.parts[1].mesh.texture, assets:get("image", "wood"), "a part wears the image named like its material")
    t.eq(renderer.meshes.cart.parts[2].mesh.texture, renderer.white, "and is plain when there is none")
    local framed
    for _, uv in ipairs(log.uvs) do if uv[1] == 0.5 then framed = uv end end
    t.ok(framed, "frame 3 of four across starts half way")
    t.near(framed[3], 0.25, 1e-9); t.near(framed[4], 1, 1e-9)
    -- releasing the assets (a reload) uploads the model again from the new one
    assets:release()
    renderer:draw(scene, 0, 0, 320, 200)
    t.eq(made, 2)
    t.eq(renderer.assets, assets); t.ok(Render3D.new({ graphics = g }).assets, "a renderer always has assets")
  end)

  t.test("with lod, a mesh far away is drawn from a coarser copy made automatically", function()
    local renderer, scene = setup({ shadows = false })
    renderer:set_mesh("rock", MeshGen.new():sphere(0, 0, 0, 2, { segments = 32, rings = 24 }), { lod = { 30, 80 } })
    local full = renderer.meshes.rock.parts[1].triangles
    local function triangles_at(distance)
      scene:clear()
      scene:mesh("rock", 0, 1.6, -distance)
      return renderer:draw(scene, 0, 0, 320, 200).triangles
    end
    t.eq(triangles_at(10), full)
    local middle, far = triangles_at(50), triangles_at(90)
    t.ok(middle < full * 0.6, "at 50 m: " .. middle .. " of " .. full)
    t.ok(far < middle * 0.6, "at 90 m fewer again: " .. far)
    local before = #renderer.meshes.rock.levels
    renderer:set_mesh("rock", MeshGen.new():box(0, 0, 0, 1, 1, 1))
    t.eq(before, 2); t.eq(renderer.meshes.rock.levels, nil, "replacing it replaces the copies too")
  end)

  t.test("a model with moving parts draws each part where its node is: the rest pose, or the pose given", function()
    local mat4 = require("modules.3d.math3d").mat4
    local g, log = recorder()
    local assets = Assets.new({ loaders = { model = function() error("made in code") end } })
    local rest = { mat4.new(), mat4.translation(mat4.new(), 1, 0, 0) }
    assets:declare({ model = { robot = { make = function()
      return { rest = rest, parts = { { node = 1, material = "steel", geometry = MeshGen.new():box(0, 0, 0, 1, 1, 1) },
                                      { node = 2, material = "steel", geometry = MeshGen.new():box(0, 0, 0, 0.5, 0.2, 0.2) } } }
    end } } })
    local renderer = Render3D.new({ graphics = g, assets = assets, shadows = false })
    local scene = Scene3D.new()
    scene:set_camera(Camera3D.new({ far = 100 }))
    scene:mesh("robot", 10, 0, -5)
    t.eq(renderer:draw(scene, 0, 0, 320, 200).draws, 2)
    t.near(log.sent.uModel[2][13], 11, 1e-9, "the arm is drawn a metre along from the body, as at rest")
    scene:clear()
    scene:mesh("robot", 10, 0, -5, { pose = { mat4.translation(mat4.new(), 0, 2, 0), mat4.translation(mat4.new(), 1, 3, 0) } })
    renderer:draw(scene, 0, 0, 320, 200)
    t.near(log.sent.uModel[2][14], 3, 1e-9, "and where the pose puts it when one is given")
  end)

  t.test("a skinned part is drawn with its bones' matrices, and skinning is switched off again after it", function()
    local mat4 = require("modules.3d.math3d").mat4
    local g, log = recorder()
    local assets = Assets.new({ loaders = { model = function() error("made in code") end } })
    local rest = { mat4.new(), mat4.new(), mat4.translation(mat4.new(), 0, 1, 0) }
    local strip = MeshGen.new():quad(0, 0, 0, 0.2, 0, 0, 0.2, 2, 0, 0, 2, 0)
    assets:declare({ model = { worm = { make = function()
      return { rest = rest, skins = { { joints = { 2, 3 }, inverse = { mat4.new(), mat4.translation(mat4.new(), 0, -1, 0) } } },
        parts = { { node = 1, skin = 1, material = "skin", geometry = strip, joints = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0 },
          weights = { 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0 } } } }
    end } } })
    local renderer = Render3D.new({ graphics = g, assets = assets, shadows = false })
    local scene = Scene3D.new()
    scene:set_camera(Camera3D.new({ far = 100 }))
    scene:mesh("worm", 0, 0, -5)
    renderer:draw(scene, 0, 0, 320, 200)
    t.eq(#log.sent.uJoints, 3, "the layout, then one matrix a bone"); t.eq(log.sent.uJoints[1], "column")
    t.near(log.sent.uJoints[3][14], 0, 1e-9, "at rest the upper bone's matrix is the identity")
    t.eq(log.sent.uSkinned[1], 0, "skinning is off again for whatever is drawn next")
    t.eq(#renderer.meshes.worm.parts[1].mesh.vertices[1], 20, "the mesh carries bones and weights for each vertex")
  end)
end
