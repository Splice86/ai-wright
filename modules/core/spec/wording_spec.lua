-- The repository says "program" (or "application"), never the short word for one: docs, comments, code,
-- ids, messages, file names. This fails on any line that brings the word back outside the allowlist below.
--
-- The allowlist is short on purpose:
--   * third-party text: the LÖVE wiki snapshot and the LÖVE API pages under docs/;
--   * a line that says "deprecated": the alias definitions and the list of deprecated names
--     (docs/API_CONTRACT.md, "Deprecated names");
--   * the two deprecated script names, kept as wrappers (`tools/new-gui-…sh`, `tools/run-…sh`);
--   * other products' names: a macOS bundle (`love.app`, `Starter.app`, `$safe.app`), a Google OAuth
--     client id (`*.apps.googleusercontent.com`), GitHub's "OAuth App" and "GitHub App".
local WORD = "a" .. "pp"  -- built, so this file does not trip its own check

local SKIP_PATHS = {
  "^%.git/", "^%.claude/", "^%.ai%-love/", "^%.wiki%-cache/",
  "^docs/love2d%-wiki/", "^docs/LOVE_API%.md$", "^docs/LOVE_API_INDEX%.md$",
}

local ALLOWED = {
  "love%." .. WORD .. "%f[^%w]", "Starter%." .. WORD .. "%f[^%w]", "%$safe%." .. WORD .. "%f[^%w]",
  "%." .. WORD .. "s%.googleusercontent%.com",
  "OAuth " .. WORD:gsub("^a", "A"), "GitHub " .. WORD:gsub("^a", "A"),
}

local WRAPPERS = { ["tools/new-gui-" .. WORD .. ".sh"] = true, ["tools/run-" .. WORD .. ".sh"] = true }

local BINARY = { png = true, jpg = true, jpeg = true, gif = true, ogg = true, wav = true, mp3 = true,
  ttf = true, otf = true, zip = true, gz = true, love = true, so = true, dll = true, ico = true, icns = true }

local function skipped(path)
  for _, pattern in ipairs(SKIP_PATHS) do
    if path:match(pattern) then return true end
  end
  local ext = path:match("%.([%w]+)$")
  return ext and BINARY[ext:lower()] or false
end

local function walk(dir, out)
  for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
    local path = dir == "" and name or dir .. "/" .. name
    if not skipped(path .. "/") and not skipped(path) then
      local info = love.filesystem.getInfo(path)
      if info and info.type == "directory" then
        walk(path, out)
      elseif info and info.type == "file" then
        out[#out + 1] = path
      end
    end
  end
  return out
end

--- Whether `text` has the word as a word of its own (also inside snake_case, kebab-case and paths), any case.
local function has_word(text)
  local lower = text:lower()
  local init = 1
  while true do
    local at = lower:find(WORD, init, true)
    if not at then return false end
    local before = at > 1 and lower:sub(at - 1, at - 1) or ""
    local after_at = at + #WORD
    if lower:sub(after_at, after_at) == "s" then after_at = after_at + 1 end
    local after = lower:sub(after_at, after_at)
    if not before:match("[%w]") and not after:match("%a") then return true end
    init = at + 1
  end
end

local function allowed(line)
  if line:lower():find("deprecat", 1, true) then return true end
  local stripped = line
  for _, pattern in ipairs(ALLOWED) do stripped = stripped:gsub(pattern, "") end
  return not has_word(stripped)
end

return function(t)
  t.test("the check finds the word and lets the allowlist through", function()
    t.ok(has_word("an " .. WORD .. " here"))
    t.ok(has_word("run_" .. WORD .. "(x)"))
    t.ok(has_word("modules/" .. WORD .. "/ui.lua"))
    t.ok(has_word(WORD:upper() .. "_DIR"))
    t.ok(has_word("two " .. WORD .. "s"))
    t.ok(not has_word("apply, happen, append, wrapper, mapping, AppImage"))
    t.ok(allowed("cp -R love." .. WORD .. " out/"))
    t.ok(allowed("the old name " .. WORD .. " is deprecated"))
    t.ok(not allowed("the " .. WORD .. " owns the value"))
  end)

  t.test("no file name or line outside the allowlist uses the short word for a program", function()
    if not (love and love.filesystem and love.filesystem.getDirectoryItems) then return t.skip("needs love.filesystem") end
    local problems = {}
    for _, path in ipairs(walk("", {})) do
      if has_word(path) and not WRAPPERS[path] then problems[#problems + 1] = path .. " (file name)" end
      local text = love.filesystem.read(path)
      if text and not text:find("\0", 1, true) then
        local number = 0
        for line in (text .. "\n"):gmatch("([^\n]*)\n") do
          number = number + 1
          if not allowed(line) then problems[#problems + 1] = path .. ":" .. number .. ": " .. line:sub(1, 120) end
        end
      end
    end
    t.eq(#problems, 0, table.concat(problems, "\n", 1, math.min(#problems, 30)))
  end)
end
