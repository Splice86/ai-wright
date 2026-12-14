-- maps.tiles: the adapter that downloads tiles once, keeps them as files and draws them. LÖVE, and curl through
-- modules/proc (Linux) unless another `run` is passed in.
--
--   local tiles = Tiles.new({ dir = "assets/maps" })
--   local ok, why = tiles:fetch(flight:needed(30, 1920, 1080))        -- waits: call it before showing a window,
--                                                                     -- or on a worker
--   local missing = tiles:draw(flight.imagery, zoom, cx, cy, 1920, 1080)
local Mercator = require("modules.maps.mercator")
local Sources = require("modules.maps.sources")

local Tiles = {}
Tiles.__index = Tiles

--- opts: dir (path inside the program, default "assets/maps"), root (the real folder `dir` is in; default the
--- program's source folder, so a program run from a .love must give one that LÖVE can also read, such as the save
--- directory), sources, agent (the User-Agent sent; never put personal details in it), run (as proc.run).
function Tiles.new(opts)
  opts = opts or {}
  return setmetatable({ dir = opts.dir or "assets/maps", root = opts.root, sources = opts.sources or Sources.all,
    agent = opts.agent or "ai-wright-maps/0.1", run = opts.run, images = {} }, Tiles)
end

function Tiles:path(source, level, x, y)
  return ("%s/%s/%d/%d-%d.jpg"):format(self.dir, source, level, x, y)
end

function Tiles:root_folder() return self.root or love.filesystem.getSource() end

--- Those of `needed` that are not on disk yet.
function Tiles:missing(needed)
  local out = {}
  for _, tile in ipairs(needed) do
    if not love.filesystem.getInfo(self:path(tile.source, tile.level, tile.x, tile.y)) then out[#out + 1] = tile end
  end
  return out
end

local function esc(s) return (s:gsub("\\", "\\\\"):gsub('"', '\\"')) end

--- Download what is missing, four at a time. Returns true and how many were fetched, or nil and why.
function Tiles:fetch(needed, opts)
  local wanted = self:missing(needed)
  if #wanted == 0 then return true, 0 end
  local run = self.run or require("modules.proc").run
  local list = os.tmpname()
  local file, why = io.open(list, "w")
  if not file then return nil, why end
  local root = self:root_folder()
  for _, tile in ipairs(wanted) do
    local url = self.sources[tile.source].url:gsub("{(%a)}", { z = tile.level, x = tile.x, y = tile.y })
    file:write(('url = "%s"\noutput = "%s"\n'):format(esc(url),
      esc(root .. "/" .. self:path(tile.source, tile.level, tile.x, tile.y))))
  end
  file:close()
  local result = run({ argv = { "curl", "--silent", "--show-error", "--fail", "--create-dirs", "--parallel",
    "--parallel-max", "4", "--retry", "2", "--max-time", "60", "--user-agent", self.agent, "--config", list },
    timeout = opts and opts.timeout or 1800 })
  os.remove(list)
  local left = #self:missing(wanted)
  if left > 0 then
    return nil, ("%d of %d map tiles could not be downloaded: %s"):format(left, #wanted,
      tostring(result and (result.message or result.err) or "curl failed"))
  end
  return true, #wanted
end

function Tiles:image(source, level, x, y)
  local path = self:path(source, level, x, y)
  if self.images[path] == nil then
    local ok, loaded = false, nil
    if love.filesystem.getInfo(path) then ok, loaded = pcall(love.graphics.newImage, path, { mipmaps = true }) end
    if ok then loaded:setFilter("linear", "linear") end
    self.images[path] = ok and loaded or false
  end
  return self.images[path]
end

--- Draw the view into the current canvas at 0, 0. Returns how many tiles were missing.
function Tiles:draw(imagery, zoom, cx, cy, w, h)
  local g = love.graphics
  local missing = 0
  g.push("all")
  for _, layer in ipairs(Sources.layers(imagery, zoom, self.sources)) do
    g.setColor(1, 1, 1, layer.alpha)
    for _, tile in ipairs(Mercator.tiles(layer.level, zoom, cx, cy, w, h)) do
      local picture = self:image(layer.source, tile.level, tile.x, tile.y)
      if picture then
        local scale = tile.size / picture:getWidth()
        g.draw(picture, tile.left, tile.top, 0, scale, scale)
      else
        missing = missing + 1
      end
    end
  end
  g.pop()
  return missing
end

--- Let go of the textures (the files stay).
function Tiles:release()
  for _, picture in pairs(self.images) do if picture then picture:release() end end
  self.images = {}
end

return Tiles
