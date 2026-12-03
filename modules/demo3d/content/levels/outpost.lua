-- The outpost: one map with everything in it.
--
-- A building (a map of squares: modules/3d/level3d.lua) stands on a levelled place in
-- open land (modules/3d/terrain3d.lua). Its door slides open for whoever comes near, a
-- lift runs up the north wall to the roof, and inside there is a store room reached only by
-- ducking through a low gap. East of the door a cave goes down into the hillside (voxel
-- ground, modules/3d/voxel.lua): walk in by the sloping tunnel, or go down the shaft on
-- the rope. Rock and earth can be climbed and dug; masonry cannot.
--
-- Dusk, so that the lights matter: the sun is low and casts long shadows, the player
-- carries a torch that casts its own, and a lamp circles the ground before the door with
-- the shadows of everything it passes turning round it.
local X, Y, Z = -2, 2.14, -9                 -- the building's north-west corner, and the height of its floor
local ROOF = Y + 3.2 + 0.3                   -- the top of its roof

return {
  name = "The outpost",
  sun = { direction = { -0.72, -0.40, -0.38 }, color = { 1.0, 0.62, 0.40 } },      -- low in the south-east: the door side is lit
  ambient = { 0.10, 0.11, 0.17 },
  fog = { color = { 0.22, 0.17, 0.20 }, near = 30, far = 330 },
  sky = { top = { 0.05, 0.07, 0.20 }, horizon = { 0.62, 0.34, 0.22 } },
  view = 360,                                                    -- how far the camera sees, in metres
  torch = { color = { 1.7, 1.15, 0.6 }, radius = 15 },           -- carried by the player; it casts shadows
  -- a lamp going round and round in front of the door, casting shadows as it goes
  beacon = { x = 30, y = 4.6, z = 0, orbit = 7, period = 12, color = { 0.6, 1.1, 2.2 }, radius = 20 },

  land = {
    size = 1, chunk = 16, radius = 320, detail = 48,
    base = 0,
    hills = { { size = 110, height = 13 }, { size = 34, height = 3.5 }, { size = 9, height = 0.5 } },
    -- the levelled place the building stands on, easing into the hills round it
    flat = { { x0 = X - 6, z0 = Z - 6, x1 = X + 22 + 6, z1 = Z + 18 + 6, y = Y - 0.04, blend = 8 } },
  },

  building = {
    name = "The outpost's building",
    origin = { X, Y, Z }, edge = false, foundation = 1.2,
    cell = 2, height = 3.2,
    wall = "brick", floor = "stone", ceiling = "plaster",
    legend = {
      ["P"] = { spawn = "player", yaw = -1.5708 },                 -- facing east, down the passage to the door
      ["G"] = { spawn = "enemy", enemy = "grunt" },
      ["_"] = { height = 1.15, lintel = true },                    -- a gap too low to walk through: duck
      ["*"] = { light = { color = { 1.7, 1.0, 0.45 }, radius = 9, height = 2.5 } },
      ["+"] = { light = { color = { 0.35, 0.7, 1.9 }, radius = 6, height = 1.6 } },
    },
    rows = {
      "###########",
      "#....#.#.+#",        -- top right: the store room
      "#.*..#._..#",        -- and the low gap into it
      "#....#.####",
      "#P.........",        -- the passage, and the doorway in the east wall
      "#....#.####",
      "#.*..#....#",
      "#....#..G.#",
      "###########",
    },
    solids = {                                                     -- relative to the building's corner
      { box = { 16.4, 0, 12.4, 17.6, 1.1, 13.6 }, material = "wood" },
      { box = { 2.4, 0, 2.4, 3.4, 0.9, 3.4 }, material = "wood" },
    },
  },

  platforms = {
    -- the door: it slides north into the wall while anyone stands in its zone
    { name = "door", material = "wood", box = { X + 20.9, Y, Z + 8, X + 21.1, Y + 3.2, Z + 10 }, to = { 0, 0, -2.05 }, speed = 3,
      zone = { X + 17.5, Y - 1, Z + 6.8, X + 25, Y + 3.2, Z + 11.2 } },
    -- the lift: up the outside of the north wall to the roof and down again, for ever
    { name = "lift", material = "wood", box = { X + 14, Y - 0.14, Z - 2.4, X + 16.4, Y + 0.16, Z - 0.05 }, to = { 0, ROOF - (Y + 0.16), 0 },
      speed = 1.4, mode = "loop", wait = 2.5 },
  },

  cave = {
    size = 1,
    min = { 40, -26, -16 }, max = { 72, 16, 16 },                -- the box of ground that is voxels (y is relative to the land at its middle)
    roof = 3, scale = 0.085, threshold = 0.58,                   -- caverns: where 3D noise is above the threshold, under at least `roof` of ground
    -- a way in that slopes gently enough to walk both ways (about 20 degrees), and a chamber at its foot
    entrance = { x = 43, z = 0, to_x = 63, to_z = 1, depth = 7, radius = 2.3, chamber = 3.6 },
    -- and a shaft straight down into the chamber from the hillside above it
    shafts = { { x = 66.5, z = 1, radius = 1.3, depth = 4 } },
    dig = 0.9,
  },
  -- a frame over the shaft, with a rope from its beam down to the chamber floor
  solids = {
    { box = { 66.35, 2.2, -1.75, 66.65, 5.9, -1.45 }, material = "wood" },
    { box = { 66.35, 2.2, 3.45, 66.65, 5.9, 3.75 }, material = "wood" },
    { box = { 66.3, 5.9, -1.95, 66.7, 6.2, 3.95 }, material = "wood" },
  },
  ropes = { { x = 66.5, y = 5.9, z = 1, length = 12.5, segments = 25 } },

  -- a flag by the door: a skinned mesh, bent by bones
  flags = { { x = X + 22.6, y = Y - 0.04, z = Z + 6.4, yaw = 0 } },

  spawns = {
    { kind = "enemy", enemy = "grunt", x = 37, z = 10 },
    { kind = "enemy", enemy = "grunt", x = 33, z = -13 },
    { kind = "enemy", enemy = "brute", x = 63, z = 1, below = 8.8 },    -- waiting at the bottom of the way in
  },
}
