-- Earth thrown up where the ground is dug. See modules/3d/particles3d.lua for the fields.
return {
  texture = "puff", count = 16,
  life = { 0.45, 1.0 }, speed = { 1.5, 4.5 }, spread = 1.0,
  gravity = -7, drag = 1.6,
  size = { 0.18, 0.75 },
  color = { 0.55, 0.42, 0.28, 0.85 }, fade = { 0.45, 0.38, 0.30, 0 },
}
