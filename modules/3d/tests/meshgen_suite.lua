-- meshgen: shapes as numbers. Every face must face outwards, or it is invisible in game.
local MeshGen = require("modules.3d.meshgen")
local math3d = require("modules.3d.math3d")
local vec3, mat4 = math3d.vec3, math3d.mat4

return function(t)
  --- For every triangle: its winding agrees with its vertices' normals, and (for a convex
  --- shape around `centre`) it faces away from the centre. Returns how many were checked.
  local function check_outward(g, cx, cy, cz, label)
    local S, v = MeshGen.STRIDE, g.vertices
    for index = 1, #g.indices, 3 do
      local a, b, c = (g.indices[index] - 1) * S, (g.indices[index + 1] - 1) * S, (g.indices[index + 2] - 1) * S
      local nx, ny, nz, area = vec3.normalize(vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3],
        v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3]))
      if area > 1e-9 then
        local mx, my, mz = (v[a + 1] + v[b + 1] + v[c + 1]) / 3 - cx, (v[a + 2] + v[b + 2] + v[c + 2]) / 3 - cy, (v[a + 3] + v[b + 3] + v[c + 3]) / 3 - cz
        if vec3.dot(nx, ny, nz, mx, my, mz) <= 0 then return false, label .. ": triangle " .. ((index + 2) / 3) .. " faces inwards" end
        for _, at in ipairs({ a, b, c }) do
          if vec3.dot(nx, ny, nz, v[at + 4], v[at + 5], v[at + 6]) <= 0.2 then
            return false, label .. ": triangle " .. ((index + 2) / 3) .. " is wound against its vertex normal"
          end
        end
      end
    end
    return true
  end

  t.test("a box has six faces, 24 vertices, 12 triangles, all facing outwards", function()
    local g = MeshGen.new():box(-1, 0, -2, 1, 3, 2)
    t.eq(g.count, 24); t.eq(g:triangles(), 12); t.eq(#g.vertices, 24 * MeshGen.STRIDE)
    t.ok(check_outward(g, 0, 1.5, 0, "box"))
    local x0, y0, z0, x1, y1, z1 = g:bounds()
    t.eq(x0, -1); t.eq(y0, 0); t.eq(z0, -2); t.eq(x1, 1); t.eq(y1, 3); t.eq(z1, 2)
    t.eq(MeshGen.new():box(0, 0, 0, 1, 1, 1, { skip = { ["-y"] = true, ["+y"] = true } }):triangles(), 8)
    -- the check itself can fail: the same quad wound the wrong way round is caught
    local inside_out = MeshGen.new():quad(0, 1, 0, 1, 1, 0, 1, 1, 1, 0, 1, 1)
    local ok, why = check_outward(inside_out, 0.5, 0, 0.5, "upside-down lid")
    t.eq(ok, false); t.contains(why, "faces inwards")
  end)

  t.test("box textures tile by the metre unless asked to fit each face", function()
    local g = MeshGen.new():box(0, 0, 0, 4, 2, 1, { tile = 0.5 })
    local umin, umax = math.huge, -math.huge
    for n = 0, 3 * MeshGen.STRIDE, MeshGen.STRIDE do                -- the +Z face: 4 metres wide
      umin, umax = math.min(umin, g.vertices[n + 7]), math.max(umax, g.vertices[n + 7])
    end
    t.near(umax - umin, 2, 1e-12, "4 metres at half a repeat per metre")
    g = MeshGen.new():box(0, 0, 0, 4, 2, 1, { uv = "face" })
    for n = 0, (g.count - 1) * MeshGen.STRIDE, MeshGen.STRIDE do
      t.ok(g.vertices[n + 7] >= 0 and g.vertices[n + 7] <= 1 and g.vertices[n + 8] >= 0 and g.vertices[n + 8] <= 1)
    end
  end)

  t.test("a quad's normal comes from its winding, and vertices take the current colour", function()
    local g = MeshGen.new():color(0.5, 0.25, 1, 0.75)
    g:quad(0, 0, 1, 1, 0, 1, 1, 0, 0, 0, 0, 0)                        -- counter-clockwise seen from above
    t.near(g.vertices[5], 1, 1e-12, "normal is +Y")
    t.eq(g.vertices[9], 0.5); t.eq(g.vertices[10], 0.25); t.eq(g.vertices[11], 1); t.eq(g.vertices[12], 0.75)
    g:color(1, 1, 1)
    g:quad(0, 0, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1)                        -- the other way round
    t.near(g.vertices[4 * MeshGen.STRIDE + 5], -1, 1e-12, "normal is -Y")
    t.eq(g.vertices[4 * MeshGen.STRIDE + 12], 1, "alpha defaults to 1")
  end)

  t.test("a plane faces up and can be cut into a grid", function()
    local g = MeshGen.new():plane(-4, -4, 4, 4, 1, { segments_x = 4, segments_z = 2 })
    t.eq(g.count, 15); t.eq(g:triangles(), 16)
    t.ok(check_outward(g, 0, -100, 0, "plane"))
  end)

  t.test("cylinders, cones and spheres face outwards with smooth sides", function()
    local g = MeshGen.new():cylinder(2, 1, -3, 0.5, 2, { segments = 12 })
    t.ok(check_outward(g, 2, 2, -3, "cylinder"))
    t.eq(g:triangles(), 12 * 2 + 12 * 2)
    local x0, y0, _, x1, y1 = g:bounds()
    t.near(x0, 1.5, 1e-9); t.near(x1, 2.5, 1e-9); t.near(y0, 1, 1e-9); t.near(y1, 3, 1e-9)
    g = MeshGen.new():cylinder(0, 0, 0, 1, 2, { radius_top = 0, segments = 8 })
    t.ok(check_outward(g, 0, 0.7, 0, "cone"))
    t.eq(g:triangles(), 8 * 2 + 8, "a cone has no top cap")
    g = MeshGen.new():sphere(1, 2, 3, 2, { segments = 10, rings = 6 })
    t.ok(check_outward(g, 1, 2, 3, "sphere"))
    t.eq(g:triangles(), 10 * (6 - 1) * 2)
    for n = 0, (g.count - 1) * MeshGen.STRIDE, MeshGen.STRIDE do
      t.near(vec3.distance(g.vertices[n + 1], g.vertices[n + 2], g.vertices[n + 3], 1, 2, 3), 2, 1e-9)
    end
  end)

  t.test("a convex solid is built from the same planes collide3d takes: a box, and a ramp", function()
    local box = MeshGen.new():convex({ 1, 0, 0, 1,  -1, 0, 0, 1,  0, 1, 0, 2,  0, -1, 0, 0,  0, 0, 1, 3,  0, 0, -1, 3 })
    t.eq(box:triangles(), 12); t.eq(box.count, 24)
    t.ok(check_outward(box, 0, 1, 0, "convex box"))
    local ramp = MeshGen.new():convex({ 0, -1, 0, 0,  0, 0, 1, 0,  1, 0, 0, 2,  -1, 0, 0, 2,  0, 0, -1, 4,  0, 0.8, 0.6, 0 })
    t.ok(check_outward(ramp, 0, 0.8, -3, "ramp"))
    t.eq(ramp:triangles(), 2 + 2 + 1 + 1 + 2, "bottom, back and slope are quads; the two sides are triangles")
    local x0, y0, z0, x1, y1, z1 = ramp:bounds()
    t.near(x0, -2, 1e-9); t.near(y0, 0, 1e-9); t.near(z0, -4, 1e-9); t.near(x1, 2, 1e-9); t.near(y1, 3, 1e-9); t.near(z1, 0, 1e-9)
  end)

  t.test("append places another builder with a matrix and leaves it alone; transform moves in place", function()
    local post = MeshGen.new():color(1, 0, 0):box(-0.5, 0, -0.5, 0.5, 2, 0.5)
    local scene = MeshGen.new():box(-5, -1, -5, 5, 0, 5)
    scene:append(post, mat4.place(mat4.new(), 3, 0, 0, math.pi / 2, 1)):append(post)
    t.eq(scene.count, 72); t.eq(scene:triangles(), 36); t.eq(post.count, 24)
    t.eq(scene.indices[#scene.indices], 72, "indices point at the appended vertices")
    local x, y, z = scene:position(25)
    t.near(x, 3 + 0.5, 1e-9, "a quarter turn left takes +Z to +X"); t.near(y, 0, 1e-9); t.near(z, 0.5, 1e-9)
    t.eq(scene.vertices[24 * MeshGen.STRIDE + 9], 1, "colour comes along")
    post:transform(mat4.translation(mat4.new(), 0, 10, 0))
    local _, y0 = post:bounds()
    t.eq(y0, 10)
    t.ok(check_outward(post, 0, 11, 0, "moved box"))
  end)

  t.test("clear empties a builder and keeps it usable; an empty one has no bounds", function()
    local g = MeshGen.new():sphere(0, 0, 0, 1)
    g:clear()
    t.eq(g.count, 0); t.eq(#g.vertices, 0); t.eq(#g.indices, 0); t.eq(g:bounds(), nil)
    g:box(0, 0, 0, 1, 1, 1)
    t.eq(g.count, 24)
  end)

  t.test("simplified makes a coarser copy of any mesh: fewer triangles, the same shape", function()
    local ball = MeshGen.new():color(0.2, 0.6, 1):sphere(0, 0, 0, 2, { segments = 32, rings = 24 })
    local coarse, rough = ball:simplified(0.5), ball:simplified(1.5)
    t.ok(coarse:triangles() < ball:triangles() * 0.5, coarse:triangles() .. " of " .. ball:triangles())
    t.ok(rough:triangles() < coarse:triangles() * 0.5 and rough:triangles() >= 8, "and coarser still: " .. rough:triangles())
    local x0, y0, z0, x1, y1, z1 = coarse:bounds()
    t.near(x0, -2, 0.3); t.near(x1, 2, 0.3); t.near(y0, -2, 0.3); t.near(y1, 2, 0.3); t.near(z0, -2, 0.3); t.near(z1, 2, 0.3)
    local S, v = MeshGen.STRIDE, coarse.vertices
    for n = 0, (coarse.count - 1) * S, S do
      t.near(vec3.length(v[n + 4], v[n + 5], v[n + 6]), 1, 1e-9, "normals stay unit length")
      t.ok(vec3.dot(v[n + 4], v[n + 5], v[n + 6], v[n + 1], v[n + 2], v[n + 3]) > 0, "and still point outwards")
      t.near(v[n + 10], 0.6, 1e-9, "colour is kept")
    end
    for index = 1, #coarse.indices, 3 do
      local a, b, c = (coarse.indices[index] - 1) * S, (coarse.indices[index + 1] - 1) * S, (coarse.indices[index + 2] - 1) * S
      local nx, ny, nz = vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3], v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3])
      t.ok(vec3.dot(nx, ny, nz, v[a + 1], v[a + 2], v[a + 3]) > 0, "triangles keep facing outwards")
    end
    t.eq(ball:triangles(), 32 * 23 * 2, "the original is untouched")
    t.eq(MeshGen.new():simplified(1).count, 0)
  end)
end
