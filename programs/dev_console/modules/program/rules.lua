-- Pure mechanics for the dev-console demo. No love.*, no UI, no globals, and no content:
-- what the bands are is data (modules/program/content/bands), passed in.
local Rules = {}

function Rules.clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
end

function Rules.next_value(value, step, lo, hi)
  return Rules.clamp((value or 0) + (step or 1), lo or 0, hi or 100)
end

--- The label of the first band that holds `value`. `bands` is a list of
--- { label, upto } lowest first; a band with no `upto` holds everything above the others.
function Rules.label(value, bands)
  for _, band in ipairs(bands or {}) do
    if band.upto == nil or value <= band.upto then return band.label end
  end
  return "?"
end

return Rules
