-- meshgen: build 3D shapes as plain data.
--
-- Placeholder art, level geometry, debug shapes and anything generated at run time
-- (terrain, voxels, cut holes) start here: a builder you add primitives to, which ends up
-- as two flat arrays of numbers. No file, no modelling tool, no GPU.
--
--   local MeshGen = require("modules.3d.meshgen")
--   local g = MeshGen.new()
--   g:color(0.8, 0.3, 0.2)
--   g:box(-0.5, 0, -0.5, 0.5, 1, 0.5)                       -- min corner, max corner
--   g:cylinder(2, 0, 0, 0.4, 1.5, { segments = 12 })        -- base centre, radius, height
--   g:sphere(0, 2, 0, 0.5)
--   g:quad(ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz)  -- counter-clockwise from the front
--   g:convex(planes)                                        -- any solid a `collide3d` brush describes
--   g:append(other, matrix)                                 -- another builder, placed with a mat4
--
--   g.vertices   -- 12 numbers per vertex: x, y, z,  nx, ny, nz,  u, v,  r, g, b, a
--   g.indices    -- three per triangle, counting vertices from 1
--   g.count      -- how many vertices
--
-- `modules.3d.mesh3d` turns that into a LÖVE Mesh; a spec can read it as it is.
--
-- Conventions (`modules.3d.math3d`): Y up, metres, triangles wound counter-clockwise
-- seen from outside. Texture coordinates on boxes, planes and convex solids are laid out
-- in world space, `tile` repeats per metre (default 1), so a texture keeps its scale
-- whatever the size of the shape; pass `uv = "face"` for 0..1 across each face instead.
--
-- Boundaries: pure Lua, no LÖVE. A builder is plain data plus methods; it is the same in
-- the game, in a spec and on a worker thread (`modules.core.jobs`), which is where large
-- meshes should be built.
local math3d = require("modules.3d.math3d")

local MeshGen = {}
MeshGen.__index = MeshGen

MeshGen.STRIDE = 12
local STRIDE = MeshGen.STRIDE
local sqrt, sin, cos, pi, huge, atan2, abs = math.sqrt, math.sin, math.cos, math.pi, math.huge, math.atan2, math.abs

function MeshGen.new()
  return setmetatable({ vertices = {}, indices = {}, count = 0, r = 1, g = 1, b = 1, a = 1 }, MeshGen)
end

--- Start again with nothing, keeping the tables.
function MeshGen:clear()
  local vertices, indices = self.vertices, self.indices
  for index = #vertices, 1, -1 do vertices[index] = nil end
  for index = #indices, 1, -1 do indices[index] = nil end
  self.count = 0
  return self
end

--- The colour given to vertices added from now on.
function MeshGen:color(r, g, b, a)
  self.r, self.g, self.b, self.a = r, g, b, a or 1
  return self
end

--- Add one vertex; returns its index (from 1).
function MeshGen:vertex(x, y, z, nx, ny, nz, u, v)
  local vertices, n = self.vertices, self.count * STRIDE
  vertices[n + 1], vertices[n + 2], vertices[n + 3] = x, y, z
  vertices[n + 4], vertices[n + 5], vertices[n + 6] = nx or 0, ny or 1, nz or 0
  vertices[n + 7], vertices[n + 8] = u or 0, v or 0
  vertices[n + 9], vertices[n + 10], vertices[n + 11], vertices[n + 12] = self.r, self.g, self.b, self.a
  self.count = self.count + 1
  return self.count
end

--- Add a triangle from three vertex indices, counter-clockwise from the front.
function MeshGen:triangle(a, b, c)
  local indices, n = self.indices, #self.indices
  indices[n + 1], indices[n + 2], indices[n + 3] = a, b, c
  return self
end

--- How many triangles it holds.
function MeshGen:triangles() return #self.indices / 3 end

--- A flat four-sided face: corners a, b, c, d counter-clockwise seen from the front. The
--- normal comes from the winding. Texture coordinates default to the whole texture with
--- `a` at the bottom left; pass eight numbers (u, v for each corner) to set them.
function MeshGen:quad(ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz, ua, va, ub, vb, uc, vc, ud, vd)
  local ex, ey, ez, fx, fy, fz = bx - ax, by - ay, bz - az, dx - ax, dy - ay, dz - az
  local nx, ny, nz = math3d.vec3.normalize(ey * fz - ez * fy, ez * fx - ex * fz, ex * fy - ey * fx)
  if not ua then ua, va, ub, vb, uc, vc, ud, vd = 0, 1, 1, 1, 1, 0, 0, 0 end
  local a = self:vertex(ax, ay, az, nx, ny, nz, ua, va)
  local b = self:vertex(bx, by, bz, nx, ny, nz, ub, vb)
  local c = self:vertex(cx, cy, cz, nx, ny, nz, uc, vc)
  local d = self:vertex(dx, dy, dz, nx, ny, nz, ud, vd)
  self:triangle(a, b, c)
  self:triangle(a, c, d)
  return self
end

--- An axis-aligned box from its min and max corners. opts: `tile` (texture repeats per
--- metre, default 1), `uv = "face"` (0..1 on each face), `skip` = a set of faces to leave
--- out: { ["+y"] = true, ["-y"] = true, ... } (a crate on the floor needs no bottom).
function MeshGen:box(x0, y0, z0, x1, y1, z1, opts)
  opts = opts or {}
  local tile, face, skip = opts.tile or 1, opts.uv == "face", opts.skip or {}
  local function side(name, ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz, ua, va, ub, vb, uc, vc, ud, vd)
    if skip[name] then return end
    if face then self:quad(ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz)
    else self:quad(ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz, ua * tile, va * tile, ub * tile, vb * tile, uc * tile, vc * tile, ud * tile, vd * tile) end
  end
  side("+z", x0, y0, z1, x1, y0, z1, x1, y1, z1, x0, y1, z1, x0, -y0, x1, -y0, x1, -y1, x0, -y1)
  side("-z", x1, y0, z0, x0, y0, z0, x0, y1, z0, x1, y1, z0, -x1, -y0, -x0, -y0, -x0, -y1, -x1, -y1)
  side("+x", x1, y0, z1, x1, y0, z0, x1, y1, z0, x1, y1, z1, -z1, -y0, -z0, -y0, -z0, -y1, -z1, -y1)
  side("-x", x0, y0, z0, x0, y0, z1, x0, y1, z1, x0, y1, z0, z0, -y0, z1, -y0, z1, -y1, z0, -y1)
  side("+y", x0, y1, z1, x1, y1, z1, x1, y1, z0, x0, y1, z0, x0, z1, x1, z1, x1, z0, x0, z0)
  side("-y", x0, y0, z0, x1, y0, z0, x1, y0, z1, x0, y0, z1, x0, -z0, x1, -z0, x1, -z1, x0, -z1)
  return self
end

--- A flat rectangle facing up at height y, optionally cut into a grid (opts.segments_x,
--- opts.segments_z) so that per-vertex effects have vertices to work with.
function MeshGen:plane(x0, z0, x1, z1, y, opts)
  opts = opts or {}
  local sx, sz, tile = opts.segments_x or 1, opts.segments_z or 1, opts.tile or 1
  local base = self.count
  for j = 0, sz do
    for i = 0, sx do
      local x, z = x0 + (x1 - x0) * i / sx, z0 + (z1 - z0) * j / sz
      self:vertex(x, y, z, 0, 1, 0, x * tile, z * tile)
    end
  end
  for j = 0, sz - 1 do
    for i = 0, sx - 1 do
      local a = base + j * (sx + 1) + i + 1
      local b, c, d = a + 1, a + sx + 2, a + sx + 1
      self:triangle(a, d, c)
      self:triangle(a, c, b)
    end
  end
  return self
end

--- An upright cylinder: the centre of its base, a radius and a height. opts: `segments`
--- (default 16), `radius_top` (a cone when 0, a tapered post otherwise), `caps = false`.
function MeshGen:cylinder(cx, cy, cz, radius, height, opts)
  opts = opts or {}
  local segments, top, caps = opts.segments or 16, opts.radius_top or radius, opts.caps ~= false
  local slope = (radius - top) / height                    -- how far the side leans in
  local length = sqrt(1 + slope * slope)
  local base = self.count
  for i = 0, segments do
    local angle = i / segments * 2 * pi
    local c, s = cos(angle), sin(angle)
    self:vertex(cx + c * radius, cy, cz + s * radius, c / length, slope / length, s / length, i / segments, 1)
    self:vertex(cx + c * top, cy + height, cz + s * top, c / length, slope / length, s / length, i / segments, 0)
  end
  for i = 0, segments - 1 do
    local a = base + i * 2 + 1                               -- bottom, top, next bottom, next top
    self:triangle(a, a + 1, a + 3)
    self:triangle(a, a + 3, a + 2)
  end
  if caps then
    local function cap(y, r, ny)
      if r <= 0 then return end
      local centre = self:vertex(cx, y, cz, 0, ny, 0, 0.5, 0.5)
      local first = self.count
      for i = 0, segments do
        local angle = i / segments * 2 * pi
        self:vertex(cx + cos(angle) * r, y, cz + sin(angle) * r, 0, ny, 0, 0.5 + cos(angle) * 0.5, 0.5 + sin(angle) * 0.5)
      end
      for i = 1, segments do
        if ny > 0 then self:triangle(centre, first + i + 1, first + i) else self:triangle(centre, first + i, first + i + 1) end
      end
    end
    cap(cy + height, top, 1)
    cap(cy, radius, -1)
  end
  return self
end

--- A sphere: centre and radius. opts: `segments` around (default 16), `rings` top to
--- bottom (default 12). Normals are smooth.
function MeshGen:sphere(cx, cy, cz, radius, opts)
  opts = opts or {}
  local segments, rings = opts.segments or 16, opts.rings or 12
  local base = self.count
  for ring = 0, rings do
    local polar = ring / rings * pi
    local y, r = cos(polar), sin(polar)
    for i = 0, segments do
      local angle = i / segments * 2 * pi
      local nx, nz = cos(angle) * r, sin(angle) * r
      self:vertex(cx + nx * radius, cy + y * radius, cz + nz * radius, nx, y, nz, i / segments, ring / rings)
    end
  end
  for ring = 0, rings - 1 do
    for i = 0, segments - 1 do
      local a = base + ring * (segments + 1) + i + 1
      local b, c, d = a + 1, a + segments + 2, a + segments + 1
      if ring > 0 then self:triangle(a, b, c) end
      if ring < rings - 1 then self:triangle(a, c, d) end
    end
  end
  return self
end

--- A tube along a path: a rope, a pipe, a vine. `points` is a flat list x, y, z, ... of at
--- least two places; `radius` its thickness. opts.sides (default 6), opts.tile.
function MeshGen:tube(points, radius, opts)
  opts = opts or {}
  local sides, tile = opts.sides or 6, opts.tile or 1
  local count = #points / 3
  if count < 2 then return self end
  local base, along = self.count, 0
  local ux, uy, uz                                          -- a direction across the tube, carried from ring to ring
  for index = 1, count do
    local n = (index - 1) * 3
    local x, y, z = points[n + 1], points[n + 2], points[n + 3]
    -- the way the path runs here: from the point before to the point after
    local a, b = (index > 1 and n - 3 or n), (index < count and n + 3 or n)
    local dx, dy, dz = math3d.vec3.normalize(points[b + 1] - points[a + 1], points[b + 2] - points[a + 2], points[b + 3] - points[a + 3])
    if dx == 0 and dy == 0 and dz == 0 then dy = 1 end
    if not ux then
      if abs(dy) > 0.9 then ux, uy, uz = 1, 0, 0 else ux, uy, uz = 0, 1, 0 end
    end
    -- keep the across direction square to the path without letting it spin
    local into = ux * dx + uy * dy + uz * dz
    ux, uy, uz = math3d.vec3.normalize(ux - dx * into, uy - dy * into, uz - dz * into)
    if ux == 0 and uy == 0 and uz == 0 then ux, uy, uz = math3d.vec3.normalize(dy, -dx, 0) end
    local vx, vy, vz = dy * uz - dz * uy, dz * ux - dx * uz, dx * uy - dy * ux
    if index > 1 then
      along = along + math3d.vec3.distance(x, y, z, points[n - 2], points[n - 1], points[n])
    end
    for side = 0, sides do
      local angle = side / sides * 2 * pi
      local c, s = cos(angle), sin(angle)
      local nx, ny, nz = ux * c + vx * s, uy * c + vy * s, uz * c + vz * s
      self:vertex(x + nx * radius, y + ny * radius, z + nz * radius, nx, ny, nz, side / sides, along * tile)
    end
  end
  for index = 0, count - 2 do
    for side = 0, sides - 1 do
      local a = base + index * (sides + 1) + side + 1
      local b, c, d = a + 1, a + sides + 2, a + sides + 1
      self:triangle(a, b, c)
      self:triangle(a, c, d)
    end
  end
  return self
end

--- Any convex solid, from the planes that bound it: a flat list of nx, ny, nz, d with
--- normals pointing outwards, exactly what `collide3d`'s `add_brush` takes. One definition
--- then gives both the shape you see and the shape you bump into. opts.tile as for a box.
function MeshGen:convex(planes, opts)
  opts = opts or {}
  local tile = opts.tile or 1
  local n = #planes / 4
  for face = 0, n - 1 do
    local nx, ny, nz, nd = planes[face * 4 + 1], planes[face * 4 + 2], planes[face * 4 + 3], planes[face * 4 + 4]
    -- every corner of the solid that lies on this face
    local points = {}
    for b = 0, n - 1 do
      for c = b + 1, n - 1 do
        if b ~= face and c ~= face then
          local x, y, z = math3d.plane_point(nx, ny, nz, nd,
            planes[b * 4 + 1], planes[b * 4 + 2], planes[b * 4 + 3], planes[b * 4 + 4],
            planes[c * 4 + 1], planes[c * 4 + 2], planes[c * 4 + 3], planes[c * 4 + 4])
          if x then
            local inside = true
            for p = 0, n - 1 do
              if planes[p * 4 + 1] * x + planes[p * 4 + 2] * y + planes[p * 4 + 3] * z > planes[p * 4 + 4] + 1e-6 then inside = false break end
            end
            if inside then
              local fresh = true
              for _, other in ipairs(points) do
                if abs(other[1] - x) + abs(other[2] - y) + abs(other[3] - z) < 1e-6 then fresh = false break end
              end
              if fresh then points[#points + 1] = { x, y, z } end
            end
          end
        end
      end
    end
    if #points >= 3 then
      -- two axes in the face, with u x v = n, to sort the corners around and to texture by
      local hx, hy, hz = 0, 1, 0
      if abs(ny) > 0.9 then hx, hy, hz = 0, 0, -1 end
      local ux, uy, uz = math3d.vec3.normalize(hy * nz - hz * ny, hz * nx - hx * nz, hx * ny - hy * nx)
      local vx, vy, vz = ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
      local mx, my, mz = 0, 0, 0
      for _, point in ipairs(points) do mx, my, mz = mx + point[1], my + point[2], mz + point[3] end
      mx, my, mz = mx / #points, my / #points, mz / #points
      for _, point in ipairs(points) do
        local px, py, pz = point[1] - mx, point[2] - my, point[3] - mz
        point[4] = atan2(px * vx + py * vy + pz * vz, px * ux + py * uy + pz * uz)
      end
      table.sort(points, function(a, b) return a[4] < b[4] end)
      local first = self.count + 1
      for _, point in ipairs(points) do
        local x, y, z = point[1], point[2], point[3]
        self:vertex(x, y, z, nx, ny, nz, (x * ux + y * uy + z * uz) * tile, -(x * vx + y * vy + z * vz) * tile)
      end
      for index = 2, #points - 1 do self:triangle(first, first + index - 1, first + index) end
    end
  end
  return self
end

--- Move every vertex through a mat4 (`math3d.mat4`). Normals are turned with it; the
--- matrix should not squash (rotation, translation and an even scale).
function MeshGen:transform(matrix)
  local vertices, mat4 = self.vertices, math3d.mat4
  for n = 0, (self.count - 1) * STRIDE, STRIDE do
    vertices[n + 1], vertices[n + 2], vertices[n + 3] = mat4.transform_point(matrix, vertices[n + 1], vertices[n + 2], vertices[n + 3])
    vertices[n + 4], vertices[n + 5], vertices[n + 6] = math3d.vec3.normalize(mat4.transform_direction(matrix, vertices[n + 4], vertices[n + 5], vertices[n + 6]))
  end
  return self
end

--- Add everything in another builder, optionally placed with a mat4. The other builder is
--- left as it was.
function MeshGen:append(other, matrix)
  local vertices, source, mat4 = self.vertices, other.vertices, math3d.mat4
  local base, n = self.count, self.count * STRIDE
  for index = 1, other.count * STRIDE do vertices[n + index] = source[index] end
  if matrix then
    for at = n, n + (other.count - 1) * STRIDE, STRIDE do
      vertices[at + 1], vertices[at + 2], vertices[at + 3] = mat4.transform_point(matrix, vertices[at + 1], vertices[at + 2], vertices[at + 3])
      vertices[at + 4], vertices[at + 5], vertices[at + 6] = math3d.vec3.normalize(mat4.transform_direction(matrix, vertices[at + 4], vertices[at + 5], vertices[at + 6]))
    end
  end
  self.count = self.count + other.count
  local indices, from = self.indices, other.indices
  local m = #indices
  for index = 1, #from do indices[m + index] = from[index] + base end
  return self
end

--- A coarser copy: vertices that fall in the same cube of side `cell` become one (their
--- average), and triangles that collapse are dropped. It is quick, needs no knowledge of
--- the shape, and works on anything: a model, a voxel chunk, a level. It is how a mesh far
--- away is made cheap (`modules.3d.render3d` does this for you with `lod`). The larger
--- the cell, the fewer triangles and the rougher the outline.
function MeshGen:simplified(cell)
  local out = MeshGen.new()
  local source, floor = self.vertices, math.floor
  local cluster_of, sums, count_of = {}, {}, {}
  local remap = {}
  for index = 1, self.count do
    local n = (index - 1) * STRIDE
    local key = floor(source[n + 1] / cell) .. "," .. floor(source[n + 2] / cell) .. "," .. floor(source[n + 3] / cell)
    local cluster = cluster_of[key]
    if not cluster then
      cluster = #sums + 1
      cluster_of[key] = cluster
      sums[cluster] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
      count_of[cluster] = 0
    end
    local sum = sums[cluster]
    for field = 1, STRIDE do sum[field] = sum[field] + source[n + field] end
    count_of[cluster] = count_of[cluster] + 1
    remap[index] = cluster
  end
  for cluster = 1, #sums do
    local sum, count = sums[cluster], count_of[cluster]
    local nx, ny, nz = math3d.vec3.normalize(sum[4], sum[5], sum[6])
    if nx == 0 and ny == 0 and nz == 0 then ny = 1 end
    out:color(sum[9] / count, sum[10] / count, sum[11] / count, sum[12] / count)
    out:vertex(sum[1] / count, sum[2] / count, sum[3] / count, nx, ny, nz, sum[7] / count, sum[8] / count)
  end
  local indices = self.indices
  for index = 1, #indices, 3 do
    local a, b, c = remap[indices[index]], remap[indices[index + 1]], remap[indices[index + 2]]
    if a ~= b and b ~= c and a ~= c then out:triangle(a, b, c) end
  end
  return out
end

--- The box around everything: min x, y, z then max x, y, z. nil when empty.
function MeshGen:bounds()
  if self.count == 0 then return nil end
  local vertices = self.vertices
  local x0, y0, z0, x1, y1, z1 = huge, huge, huge, -huge, -huge, -huge
  for n = 0, (self.count - 1) * STRIDE, STRIDE do
    local x, y, z = vertices[n + 1], vertices[n + 2], vertices[n + 3]
    if x < x0 then x0 = x end; if x > x1 then x1 = x end
    if y < y0 then y0 = y end; if y > y1 then y1 = y end
    if z < z0 then z0 = z end; if z > z1 then z1 = z end
  end
  return x0, y0, z0, x1, y1, z1
end

--- The position of a vertex: x, y, z.
function MeshGen:position(index)
  local n = (index - 1) * STRIDE
  return self.vertices[n + 1], self.vertices[n + 2], self.vertices[n + 3]
end

return MeshGen
