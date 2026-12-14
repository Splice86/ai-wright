-- film.framing: how a still or a page is fitted and moved without being enlarged past its own pixels. Pure.
--
--   local scale, cx, cy, held = Framing.view(spec, t, iw, ih, 1920, 1080)
--   love.graphics.draw(picture, 960 - cx * scale, 540 - cy * scale, 0, scale, scale)
--
-- spec (all optional):
--   margin       how much of the view a fitted picture takes (0.94)
--   focus        { x, y (0..1 in the picture), zoom (times the fitted size, 2) }
--   focus_at     when the move to the focus starts (0.6 s); focus_time, how long it takes (1.8 s)
--   scroll       true: as wide as it may be, moving from the top of a long page to its end (needs `duration`)
--   enlarge      true: small pictures may be stretched to fit (footage that would otherwise be a stamp)
local Framing = {}

local function smooth(x) x = x < 0 and 0 or (x > 1 and 1 or x); return x * x * (3 - 2 * x) end

function Framing.fit(iw, ih, w, h, margin, enlarge)
  local scale = math.min(w * margin / iw, h * margin / ih)
  return enlarge and scale or math.min(scale, 1)
end

--- Returns scale, the picture point (px) for the middle of the view, and whether resolution held the zoom back.
function Framing.view(spec, t, iw, ih, w, h)
  if spec.scroll then
    local scale = math.min(w * 0.6 / iw, 1)
    local half = h / 2 / scale
    local first, last = math.min(ih / 2, half - 60 / scale), math.max(ih / 2, ih - half + 220 / scale)
    local start = spec.focus_at or 1
    local k = math.max(0, math.min(1, (t - start) / math.max(1e-6, (spec.duration or 8) - 0.8 - start)))
    return scale, iw / 2, first + (last - first) * k, false
  end
  local fit = Framing.fit(iw, ih, w, h, spec.margin or 0.94, spec.enlarge)
  local focus = spec.focus
  if not focus then return fit, iw / 2, ih / 2, false end
  local wanted = fit * (focus.zoom or 2)
  local goal = math.max(fit, math.min(wanted, 1))
  local k = smooth((t - (spec.focus_at or 0.6)) / (spec.focus_time or 1.8))
  local scale = fit * (goal / fit) ^ k
  local x = iw / 2 + ((focus.x or 0.5) * iw - iw / 2) * k
  local y = ih / 2 + ((focus.y or 0.5) * ih - ih / 2) * k
  return scale, x, y, wanted > 1.001
end

return Framing
