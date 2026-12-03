-- voxelmesh: the smooth surface of a voxel field, as geometry.
--
-- Turns one chunk of a `modules.3d.voxel` field into triangles (the "surface nets"
-- method: one vertex inside every grid cell the surface passes through, placed where the
-- surface actually crosses, joined into quads). The result is a `modules.3d.meshgen`
-- builder: plain arrays, so a spec can read it and a worker thread can make it.
--
--   local VoxelMesh = require("modules.3d.voxelmesh")
--   for _, chunk in ipairs(field:all_chunks()) do
--     local geometry = VoxelMesh.build(field, chunk.x, chunk.y, chunk.z, { palette = palette })
--     renderer:set_mesh(VoxelMesh.id("ground", chunk), geometry, { usage = "dynamic" })
--   end
--   -- after digging: only what changed
--   for _, chunk in ipairs(field:take_dirty()) do ... the same two lines ... end
--
-- `opts.palette[material] = { r, g, b }` colours each vertex by the material of the ground
-- it sits on, darkened where ground crowds round it (ambient occlusion, worked out from the
-- field itself and baked into the colour: it costs nothing to draw); `opts.tile` scales the texture coordinates, which are laid flat (x, z). The
-- normals are smooth, from the field itself.
--
-- Neighbouring chunks meet without gaps: each chunk also works out the vertices of the one
-- layer of cells before it, and edits mark the neighbours they touch as changed.
--
-- Meshing a chunk costs around a millisecond, and filling one from its generator the first
-- time a few. That is fine for the few chunks an edit touches; a whole landscape belongs on
-- workers (`modules.core.jobs`).
--
-- Boundaries: pure Lua, no LÖVE, deterministic.
local MeshGen = require("modules.3d.meshgen")

local VoxelMesh = {}

local sqrt = math.sqrt

--- A stable name for a chunk's mesh: "ground:2,0,1".
function VoxelMesh.id(prefix, chunk)
  return prefix .. ":" .. chunk.x .. "," .. chunk.y .. "," .. chunk.z
end

-- The 12 edges of a cell as pairs of corner numbers; corner c is at (c % 2, floor(c / 2) % 2, floor(c / 4)).
local EDGES = { 0, 1, 2, 3, 4, 5, 6, 7, 0, 2, 1, 3, 4, 6, 5, 7, 0, 4, 1, 5, 2, 6, 3, 7 }

--- Geometry for chunk (cx, cy, cz) of a field. opts.palette, opts.tile (default 0.5),
--- opts.into (a builder to clear and reuse), opts.seal (default true: the surface is drawn
--- right up to the faces of the field's box, so it joins polygon ground beyond them),
--- opts.ao (how dark a fully crowded point gets, 0..1, default 0.65; false for none). An empty builder when no surface passes
--- through the chunk.
function VoxelMesh.build(field, cx, cy, cz, opts)
  opts = opts or {}
  local g = opts.into and opts.into:clear() or MeshGen.new()
  local palette, tile = opts.palette or {}, opts.tile or 0.5
  local seal = opts.seal ~= false and field.bounded ~= false
  local ao = opts.ao == false and 0 or (type(opts.ao) == "number" and opts.ao or 0.65)
  local ao_near, ao_far = field.size * 1.5, field.size * 4
  local n, size = field.chunk, field.size
  local bx, by, bz = cx * n - 1, cy * n - 1, cz * n - 1            -- the grid point at block (0, 0, 0)
  local side = n + 2                                               -- grid points per side of the block
  -- the densities and materials this chunk needs, fetched once
  local D, M = {}, {}
  local any_in, any_out = false, false
  for c = 0, side - 1 do
    for b = 0, side - 1 do
      for a = 0, side - 1 do
        local density, material = field:get(bx + a, by + b, bz + c)
        local index = (c * side + b) * side + a + 1
        D[index], M[index] = density, material
        if density > 0 then any_in = true else any_out = true end
      end
    end
  end
  if not (any_in and any_out) then return g end

  -- one vertex in every cell the surface crosses
  local cells = side - 1
  local vertex_of = {}
  local corner = {}
  for c = 0, cells - 1 do
    for b = 0, cells - 1 do
      for a = 0, cells - 1 do
        local base = (c * side + b) * side + a + 1
        corner[0], corner[1] = D[base], D[base + 1]
        corner[2], corner[3] = D[base + side], D[base + side + 1]
        corner[4], corner[5] = D[base + side * side], D[base + side * side + 1]
        corner[6], corner[7] = D[base + side * side + side], D[base + side * side + side + 1]
        local inside = 0
        for index = 0, 7 do if corner[index] > 0 then inside = inside + 1 end end
        -- only cells of the field itself: beyond its box there is nothing to draw
        local gi, gj, gk = bx + a, by + b, bz + c
        local real = not field.bounded or (gi >= 0 and gj >= 0 and gk >= 0 and gi < field.nx and gj < field.ny and gk < field.nz)
        if real and inside > 0 and inside < 8 then
          local px, py, pz, crossings = 0, 0, 0, 0
          for edge = 1, 24, 2 do
            local c0, c1 = EDGES[edge], EDGES[edge + 1]
            local d0, d1 = corner[c0], corner[c1]
            if (d0 > 0) ~= (d1 > 0) then
              local t = d0 / (d0 - d1)
              local x0, y0, z0 = c0 % 2, math.floor(c0 / 2) % 2, math.floor(c0 / 4)
              local x1, y1, z1 = c1 % 2, math.floor(c1 / 2) % 2, math.floor(c1 / 4)
              px, py, pz = px + x0 + (x1 - x0) * t, py + y0 + (y1 - y0) * t, pz + z0 + (z1 - z0) * t
              crossings = crossings + 1
            end
          end
          px, py, pz = px / crossings, py / crossings, pz / crossings
          if seal then
            -- At the field's faces the surface is drawn right up to the face, so it meets
            -- whatever polygon ground lies beyond it instead of stopping half a cell short.
            -- The vertex goes where the surface crosses the face itself: the crossings on
            -- the cell's edges that lie in that face.
            local fx = gi == 0 and 0 or (gi == field.nx - 1 and 1 or nil)
            local fy = gj == 0 and 0 or (gj == field.ny - 1 and 1 or nil)
            local fz = gk == 0 and 0 or (gk == field.nz - 1 and 1 or nil)
            if fx or fy or fz then
              local sx, sy, sz, found = 0, 0, 0, 0
              for edge = 1, 24, 2 do
                local c0, c1 = EDGES[edge], EDGES[edge + 1]
                local d0, d1 = corner[c0], corner[c1]
                local x0, y0, z0 = c0 % 2, math.floor(c0 / 2) % 2, math.floor(c0 / 4)
                local x1, y1, z1 = c1 % 2, math.floor(c1 / 2) % 2, math.floor(c1 / 4)
                local on_face = (not fx or (x0 == fx and x1 == fx)) and (not fy or (y0 == fy and y1 == fy)) and (not fz or (z0 == fz and z1 == fz))
                if on_face and (d0 > 0) ~= (d1 > 0) then
                  local t = d0 / (d0 - d1)
                  sx, sy, sz, found = sx + x0 + (x1 - x0) * t, sy + y0 + (y1 - y0) * t, sz + z0 + (z1 - z0) * t, found + 1
                end
              end
              -- (a cell the surface leaves before reaching the face keeps its own vertex)
              if found > 0 then px, py, pz = sx / found, sy / found, sz / found end
            end
          end
          -- the slope of the field across the cell: the surface faces down it
          local gx = (corner[1] - corner[0] + corner[3] - corner[2] + corner[5] - corner[4] + corner[7] - corner[6])
          local gy = (corner[2] - corner[0] + corner[3] - corner[1] + corner[6] - corner[4] + corner[7] - corner[5])
          local gz = (corner[4] - corner[0] + corner[5] - corner[1] + corner[6] - corner[2] + corner[7] - corner[3])
          local length = sqrt(gx * gx + gy * gy + gz * gz)
          if length < 1e-9 then gx, gy, gz, length = 0, -1, 0, 1 end
          -- the material of the ground here: the most solid corner's
          local deepest, material = -math.huge, 1
          for index = 0, 7 do
            if corner[index] > deepest then
              deepest = corner[index]
              material = M[base + (index % 2) + (math.floor(index / 2) % 2) * side + math.floor(index / 4) * side * side]
            end
          end
          local color = palette[material]
          local x, y, z = field.ox + (bx + a + px) * size, field.oy + (by + b + py) * size, field.oz + (bz + c + pz) * size
          local nx, ny, nz = -gx / length, -gy / length, -gz / length
          -- Ambient occlusion from the field itself: how much ground crowds the space in
          -- front of this point. Open ground stays bright; creases, pits and cave corners
          -- darken, which is most of what makes a cave read as a cave.
          local shade = 1
          if ao > 0 then
            local near, far = field:density(x + nx * ao_near, y + ny * ao_near, z + nz * ao_near), field:density(x + nx * ao_far, y + ny * ao_far, z + nz * ao_far)
            local crowd = ((near + ao_near) / ao_near + (far + ao_far) / ao_far) * 0.5
            if crowd < 0 then crowd = 0 elseif crowd > 1 then crowd = 1 end
            shade = 1 - ao * crowd
          end
          if color then g:color(color[1] * shade, color[2] * shade, color[3] * shade, 1) else g:color(shade, shade, shade, 1) end
          vertex_of[(c * cells + b) * cells + a] = g:vertex(x, y, z, nx, ny, nz, x * tile, z * tile)
        end
      end
    end
  end

  -- a quad across every grid edge the surface cuts, joining the four cells around it
  local function quad(v1, v2, v3, v4, flip)
    if not (v1 and v2 and v3 and v4) then return end
    if flip then g:triangle(v1, v3, v2); g:triangle(v1, v4, v3)
    else g:triangle(v1, v2, v3); g:triangle(v1, v3, v4) end
  end
  local function cell(a, b, c) return vertex_of[(c * cells + b) * cells + a] end
  for c = 1, n do
    for b = 1, n do
      for a = 1, n do
        local here = D[(c * side + b) * side + a + 1]
        local solid = here > 0
        local along_x, along_y, along_z = D[(c * side + b) * side + a + 2], D[(c * side + b + 1) * side + a + 1], D[((c + 1) * side + b) * side + a + 1]
        if solid ~= (along_x > 0) then quad(cell(a, b - 1, c - 1), cell(a, b, c - 1), cell(a, b, c), cell(a, b - 1, c), not solid) end
        if solid ~= (along_y > 0) then quad(cell(a - 1, b, c - 1), cell(a - 1, b, c), cell(a, b, c), cell(a, b, c - 1), not solid) end
        if solid ~= (along_z > 0) then quad(cell(a - 1, b - 1, c), cell(a, b - 1, c), cell(a, b, c), cell(a - 1, b, c), not solid) end
      end
    end
  end
  return g
end

return VoxelMesh
