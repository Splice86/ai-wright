-- film.page: plain text typeset as a page on a canvas, larger than it is shown, so a zoom into it stays sharp.
--
--   local canvas, why = Page.render(love.filesystem.read("assets/documents/a.txt"))
--
-- Lines starting "# " are headings; an empty line is a gap. It is a re-typesetting: say so on screen when the text
-- is from a real record, so it is not taken for the original.
local Page = {}

--- opts: width (2200), margin (180), size (52), heading_size (72), min_height (1200), font = function(size, bold)
--- (default LÖVE's), paper, ink.
function Page.render(text, opts)
  opts = opts or {}
  local g = love.graphics
  local width, margin = opts.width or 2200, opts.margin or 180
  local fonts = {}
  local function font(size, bold)
    local key = size .. (bold and "b" or "")
    fonts[key] = fonts[key] or (opts.font and opts.font(size, bold) or g.newFont(size))
    return fonts[key]
  end
  local lines, height = {}, margin
  for line in (tostring(text):gsub("\r", "") .. "\n"):gmatch("([^\n]*)\n") do
    local heading = line:match("^# (.*)")
    local face = font(heading and (opts.heading_size or 72) or (opts.size or 52), heading ~= nil)
    local _, wrapped = face:getWrap(heading or line, width - margin * 2)
    if #wrapped == 0 then wrapped = { "" } end
    for _, part in ipairs(wrapped) do
      lines[#lines + 1] = { text = part, font = face, y = height }
      height = height + math.floor(face:getHeight() * 1.25)
    end
  end
  height = math.max(height + margin, opts.min_height or 1200)
  if height > g.getSystemLimits().texturesize then return nil, "too long for one page: split the text" end
  local canvas = g.newCanvas(width, height, { dpiscale = 1, mipmaps = "auto" })
  local paper, ink = opts.paper or { 0.93, 0.91, 0.85 }, opts.ink or { 0.11, 0.1, 0.09 }
  g.push("all")
  g.origin()
  g.setScissor()
  g.setShader()
  g.setCanvas(canvas)
  g.clear(paper[1], paper[2], paper[3], 1)
  g.setColor(ink[1], ink[2], ink[3], 1)
  for _, line in ipairs(lines) do
    g.setFont(line.font)
    g.print(line.text, margin, line.y)
  end
  g.pop()
  canvas:setFilter("linear", "linear")
  return canvas
end

return Page
