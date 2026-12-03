-- level3d: a 3D level from a text map. Walls, floors of different heights, stairs,
-- ceilings, open sky, spawn points and lights, drawn as rows of characters.
--
-- One data file gives three things that must agree: what you see (geometry, grouped by
-- material so each material is one draw), what you bump into (solids added to a
-- `collide3d` world), and where things start (spawns and lights). The way a Doom or
-- Wolfenstein level is put together, without an editor.
--
--   -- content/levels/yard.lua
--   return {
--     cell = 2,                   -- metres per map square
--     height = 3,                 -- ceiling height above the floor, unless a square says otherwise
--     roof = 0.3,                 -- how thick a ceiling is: it is a slab, with a top and edges
--     wall = "brick", floor = "stone", ceiling = "plaster",        -- default material names
--     legend = {
--       ["#"] = { solid = true },                                  -- "#" and "." are built in
--       ["W"] = { solid = true, wall = "metal" },
--       ["a"] = { floor_height = 0.3 }, ["b"] = { floor_height = 0.6 },   -- two steps of a stair
--       ["="] = { floor_height = 1.2, floor = "wood" },                    -- a platform
--       ["~"] = { ceiling = false },                               -- open to the sky
--       ["P"] = { spawn = "player", yaw = 0 },
--       ["g"] = { spawn = "grunt" },
--       ["*"] = { light = { color = { 1, 0.7, 0.4 }, radius = 7, height = 2.4 } },
--     },
--     rows = {                    -- north (-Z) at the top, +X to the right
--       "##########",
--       "#P..ab==g#",
--       "#..*.....#",
--       "##########",
--     },
--     solids = {                  -- extra pieces placed by coordinate
--       { box = { 3, 0, 3, 4, 1, 4 }, material = "crate" },
--       { planes = { ... }, material = "stone" },                  -- any convex solid: a ramp
--     },
--   }
--
--   local Level3D = require("modules.3d.level3d")
--   local level = Level3D.build(data, { world = world })   -- world: a modules.3d.collide3d
--
--   level.geometry["brick"]   -- a modules.3d.meshgen builder for each material
--   level.materials           -- the material names, sorted
--   level.spawns              -- { { kind = "player", x, y, z, yaw, cx, cz, ... }, ... } in map order
--   level.lights              -- { { x, y, z, r, g, b, radius }, ... }
--   level.width, level.depth, level.cell
--
--   local cx, cz = Level3D.cell_at(level, x, z)            -- world to map square (from 1)
--   local x, y, z = Level3D.center(level, cx, cz)          -- the middle of a square, on its floor
--   Level3D.floor_at(level, x, z)                          -- floor height there, nil inside a wall
--   Pathfind.find({ width = level.width, height = level.depth, cost = Level3D.walk_cost(level, 0.5), ... })
--
-- Map square (1, 1) is the top-left character and covers x 0..cell, z 0..cell; y is up. A
-- square's legend entry may set: `solid`, `wall` (the material of its sides when solid),
-- `floor` (a material, or false for no floor at all: a pit, or a square whose ground is
-- something else, such as voxel terrain), `ceiling` (a material, or false for open sky),
-- `floor_height`, `height`
-- (ceiling above its own floor), `lintel = true` (with a low `height`: the ceiling is solid
-- right up to the top of the level, as over a low doorway or a crawlway through a wall,
-- instead of a thin slab with a pit in the roof above it), `side` (the material of the riser where its floor is
-- higher than a neighbour's), `spawn` (a kind, with any other fields copied to the spawn),
-- `light`. The edge of the map is solid whatever is drawn there. Solid squares are closed
-- boxes as tall as the highest ceiling in the level; surround open areas with them, so
-- that shadows have something to be cast by.
--
-- A building standing in something larger (open land, another level):
--
--     origin = { 120, 14.5, -40 },   -- where the map's top-left corner is, and the height of floor 0
--     edge = false,                  -- beyond the map is outside, not rock
--     foundation = 0.6,              -- how far the outer walls go down below the lowest floor
--
-- With `edge = false` the outer faces of the border walls are drawn, an open square on the
-- border is a doorway to the outside, and nothing stops a body walking out of it. The
-- foundation lets it stand on ground that is not quite level. Everything the level gives
-- back (geometry, solids, spawns, lights, `center`, `floor_at`) is in world coordinates;
-- `solids` in the data are relative to the origin, like the map.
--
-- Pass `geometry = false` to skip the meshes (a server, a headless rules test) or leave
-- out `world` to skip collision.
--
-- Boundaries: pure Lua, no LÖVE. The result is plain data and builders; nothing here
-- draws or knows what a material looks like. Building is deterministic: the same data
-- gives the same vertices, the same solid ids and the same spawn order.
local MeshGen = require("modules.3d.meshgen")
local mat4 = require("modules.3d.math3d").mat4

local Level3D = {}

local floor, max, min = math.floor, math.max, math.min

local BUILT_IN = { ["#"] = { solid = true }, ["."] = {} }

local function fail(data, message)
  error("level" .. (data.name and (" '" .. tostring(data.name) .. "'") or "") .. ": " .. message, 0)
end

--- Build a level from data. opts.world (a collide3d world to add solids to), opts.geometry
--- (false to skip meshes), opts.tile (texture repeats per metre, default 0.5).
function Level3D.build(data, opts)
  opts = opts or {}
  if type(data) ~= "table" or type(data.rows) ~= "table" or #data.rows == 0 then
    error("Level3D.build needs a table with `rows`: a list of strings, one per row of the map", 2)
  end
  local cell, default_height = data.cell or 2, data.height or 3
  local roof = data.roof or 0.3                       -- how thick a ceiling is, seen from outside
  local tile = opts.tile or data.tile or 0.5
  local width, depth = #data.rows[1], #data.rows
  local legend = data.legend or {}
  local default_wall, default_floor, default_ceiling = data.wall or "wall", data.floor or "floor", data.ceiling
  if default_ceiling == nil then default_ceiling = "ceiling" end

  local origin = data.origin or { 0, 0, 0 }
  local ox, oy, oz = origin[1] or 0, origin[2] or 0, origin[3] or 0
  local open_edge = data.edge == false
  local foundation = open_edge and (data.foundation or 0.5) or 0

  local level = {
    name = data.name, cell = cell, width = width, depth = depth, height = default_height, origin = { ox, oy, oz },
    cells = {}, geometry = {}, materials = {}, spawns = {}, lights = {}, solids = 0,
  }

  -- 1. Read the map into cells.
  local lowest, highest = 0, default_height
  for cz, row in ipairs(data.rows) do
    if type(row) ~= "string" then fail(data, "row " .. cz .. " is not a string") end
    if #row ~= width then
      fail(data, "row " .. cz .. " is " .. #row .. " characters wide; row 1 is " .. width .. ". Every row must be the same width.")
    end
    for cx = 1, width do
      local char = row:sub(cx, cx)
      local entry = legend[char] or BUILT_IN[char]
      if not entry then
        fail(data, "row " .. cz .. ", column " .. cx .. ": '" .. char .. "' is not in the legend")
      end
      local base = entry.floor_height or 0
      local ceiling = entry.ceiling
      if ceiling == nil then ceiling = default_ceiling end
      local item = {
        solid = entry.solid == true,
        floor = base, top = base + (entry.height or default_height),
        floor_material = entry.floor == nil and default_floor or entry.floor, ceiling_material = ceiling,
        wall_material = entry.wall or default_wall, side_material = entry.side or entry.wall or default_wall,
        lintel = entry.lintel == true,
      }
      level.cells[(cz - 1) * width + cx] = item
      if not item.solid then
        lowest, highest = min(lowest, item.floor), max(highest, item.top + (ceiling and roof or 0))
        local x, z = (cx - 0.5) * cell, (cz - 0.5) * cell
        if entry.spawn then
          local spawn = { kind = entry.spawn, x = ox + x, y = oy + item.floor, z = oz + z, cx = cx, cz = cz }
          for key, value in pairs(entry) do
            if spawn[key] == nil and key ~= "spawn" and key ~= "light" and key ~= "solid" and key ~= "floor" and key ~= "ceiling"
              and key ~= "wall" and key ~= "side" and key ~= "floor_height" and key ~= "height" then
              spawn[key] = value
            end
          end
          level.spawns[#level.spawns + 1] = spawn
        end
        if entry.light then
          local light, color = entry.light, entry.light.color or { 1, 1, 1 }
          level.lights[#level.lights + 1] = {
            x = ox + x, y = oy + item.floor + (light.height or (item.top - item.floor) * 0.8), z = oz + z,
            r = color[1], g = color[2], b = color[3], radius = light.radius or 8,
          }
        end
      end
    end
  end
  -- the top of each square's ceiling: a slab `roof` thick, or solid right up to the top of
  -- the level over a low way through a wall (`lintel`)
  for _, item in pairs(level.cells) do
    if not item.solid then item.cap = (item.lintel and item.ceiling_material) and highest or item.top + roof end
  end
  level.floor_low, level.ceiling_high = oy + lowest, oy + highest
  level.min_x, level.min_y, level.min_z = ox, oy + lowest, oz
  level.max_x, level.max_y, level.max_z = ox + width * cell, oy + highest, oz + depth * cell

  -- Beyond the map: rock, unless the level says `edge = false`. Then it is the outside.
  local cells = level.cells
  local EDGE = { solid = true, wall_material = default_wall, side_material = default_wall }
  local OUTSIDE = { solid = false, outside = true }
  local function at(cx, cz)
    if cx < 1 or cz < 1 or cx > width or cz > depth then return open_edge and OUTSIDE or EDGE end
    return cells[(cz - 1) * width + cx]
  end

  -- 2. Geometry: for every open square a floor, a ceiling, and a wall wherever the
  -- neighbour is solid, has a higher floor, or has a lower ceiling.
  if opts.geometry ~= false then
    local function builder(material)
      local g = level.geometry[material]
      if not g then
        g = MeshGen.new()
        level.geometry[material] = g
        level.materials[#level.materials + 1] = material
      end
      return g
    end
    -- A wall from (ax, az) to (bx, bz) between heights y0 and y1, facing left of a->b.
    local function wall(material, ax, az, bx, bz, y0, y1)
      if y1 <= y0 then return end
      local ua, ub = ax * tile, bx * tile                 -- texture runs along the wall
      if ax == bx then ua, ub = az * tile, bz * tile end
      builder(material):quad(ax, y0, az, bx, y0, bz, bx, y1, bz, ax, y1, az,
        ua, -y0 * tile, ub, -y0 * tile, ub, -y1 * tile, ua, -y1 * tile)
    end
    for cz = 1, depth do
      for cx = 1, width do
        local here = at(cx, cz)
        if here.solid then
          -- A solid square is closed above and below. The top is what a view from above
          -- sees; both stop sunlight slipping past the edges of the walls beside it, which
          -- is what a shadow map does when a wall is only a sheet.
          local x0, x1, z0, z1 = (cx - 1) * cell, cx * cell, (cz - 1) * cell, cz * cell
          local g = builder(here.wall_material)
          g:quad(x0, highest, z1, x1, highest, z1, x1, highest, z0, x0, highest, z0,
            x0 * tile, z1 * tile, x1 * tile, z1 * tile, x1 * tile, z0 * tile, x0 * tile, z0 * tile)
          g:quad(x0, lowest, z0, x1, lowest, z0, x1, lowest, z1, x0, lowest, z1,
            x0 * tile, z0 * tile, x1 * tile, z0 * tile, x1 * tile, z1 * tile, x0 * tile, z1 * tile)
          -- on the border of a building with an outside: its outer face, down into the ground
          if open_edge then
            local low = lowest - foundation
            if at(cx, cz - 1).outside then wall(here.wall_material, x1, z0, x0, z0, low, highest) end
            if at(cx, cz + 1).outside then wall(here.wall_material, x0, z1, x1, z1, low, highest) end
            if at(cx - 1, cz).outside then wall(here.wall_material, x0, z0, x0, z1, low, highest) end
            if at(cx + 1, cz).outside then wall(here.wall_material, x1, z1, x1, z0, low, highest) end
          end
        end
        if not here.solid then
          local x0, x1, z0, z1 = (cx - 1) * cell, cx * cell, (cz - 1) * cell, cz * cell
          local f, c = here.floor, here.top
          if here.floor_material then
            builder(here.floor_material):quad(x0, f, z1, x1, f, z1, x1, f, z0, x0, f, z0,
              x0 * tile, z1 * tile, x1 * tile, z1 * tile, x1 * tile, z0 * tile, x0 * tile, z0 * tile)
          end
          local roofed = here.ceiling_material and true or false
          if roofed then
            -- a ceiling is a slab: the underside seen from the room, the top seen from outside
            local g = builder(here.ceiling_material)
            g:quad(x0, c, z0, x1, c, z0, x1, c, z1, x0, c, z1,
              x0 * tile, z0 * tile, x1 * tile, z0 * tile, x1 * tile, z1 * tile, x0 * tile, z1 * tile)
            g:quad(x0, here.cap, z1, x1, here.cap, z1, x1, here.cap, z0, x0, here.cap, z0,
              x0 * tile, z1 * tile, x1 * tile, z1 * tile, x1 * tile, z0 * tile, x0 * tile, z0 * tile)
          end
          -- Each side: the neighbour, and the edge a -> b that makes a wall face into this
          -- square. A face is needed wherever this square is open and the neighbour is not.
          local function side(other, ax, az, bx, bz)
            if other.outside then
              -- a doorway on the border, seen from outside: the edge of the roof over it,
              -- and of the floor under it
              if roofed then wall(here.ceiling_material, bx, bz, ax, az, c, here.cap) end
              if here.floor_material then wall(here.side_material, bx, bz, ax, az, lowest - foundation, f) end
              return
            end
            if other.solid then
              wall(other.wall_material, ax, az, bx, bz, f, roofed and c or highest)
              if roofed then wall(other.wall_material, ax, az, bx, bz, here.cap, highest) end     -- above this roof
              return
            end
            local other_roofed = other.ceiling_material and true or false
            if other.floor > f then wall(other.side_material, ax, az, bx, bz, f, roofed and min(other.floor, c) or other.floor) end
            if roofed and other_roofed then
              -- two ceilings at different heights: the step between them, from below and from above
              if other.top < c then wall(other.wall_material, ax, az, bx, bz, max(other.top, f), c) end
              if other.cap > here.cap then wall(other.wall_material, ax, az, bx, bz, here.cap, other.cap) end
            elseif other_roofed then
              -- open sky here, a roof there: the edge of its slab
              wall(other.ceiling_material, ax, az, bx, bz, max(other.top, f), other.cap)
            end
          end
          side(at(cx, cz - 1), x0, z0, x1, z0)     -- north
          side(at(cx, cz + 1), x1, z1, x0, z1)     -- south
          side(at(cx - 1, cz), x0, z1, x0, z0)     -- west
          side(at(cx + 1, cz), x1, z0, x1, z1)     -- east
        end
      end
    end
  end

  -- 3. Collision: runs of like squares along a row become one box each.
  local world = opts.world
  if world then
    -- (with an outside, the walls are no taller than they look: the roof can be stood on)
    local base, cap = lowest - 1, open_edge and highest or highest + 1
    local function add(x0, y0, z0, x1, y1, z1, tag)
      world:add_box(ox + x0, oy + y0, oz + z0, ox + x1, oy + y1, oz + z1, tag)
      level.solids = level.solids + 1
    end
    for cz = 1, depth do
      local cx = 1
      while cx <= width do
        local here = at(cx, cz)
        local last = cx
        while last < width do
          local next_cell = at(last + 1, cz)
          if next_cell.solid ~= here.solid then break end
          if not here.solid and (next_cell.floor ~= here.floor or next_cell.top ~= here.top or next_cell.cap ~= here.cap
            or (next_cell.ceiling_material == false) ~= (here.ceiling_material == false)
            or (next_cell.floor_material == false) ~= (here.floor_material == false)) then break end
          last = last + 1
        end
        local x0, x1, z0, z1 = (cx - 1) * cell, last * cell, (cz - 1) * cell, cz * cell
        if here.solid then
          add(x0, base, z0, x1, cap, z1, "wall")
        else
          if here.floor_material then add(x0, base, z0, x1, here.floor, z1, "floor") end
          if here.ceiling_material then add(x0, here.top, z0, x1, here.cap, z1, "ceiling") end
        end
        cx = last + 1
      end
    end
    -- the edge of the map, so an open square on the border cannot be walked out of
    if not open_edge then
      local w, d = width * cell, depth * cell
      add(-1, base, -1, w + 1, cap, 0, "edge"); add(-1, base, d, w + 1, cap, d + 1, "edge")
      add(-1, base, 0, 0, cap, d, "edge"); add(w, base, 0, w + 1, cap, d, "edge")
    end
  end

  -- 4. Extra solids, placed by coordinate.
  for index, solid in ipairs(data.solids or {}) do
    local material = solid.material or default_wall
    local planes = solid.planes
    if solid.box then
      local b = solid.box
      if #b ~= 6 then fail(data, "solids[" .. index .. "].box needs six numbers: min x, y, z then max x, y, z") end
      if world then world:add_box(ox + b[1], oy + b[2], oz + b[3], ox + b[4], oy + b[5], oz + b[6], solid.tag or material); level.solids = level.solids + 1 end
      if opts.geometry ~= false then
        if not level.geometry[material] then level.geometry[material] = MeshGen.new(); level.materials[#level.materials + 1] = material end
        level.geometry[material]:box(b[1], b[2], b[3], b[4], b[5], b[6], { tile = tile })
      end
    elseif planes then
      if world then
        local moved = {}                                        -- the same planes, where the level stands
        for p = 1, #planes, 4 do
          moved[p], moved[p + 1], moved[p + 2] = planes[p], planes[p + 1], planes[p + 2]
          moved[p + 3] = planes[p + 3] + planes[p] * ox + planes[p + 1] * oy + planes[p + 2] * oz
        end
        world:add_brush(moved, solid.tag or material); level.solids = level.solids + 1
      end
      if opts.geometry ~= false then
        if not level.geometry[material] then level.geometry[material] = MeshGen.new(); level.materials[#level.materials + 1] = material end
        level.geometry[material]:convex(planes, { tile = tile })
      end
    else
      fail(data, "solids[" .. index .. "] needs `box` or `planes`")
    end
  end

  -- everything was drawn with the map's corner at 0, 0, 0: put it where the level stands
  if ox ~= 0 or oy ~= 0 or oz ~= 0 then
    local move = mat4.translation(mat4.new(), ox, oy, oz)
    for _, g in pairs(level.geometry) do g:transform(move) end
  end

  table.sort(level.materials)
  return level
end

--- The map square a world position is in: column, row (from 1). May be outside the map.
function Level3D.cell_at(level, x, z)
  local o = level.origin
  return floor((x - o[1]) / level.cell) + 1, floor((z - o[3]) / level.cell) + 1
end

--- The middle of a square, standing on its floor: x, y, z. nil for a wall or outside.
function Level3D.center(level, cx, cz)
  if cx < 1 or cz < 1 or cx > level.width or cz > level.depth then return nil end
  local item = level.cells[(cz - 1) * level.width + cx]
  if item.solid then return nil end
  local o = level.origin
  return o[1] + (cx - 0.5) * level.cell, o[2] + item.floor, o[3] + (cz - 0.5) * level.cell
end

--- The floor height under a world position; nil inside a wall or off the map. (The map's
--- own floors only: not the extra `solids`.)
function Level3D.floor_at(level, x, z)
  local cx, cz = Level3D.cell_at(level, x, z)
  if cx < 1 or cz < 1 or cx > level.width or cz > level.depth then return nil end
  local item = level.cells[(cz - 1) * level.width + cx]
  if item.solid then return nil end
  return level.origin[2] + item.floor
end

--- A `cost(x, y, from_x, from_y)` function for `modules.core.pathfind`: a square can be
--- entered when it is open and its floor is no more than `step` above the one it is
--- entered from (any drop is allowed). Path coordinates are map squares: x is the column.
function Level3D.walk_cost(level, step)
  step = step or 0.5
  local cells, width, depth = level.cells, level.width, level.depth
  return function(x, y, from_x, from_y)
    if x < 1 or y < 1 or x > width or y > depth then return nil end
    local item = cells[(y - 1) * width + x]
    if item.solid then return nil end
    if from_x and from_x >= 1 and from_y >= 1 and from_x <= width and from_y <= depth then
      local from = cells[(from_y - 1) * width + from_x]
      if not from.solid and item.floor - from.floor > step then return nil end
    end
    return 1
  end
end

return Level3D
