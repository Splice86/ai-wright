-- mesh3d: turn a `modules.3d.meshgen` builder into a LÖVE Mesh.
--
--   local Mesh3D = require("modules.3d.mesh3d")
--   local mesh = Mesh3D.new(geometry)                       -- a static Mesh; nil for an empty builder
--   local mesh = Mesh3D.new(geometry, { usage = "dynamic" })  -- one you will rebuild (terrain being dug)
--
--   -- with your own shader
--   love.graphics.setShader(shader)
--   love.graphics.draw(mesh)
--
-- `modules.3d.render3d` does this for you (`renderer:set_mesh(id, geometry)`); use this
-- module directly only when you draw with a shader of your own.
--
-- The vertex layout is `Mesh3D.FORMAT`: position, normal, texture coordinate, colour, in
-- the attributes VertexPosition, VertexNormal, VertexTexCoord, VertexColor.
--
--   -- a skinned mesh: four bones and four weights a vertex (flat lists), `Mesh3D.SKINNED_FORMAT`
--   local mesh = Mesh3D.new(geometry, { joints = joints, weights = weights })
--
--   -- from vertex data packed on a worker thread (modules.3d.meshjobs)
--   local data, index_data, index_type, count = Mesh3D.pack(geometry)     -- needs no window
--   local mesh = Mesh3D.from_packed(job.result)                           -- on the main thread
--
-- Where the JIT is running, vertices are written straight into a block of memory through
-- LuaJIT's FFI, which is many times faster than building a Lua table of rows. Without the
-- JIT the table is the faster of the two, and is used.
--
-- Boundaries: an adapter. `Mesh3D.pack` needs only `love.data` (so it runs headless and on
-- a worker thread); `Mesh3D.new` needs `love.graphics` and the main thread.
local Mesh3D = {}

Mesh3D.FORMAT = {
  { "VertexPosition", "float", 3 },
  { "VertexNormal", "float", 3 },
  { "VertexTexCoord", "float", 2 },
  { "VertexColor", "byte", 4 },
}
Mesh3D.BYTES = 36

--- The layout of a skinned mesh: the same, and for each vertex the four bones that move it
--- and how much each does.
Mesh3D.SKINNED_FORMAT = {
  { "VertexPosition", "float", 3 }, { "VertexNormal", "float", 3 }, { "VertexTexCoord", "float", 2 }, { "VertexColor", "byte", 4 },
  { "VertexJoints", "float", 4 }, { "VertexWeights", "float", 4 },
}

local has_ffi, ffi = pcall(require, "ffi")
if has_ffi then
  pcall(ffi.cdef, "typedef struct { float x, y, z, nx, ny, nz, u, v; uint8_t r, g, b, a; } ai_wright_vertex3d;")
end

local function fast()
  return has_ffi and jit ~= nil and jit.status() and love ~= nil and love.data ~= nil
end

local function byte(value)
  value = value * 255 + 0.5
  if value < 0 then return 0 elseif value > 255 then return 255 end
  return value - value % 1
end

--- The builder's vertices and indices as two blocks of bytes: vertex Data, index Data,
--- index type ("uint16" | "uint32"), vertex count, index count. Returns nil when the JIT
--- (or FFI) is not available: then `Mesh3D.new` uses tables instead.
function Mesh3D.pack(geometry)
  if not fast() or geometry.count == 0 then return nil end
  local count, source = geometry.count, geometry.vertices
  local data = love.data.newByteData(count * Mesh3D.BYTES)
  local p = ffi.cast("ai_wright_vertex3d*", data:getFFIPointer())
  for index = 0, count - 1 do
    local n, q = index * 12, p[index]
    q.x, q.y, q.z = source[n + 1], source[n + 2], source[n + 3]
    q.nx, q.ny, q.nz = source[n + 4], source[n + 5], source[n + 6]
    q.u, q.v = source[n + 7], source[n + 8]
    q.r, q.g, q.b, q.a = byte(source[n + 9]), byte(source[n + 10]), byte(source[n + 11]), byte(source[n + 12])
  end
  local indices = geometry.indices
  local total = #indices
  local wide = count > 65535
  local index_data = love.data.newByteData(math.max(1, total) * (wide and 4 or 2))
  local ip = ffi.cast(wide and "uint32_t*" or "uint16_t*", index_data:getFFIPointer())
  for index = 1, total do ip[index - 1] = indices[index] - 1 end
  return data, index_data, wide and "uint32" or "uint16", count, total
end

--- A LÖVE Mesh from a builder. opts.joints and opts.weights (flat lists, four numbers a
--- vertex) make it a skinned mesh. opts.usage ("static" | "dynamic" | "stream", default
--- "static"), opts.graphics (default `love.graphics`). Returns nil for an empty builder.
function Mesh3D.new(geometry, opts)
  opts = opts or {}
  local graphics = opts.graphics or love.graphics
  if geometry.count == 0 or #geometry.indices == 0 then return nil end
  if opts.joints and opts.weights then
    -- a skinned mesh: built from rows (it is made once, when the model loads)
    local rows, source, joints, weights = {}, geometry.vertices, opts.joints, opts.weights
    for index = 0, geometry.count - 1 do
      local n, k = index * 12, index * 4
      rows[index + 1] = { source[n + 1], source[n + 2], source[n + 3], source[n + 4], source[n + 5], source[n + 6],
        source[n + 7], source[n + 8], source[n + 9], source[n + 10], source[n + 11], source[n + 12],
        joints[k + 1] or 0, joints[k + 2] or 0, joints[k + 3] or 0, joints[k + 4] or 0,
        weights[k + 1] or 1, weights[k + 2] or 0, weights[k + 3] or 0, weights[k + 4] or 0 }
    end
    local skinned = graphics.newMesh(Mesh3D.SKINNED_FORMAT, rows, "triangles", opts.usage or "static")
    skinned:setVertexMap(geometry.indices)
    return skinned
  end
  local data, index_data, index_type, count = Mesh3D.pack(geometry)
  local mesh
  if data then
    mesh = graphics.newMesh(Mesh3D.FORMAT, count, "triangles", opts.usage or "static")
    mesh:setVertices(data)
    mesh:setVertexMap(index_data, index_type)
  else
    local rows, source = {}, geometry.vertices
    for index = 0, geometry.count - 1 do
      local n = index * 12
      rows[index + 1] = { source[n + 1], source[n + 2], source[n + 3], source[n + 4], source[n + 5], source[n + 6],
        source[n + 7], source[n + 8], source[n + 9], source[n + 10], source[n + 11], source[n + 12] }
    end
    mesh = graphics.newMesh(Mesh3D.FORMAT, rows, "triangles", opts.usage or "static")
    mesh:setVertexMap(geometry.indices)
  end
  return mesh
end

--- A LÖVE Mesh from what a mesh job returned (`modules.3d.meshjobs`): packed vertex
--- data made on a worker thread. nil when there was nothing to draw.
function Mesh3D.from_packed(result, opts)
  opts = opts or {}
  if not result or result.count == 0 then return nil end
  if result.geometry then return Mesh3D.new(result.geometry, opts) end
  local graphics = opts.graphics or love.graphics
  local mesh = graphics.newMesh(Mesh3D.FORMAT, result.count, "triangles", opts.usage or "static")
  mesh:setVertices(result.vertices)
  mesh:setVertexMap(result.indices, result.index_type)
  return mesh
end

return Mesh3D
