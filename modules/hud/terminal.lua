-- hud.terminal: a boot or login sequence played in a set time: lines type themselves, a bar fills, a banner
-- flashes. The words are yours. Do not dress it up as a real organisation's system.
--
--   Terminal.draw(hud, {
--     duration = 1.6,
--     lines = { "ARCHIVE TERMINAL", "> link ........ OK", "> user: ANALYST" },
--     banner = "ACCESS GRANTED",
--   }, t)
--
-- It draws over what is there: clear the frame, or put an animated background behind it first.
local Text = require("modules.hud.text")

local Terminal = {}

local function unit(x) return x < 0 and 0 or (x > 1 and 1 or x) end

--- When each line starts, in seconds: spread over the first 62% of the duration.
function Terminal.line_time(index, count, duration)
  return (0.02 + 0.6 * (index - 1) / math.max(1, count - 1)) * duration
end

--- spec: duration, lines (the first is the heading), banner, width (1200), rate (420 characters a second).
function Terminal.draw(hud, spec, t)
  local g = love.graphics
  local d, lines = spec.duration, spec.lines
  local p = t / d
  local w = spec.width or 1200
  local h = 196 + #lines * 62 + (spec.banner and 72 or 0)
  local x, y = (hud.width - w) / 2, (hud.height - h) / 2
  g.push("all")
  hud:color("back", 0.93)
  g.rectangle("fill", x, y, w, h)
  hud:color("main", 0.9)
  hud:brackets(x - 10, y - 10, w + 20, h + 20, 60, 4)
  g.rectangle("fill", x, y, w, 4)
  for i, line in ipairs(lines) do
    local start = Terminal.line_time(i, #lines, d)
    if t >= start then
      hud:text(Text.typed(line, t - start, spec.rate or 420), x + 50, y + 40 + (i - 1) * 62, i == 1 and 34 or 28,
        i == 1 and "main" or "text", 1, i == 1)
    end
  end
  local bar_y = y + 68 + #lines * 62
  hud:color("main", 0.4); g.setLineWidth(1); g.rectangle("line", x + 50, bar_y, w - 100, 22)
  hud:color("main"); g.rectangle("fill", x + 54, bar_y + 4, (w - 108) * unit((p - 0.1) / 0.64), 14)
  if spec.banner and p > 0.76 then
    local flash = 1 - unit((p - 0.76) / 0.14)
    hud:color("good", 0.18 + 0.5 * flash)
    g.rectangle("fill", x + 50, bar_y + 60, w - 100, 92)
    hud:center(spec.banner, hud.width / 2, bar_y + 76, 52, "text", 1, true)
    hud:color("good", 0.25 * flash * flash)
    g.rectangle("fill", 0, 0, hud.width, hud.height)
  end
  g.pop()
end

return Terminal
