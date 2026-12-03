-- sheet: where a frame sits on a sprite sheet. Arithmetic only.
--
-- A sheet is a grid of equal frames in one image, described as data:
--
--   local sheets = { grunt = { frame_w = 32, frame_h = 32, margin = 1, spacing = 2 } }
--
-- Frames count from 1, left to right, then top to bottom. Both renderers use this one rule
-- (`modules.core.render` turns the rectangle into a Quad, `modules.3d.render3d` into
-- texture coordinates), and `modules.core.anim` supplies the frame number, so a sprite
-- animates the same way in a 2D program and on a 3D billboard.
--
--   local Sheet = require("modules.core.sheet")
--   local x, y, w, h = Sheet.rect(sheets.grunt, frame, image_width, image_height)   -- pixels
--   local u0, v0, u1, v1 = Sheet.uv(sheets.grunt, frame, image_width, image_height) -- 0..1
--   local frames = Sheet.count(sheets.grunt, image_width, image_height)
--
-- Boundaries: pure Lua, no LÖVE. A sheet is plain data and belongs with the content that
-- names its frames.
local Sheet = {}

local floor, max = math.floor, math.max

local function grid(sheet, width, height)
  local margin, spacing = sheet.margin or 0, sheet.spacing or 0
  local columns = max(1, floor((width - margin * 2 + spacing) / (sheet.frame_w + spacing)))
  local rows = max(1, floor((height - margin * 2 + spacing) / (sheet.frame_h + spacing)))
  return columns, rows, margin, spacing
end

--- The frame's rectangle in pixels: x, y, w, h.
function Sheet.rect(sheet, frame, width, height)
  local columns, _, margin, spacing = grid(sheet, width, height)
  local column, row = (frame - 1) % columns, floor((frame - 1) / columns)
  return margin + column * (sheet.frame_w + spacing), margin + row * (sheet.frame_h + spacing), sheet.frame_w, sheet.frame_h
end

--- The frame's rectangle as texture coordinates: u0, v0, u1, v1.
function Sheet.uv(sheet, frame, width, height)
  local x, y, w, h = Sheet.rect(sheet, frame, width, height)
  return x / width, y / height, (x + w) / width, (y + h) / height
end

--- How many whole frames the image holds.
function Sheet.count(sheet, width, height)
  local columns, rows = grid(sheet, width, height)
  return columns * rows
end

return Sheet
