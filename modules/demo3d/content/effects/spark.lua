-- A shot striking a wall: bright, quick, hard-edged.
return {
  texture = "puff", count = 7,
  life = { 0.12, 0.3 }, speed = { 2, 6 }, spread = 1.2,
  gravity = -9, drag = 1,
  size = { 0.09, 0.03 },
  color = { 1.0, 0.85, 0.4, 1 }, fade = { 1.0, 0.4, 0.1, 0 },
  emissive = 1,
}
