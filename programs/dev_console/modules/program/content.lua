-- The program's content: what kinds of definition exist, and how they are loaded.
--
-- Definitions are data files under modules/program/content/<kind>/, one per file. This module
-- declares each kind's schema and loads the folders; it contains no definition itself, and
-- no rule or screen names a particular one. To add a band, add a file.
local Content = require("modules.core.content")

local ProgramContent = {}

ProgramContent.ROOT = "modules/program/content"

--- Load and validate everything. `fs` is a filesystem table (`modules.core.fs`): LÖVE's in
--- the program, an in-memory one in a test. Returns the content and whether it is all valid;
--- the problems are in `content:errors()`.
function ProgramContent.load(fs)
  local content = Content.new()
  content:kind("band", { fields = {
    label = "string",
    upto = { type = "number", optional = true },     -- highest value in the band; none = no ceiling
  } })
  content:load_dir("band", ProgramContent.ROOT .. "/bands", fs)
  local ok = content:validate()
  return content, ok and #content:errors() == 0
end

--- The bands as the plain list the rules take, lowest first, the open-ended one last.
function ProgramContent.bands(content)
  local bands = {}
  for index, band in ipairs(content:all("band")) do bands[index] = { label = band.label, upto = band.upto } end
  table.sort(bands, function(a, b)
    if a.upto == nil or b.upto == nil then return b.upto == nil and a.upto ~= nil end
    return a.upto < b.upto
  end)
  return bands
end

return ProgramContent
