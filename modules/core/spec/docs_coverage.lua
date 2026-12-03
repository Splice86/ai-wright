-- Docs coverage: which public functions in a set of Lua files have no documentation.
--
--   local DocsCoverage = require("modules.core.spec.docs_coverage")
--   local missing = DocsCoverage.missing({ "modules/core/tween.lua", "modules/core/camera.lua" })
--   for _, m in ipairs(missing) do print(m.file .. ":" .. m.line .. " " .. m.name) end
--   DocsCoverage.check(t, files)            -- inside a spec: one t.test per file
--
-- A public function is a top-level (unindented) definition of a field on a table:
-- `function Name.field(`, `function Name:method(`, or `Name.field = function(`. A field
-- whose name starts with `_` is private by convention and is skipped. It counts as
-- documented when the line directly above it is a comment (`--` or `---`) or a definition
-- under one (one comment over a run of one-liners covers the run), or when the
-- file's header block (the comment lines the file opens with, up to the first line that is
-- not a comment) names it as `x:name`, `.name`, `name(` or `` `name` ``.
--
-- Boundaries: reads source text only; it never loads the files it scans. It is a lexical
-- check, so it proves a comment exists, not that the comment is true. Files are read with
-- `love.filesystem.read` when LÖVE is present, else with `io.open`.
local DocsCoverage = {}

local function read(path)
  if love and love.filesystem and love.filesystem.read then
    local ok, text = pcall(love.filesystem.read, path)
    if ok and type(text) == "string" then return text end
  end
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

local function lines_of(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line:gsub("\r$", "") end
  return lines
end

local function is_comment(line)
  return line ~= nil and line:match("^%s*%-%-") ~= nil
end

-- Whether the header names the function: as a call or field (`x:name`, `.name`, `name(`)
-- or in backticks (`name`). A bare word does not count: "the value is the program's" is not a
-- mention of `field.value`.
local function mentioned(header, name)
  return header:find("[%.:]" .. name .. "%f[^%w_]") ~= nil
    or header:find("%f[%w_]" .. name .. "%s*%(") ~= nil
    or header:find("`" .. name .. "`", 1, true) ~= nil
end

--- The public function defined on `line`, or nil: returns the field name (`"update"`) and
--- the qualified name as written (`"Tween:update"`).
function DocsCoverage.definition(line)
  local owner, sep, name = line:match("^function%s+([%a_][%w_]*)([%.:])([%a_][%w_]*)%s*%(")
  if not owner then
    owner, name = line:match("^([%a_][%w_]*)%.([%a_][%w_]*)%s*=%s*function%s*%(")
    sep = "."
  end
  if not owner or name:sub(1, 1) == "_" then return nil end
  return name, owner .. sep .. name
end

--- The undocumented public functions in one file's source text. Returns a list of
--- { line = n, name = "Owner.field" }, in file order.
function DocsCoverage.scan(text)
  local lines = lines_of(text)
  local header = {}
  for _, line in ipairs(lines) do
    if not is_comment(line) then break end
    header[#header + 1] = line
  end
  header = table.concat(header, "\n")
  local missing = {}
  local commented = {}   -- line -> true: a definition under a comment, or in a run below one
  for i, line in ipairs(lines) do
    local name, qualified = DocsCoverage.definition(line)
    if name then
      -- One comment may cover a run of one-line definitions directly below it. A header
      -- mention covers only the function it names.
      if is_comment(lines[i - 1]) or commented[i - 1] then
        commented[i] = true
      elseif not mentioned(header, name) then
        missing[#missing + 1] = { line = i, name = qualified }
      end
    end
  end
  return missing
end

--- The undocumented public functions across `paths` (source-relative file paths). Returns
--- a list of { file, line, name }; a file that cannot be read is one entry with
--- name = "<unreadable>" and line = 0.
function DocsCoverage.missing(paths)
  local out = {}
  for _, path in ipairs(paths) do
    local text = read(path)
    if not text then
      out[#out + 1] = { file = path, line = 0, name = "<unreadable>" }
    else
      for _, m in ipairs(DocsCoverage.scan(text)) do
        out[#out + 1] = { file = path, line = m.line, name = m.name }
      end
    end
  end
  return out
end

--- Register one `t.test` per path with the spec harness `t`; each fails listing the
--- file's undocumented functions as `path:line Owner.field`.
function DocsCoverage.check(t, paths)
  for _, path in ipairs(paths) do
    t.test("documented: " .. path, function()
      local found = {}
      for _, m in ipairs(DocsCoverage.missing({ path })) do
        found[#found + 1] = string.format("%s:%d %s", m.file, m.line, m.name)
      end
      t.ok(#found == 0, "undocumented public functions:\n  " .. table.concat(found, "\n  "))
    end)
  end
end

return DocsCoverage
