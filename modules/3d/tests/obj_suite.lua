-- obj: a Wavefront .obj model read into geometry, and loaded by id through the assets.
local Obj = require("modules.3d.obj")
local Assets = require("modules.core.assets")
local Fs = require("modules.core.fs")

return function(t)
  local CUBE = [[
# a unit cube with two materials
v 0 0 0
v 1 0 0
v 1 1 0
v 0 1 0
v 0 0 1
v 1 0 1
v 1 1 1
v 0 1 1
vt 0 0
vt 1 0
vt 1 1
vt 0 1
vn 0 0 1
usemtl wood
f 5/1/1 6/2/1 7/3/1 8/4/1
f 2 1 4 3
usemtl iron
f -4//1 -3//1 -2//1
]]

  t.test("an .obj becomes parts by material, with quads split and missing normals worked out", function()
    local model = assert(Obj.parse(CUBE))
    t.eq(#model.parts, 2); t.eq(model.parts[1].material, "wood"); t.eq(model.parts[2].material, "iron")
    local wood = model.parts[1].geometry
    t.eq(wood:triangles(), 4, "two quads"); t.eq(wood.count, 8)
    t.eq(wood.vertices[6], 1, "the given normal"); t.eq(wood.vertices[7], 0); t.eq(wood.vertices[8], 1, "v is flipped: 0 is the top of the image")
    t.near(wood.vertices[4 * 12 + 6], -1, 1e-9, "the back face had no normal: it comes from the winding")
    t.eq(model.parts[2].geometry:triangles(), 1, "negative indices count back from the end")
    t.eq(model.triangles, 5)
    t.eq(model.min_x, 0); t.eq(model.max_y, 1); t.eq(model.max_z, 1)
    t.near(model.radius, math.sqrt(3), 1e-9)
    t.eq(assert(Obj.parse(CUBE, { scale = 2 })).max_x, 2)
  end)

  t.test("a broken .obj says which line", function()
    local model, why = Obj.parse("v 0 0 0\nv 1 0\n")
    t.eq(model, nil); t.contains(why, "line 2: a vertex needs three numbers")
    model, why = Obj.parse("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 9\n")
    t.eq(model, nil); t.contains(why, "line 4: a face uses vertex 9, which does not exist")
    model, why = Obj.parse("v 0 0 0\n")
    t.eq(model, nil); t.contains(why, "no faces")
  end)

  t.test("the assets load models from a models/ folder", function()
    local files = { ["assets/models/cube.obj"] = CUBE, ["assets/models/bad.obj"] = "f 1 2 3\n" }
    local assets = Assets.new({ loaders = {
      model = function(entry)
        local model, why = Obj.parse(files[entry.path], entry)
        if not model then error(why, 0) end
        return model
      end,
    } })
    t.eq(assets:scan("assets", Fs.memory(files)), 2)
    t.eq(assets:get("model", "cube").triangles, 5)
    local broken, why = assets:get("model", "bad")
    t.eq(broken, nil); t.contains(why, "vertex 1, which does not exist")
  end)
end
