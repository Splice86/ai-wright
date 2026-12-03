-- The dark hill: open land at night, a cave dug into it, and a torch to see by.
-- The land is a height function (modules/3d/terrain3d.lua); the cave is voxel ground set
-- into a hole in it (modules/3d/voxel.lua), so it can be walked into and dug further.
return {
  name = "The dark hill",
  -- night: a little moonlight, deep fog, and the player's own light
  sun = { direction = { 0.4, -0.7, 0.3 }, color = { 0.10, 0.13, 0.20 } },
  ambient = { 0.035, 0.045, 0.07 },
  fog = { color = { 0.015, 0.02, 0.035 }, near = 6, far = 110 },
  sky = { top = { 0.01, 0.015, 0.04 }, horizon = { 0.03, 0.04, 0.07 } },
  torch = { color = { 1.9, 1.25, 0.6 }, radius = 16 },          -- carried by the player; it casts shadows

  land = {
    size = 1, chunk = 16, radius = 150, detail = 48,
    base = 0,
    hills = { { size = 110, height = 13 }, { size = 34, height = 3.5 }, { size = 9, height = 0.5 } },
  },
  cave = {
    size = 1,
    min = { 40, -26, -16 }, max = { 72, 16, 16 },                -- the box of ground that is voxels (y is relative to the land at its middle)
    roof = 3, scale = 0.085, threshold = 0.58,                   -- caverns: where 3D noise is above the threshold, under at least `roof` of ground
    -- a way in that slopes gently enough to walk both ways (about 20 degrees), and a chamber at its foot
    entrance = { x = 43, z = 0, to_x = 63, to_z = 1, depth = 7, radius = 2.3, chamber = 3.6 },
    dig = 0.9,
  },
  spawns = {
    { kind = "player", x = 22, z = 0, yaw = -1.5708 },           -- facing east, towards the cave mouth
    { kind = "enemy", enemy = "grunt", x = 36, z = 9 },
    { kind = "enemy", enemy = "grunt", x = 30, z = -12 },
    { kind = "enemy", enemy = "brute", x = 63, z = 1, below = 8.8 },    -- waiting at the bottom of the way in
  },
}
