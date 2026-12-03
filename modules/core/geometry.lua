-- The frame's geometry, in logical units.
--
-- Every rect in the toolkit is a window pixel at scale 1. `px` is the one place a caller can
-- convert a design token if a host ever needs it; widgets themselves stay in logical units,
-- which is what lets a port with a different pixel ratio keep the same layout arithmetic.

local rect = require("modules.core.rect")

local geometry = {}

function geometry.size(ui)
  return ui.width, ui.height
end

function geometry.root(ui)
  return rect.new(0, 0, ui.width, ui.height)
end

return geometry
