-- obj: read a Wavefront .obj model into geometry. Pure Lua.
--
-- The simplest model format there is: every modelling tool writes it, and it is text.
-- Positions, normals, texture coordinates and faces are read; faces with more than three
-- corners are split into triangles; each `usemtl` name becomes its own part, so a model
-- can have several materials.
--
--   local Obj = require("modules.3d.obj")
--   local model, why = Obj.parse(text)
--   -- model.parts     { { material = "body", geometry = <meshgen builder> }, ... } in file order
--   -- model.min_x .. model.max_z   the box around it
--   -- model.radius    the distance from the origin to its furthest vertex (for culling)
--
-- You rarely call this yourself: `modules.core.assets` loads `assets/models/*.obj` with it
-- (`assets:get("model", "crate")`), and `modules.3d.render3d` draws a model by its id.
-- A part's material name is looked up as an image id, so a part named "wood" gets the
-- texture "wood" when there is one, and is drawn plain otherwise.
--
-- Conventions: the file's units are metres and its axes are the toolkit's (Y up, -Z
-- forward), which is what Blender's exporter writes by default. `opts.scale` and
-- `opts.flip_v` (default true: .obj puts v = 0 at the bottom of the image) adjust.
-- Faces without normals get flat ones from their winding. Colours, smoothing groups, the
-- .mtl file, curves and animation are not read.
--
-- Boundaries: pure Lua, no LÖVE, no file access: it takes the text. A problem with the
-- file is returned as nil and a message with the line number, never raised.
local MeshGen = require("modules.3d.meshgen")
local vec3 = require("modules.3d.math3d").vec3

local Obj = {}

local huge, sqrt = math.huge, math.sqrt

--- Parse the text of an .obj file. opts.scale (default 1), opts.flip_v (default true).
function Obj.parse(text, opts)
  opts = opts or {}
  if type(text) ~= "string" then return nil, "Obj.parse needs the file's text" end
  local scale, flip = opts.scale or 1, opts.flip_v ~= false
  local positions, normals, uvs = {}, {}, {}
  local parts, by_material, current = {}, {}, nil
  local function part(material)
    local found = by_material[material]
    if not found then
      found = { material = material, geometry = MeshGen.new() }
      by_material[material] = found
      parts[#parts + 1] = found
    end
    current = found
  end
  local line_number = 0
  local corners = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    line_number = line_number + 1
    local keyword, rest = line:match("^%s*(%S+)%s*(.-)%s*$")
    if keyword == "v" then
      local x, y, z = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if not z then return nil, "line " .. line_number .. ": a vertex needs three numbers" end
      positions[#positions + 1] = { x * scale, y * scale, z * scale }
    elseif keyword == "vn" then
      local x, y, z = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if not z then return nil, "line " .. line_number .. ": a normal needs three numbers" end
      normals[#normals + 1] = { vec3.normalize(x, y, z) }
    elseif keyword == "vt" then
      local u, v = rest:match("^(%S+)%s*(%S*)")
      u, v = tonumber(u), tonumber(v) or 0
      if not u then return nil, "line " .. line_number .. ": a texture coordinate needs a number" end
      uvs[#uvs + 1] = { u, flip and 1 - v or v }
    elseif keyword == "usemtl" then
      part(rest ~= "" and rest or "default")
    elseif keyword == "f" then
      if not current then part("default") end
      local count = 0
      for corner in rest:gmatch("%S+") do
        local p, t, n = corner:match("^(-?%d+)/?(-?%d*)/?(-?%d*)$")
        p, t, n = tonumber(p), tonumber(t), tonumber(n)
        if not p then return nil, "line " .. line_number .. ": cannot read the face corner '" .. corner .. "'" end
        if p < 0 then p = #positions + 1 + p end                 -- negative counts back from the end
        if t and t < 0 then t = #uvs + 1 + t end
        if n and n < 0 then n = #normals + 1 + n end
        if not positions[p] then return nil, "line " .. line_number .. ": a face uses vertex " .. p .. ", which does not exist" end
        count = count + 1
        corners[count] = corners[count] or {}
        corners[count][1], corners[count][2], corners[count][3] = positions[p], t and uvs[t] or nil, n and normals[n] or nil
      end
      if count < 3 then return nil, "line " .. line_number .. ": a face needs at least three corners" end
      -- one flat normal for corners that did not bring their own
      local a, b, c = corners[1][1], corners[2][1], corners[3][1]
      local fx, fy, fz = vec3.normalize(vec3.cross(b[1] - a[1], b[2] - a[2], b[3] - a[3], c[1] - a[1], c[2] - a[2], c[3] - a[3]))
      local g = current.geometry
      local first = g.count + 1
      for index = 1, count do
        local position, uv, normal = corners[index][1], corners[index][2], corners[index][3]
        g:vertex(position[1], position[2], position[3], normal and normal[1] or fx, normal and normal[2] or fy, normal and normal[3] or fz,
          uv and uv[1] or 0, uv and uv[2] or 0)
      end
      for index = 2, count - 1 do g:triangle(first, first + index - 1, first + index) end
    end
  end
  local model = { parts = {}, min_x = huge, min_y = huge, min_z = huge, max_x = -huge, max_y = -huge, max_z = -huge, radius = 0, triangles = 0 }
  for _, item in ipairs(parts) do
    if item.geometry.count > 0 then
      model.parts[#model.parts + 1] = item
      model.triangles = model.triangles + item.geometry:triangles()
      local x0, y0, z0, x1, y1, z1 = item.geometry:bounds()
      model.min_x, model.min_y, model.min_z = math.min(model.min_x, x0), math.min(model.min_y, y0), math.min(model.min_z, z0)
      model.max_x, model.max_y, model.max_z = math.max(model.max_x, x1), math.max(model.max_y, y1), math.max(model.max_z, z1)
    end
  end
  if #model.parts == 0 then return nil, "the file has no faces" end
  for _, position in ipairs(positions) do
    local distance = sqrt(position[1] ^ 2 + position[2] ^ 2 + position[3] ^ 2)
    if distance > model.radius then model.radius = distance end
  end
  return model
end

return Obj
