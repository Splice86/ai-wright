-- The yard: a lit room, a courtyard open to the sky, a stair up to a covered walkway, and
-- a store room behind a doorway. Drawn north-up; one character is two metres.
-- See modules/3d/level3d.lua for what a legend entry can say.
return {
  name = "The yard",
  cell = 2, height = 3.2,
  wall = "brick", floor = "stone", ceiling = "plaster",
  sun = { direction = { -0.5, -1.0, -0.35 }, color = { 1.25, 1.15, 0.95 } },
  ambient = { 0.20, 0.23, 0.30 },
  fog = { color = { 0.62, 0.72, 0.86 }, near = 14, far = 70 },
  sky = { top = { 0.20, 0.40, 0.80 }, horizon = { 0.62, 0.72, 0.86 } },
  legend = {
    ["~"] = { ceiling = false },
    ["a"] = { ceiling = false, floor_height = 0.3 },
    ["b"] = { ceiling = false, floor_height = 0.6 },
    ["c"] = { ceiling = false, floor_height = 0.9 },
    ["="] = { floor_height = 1.2, floor = "wood", side = "wood", height = 2.6 },
    ["P"] = { spawn = "player", yaw = -1.5708 },
    ["g"] = { ceiling = false, spawn = "enemy", enemy = "grunt" },
    ["G"] = { spawn = "enemy", enemy = "grunt" },
    ["B"] = { ceiling = false, spawn = "enemy", enemy = "brute" },
    ["*"] = { light = { color = { 1.7, 1.0, 0.45 }, radius = 8, height = 2.4 } },
    ["+"] = { ceiling = false, light = { color = { 0.35, 0.7, 1.9 }, radius = 7, height = 1.4 } },
    ["!"] = { floor_height = 1.2, floor = "wood", side = "wood", height = 2.6,
              light = { color = { 1.6, 0.5, 0.3 }, radius = 6, height = 2.0 } },
  },
  rows = {
    "####################",
    "#.....#~~~~~~~~~g~~#",
    "#.*...#~~~~~~~~~~~~#",
    "#P....~~~~~+~~~~~~~#",
    "#.....#~~~~~~~~~~B~#",
    "#.....#~~~~~~~abc==#",
    "###.###~~g~~~~~~~=!#",
    "#.....#~~~~~~~~~~==#",
    "#..*.G#~~~~~~~~~~~~#",
    "#.....~~~~~~g~~~~~~#",
    "####################",
  },
  -- A mound of earth in the yard: voxel ground. It can be walked over, and shot away.
  terrain = {
    size = 0.5,                                   -- metres between grid points
    min = { 24, -0.5, 11 }, max = { 34, 5, 20 },  -- the box it lives in: from a little under the floor
    mounds = { { x = 29, z = 15.5, radius = 4.2, height = 2.55 } },
    sink = 0.15,                                  -- how far its edge dips under the floor, so the two meet cleanly
    roughness = 0.9,                              -- metres of unevenness
    dig = 0.75,                                   -- the radius a shot carves out
  },
  solids = {
    { box = { 17, 0, 5, 18.2, 1.2, 6.2 }, material = "wood" },
    { box = { 24.4, 0, 16.4, 25.6, 1.0, 17.6 }, material = "wood" },
    { box = { 20.6, 0, 3.6, 21.4, 3.6, 4.4 }, material = "stone" },
    { box = { 20.6, 0, 15.6, 21.4, 3.6, 16.4 }, material = "stone" },
  },
}
