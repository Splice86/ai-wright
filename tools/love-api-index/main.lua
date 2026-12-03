-- Generate docs/LOVE_API_INDEX.md from the maintained love2d-community/love-api tree.
-- Run through tools/fetch-love-api.sh; this file only formats data.
local args = arg or {}
local api_path, out_path
for index = 1, #args do
  if args[index] == "--api" then api_path = args[index + 1] end
  if args[index] == "--out" then out_path = args[index + 1] end
end
api_path = api_path or "/tmp/love-api-master"
out_path = out_path or "docs/LOVE_API_INDEX.md"

local function list(items, fmt)
  local out = {}
  for _, item in ipairs(items or {}) do out[#out + 1] = fmt(item) end
  return table.concat(out, ", ")
end

local function args_of(variant)
  local parts = {}
  for _, a in ipairs(variant.arguments or {}) do
    local s = tostring(a.type or "?") .. " " .. tostring(a.name or "?")
    if a.default ~= nil then s = s .. "=" .. tostring(a.default) end
    parts[#parts + 1] = s
  end
  return table.concat(parts, ", ")
end

local function returns_of(variant)
  local parts = {}
  for _, r in ipairs(variant.returns or {}) do
    parts[#parts + 1] = tostring(r.type or "?") .. " " .. tostring(r.name or "?")
  end
  return table.concat(parts, ", ")
end

local function signatures(prefix, fn)
  local out = {}
  for _, variant in ipairs(fn.variants or {}) do
    local args = args_of(variant)
    local ret = returns_of(variant)
    out[#out + 1] = "- `" .. prefix .. "(" .. args .. ")" .. (ret ~= "" and " -> " .. ret or "") .. "`"
  end
  return out
end

function love.load()
  package.path = api_path .. "/?.lua;" .. package.path
  local API = require("love_api")
  local lines = {}
  local function put(s) lines[#lines + 1] = s end
  put("# LÖVE " .. tostring(API.version) .. " API index")
  put("")
  put("Generated from [`love2d-community/love-api`](https://github.com/love2d-community/love-api) (`love_api.lua`, master).")
  put("Function names, signatures, types and enum constants only; descriptions stay in the upstream API/wiki.")
  put("")
  put("Current online guide: [love2d-community.github.io/love-api](http://love2d-community.github.io/love-api/)")
  put("")
  put("## Global functions")
  put("")
  for _, fn in ipairs(API.functions or {}) do
    for _, line in ipairs(signatures("love." .. fn.name, fn)) do put(line) end
  end
  put("")
  for _, module in ipairs(API.modules or {}) do
    put("## `love." .. module.name .. "`")
    put("")
    for _, fn in ipairs(module.functions or {}) do
      for _, line in ipairs(signatures("love." .. module.name .. "." .. fn.name, fn)) do put(line) end
    end
    put("")
    for _, typ in ipairs(module.types or {}) do
      put("### `" .. typ.name .. "`")
      put("")
      if typ.supertypes and #typ.supertypes > 0 then
        put("Supertypes: " .. list(typ.supertypes, function(x) return "`" .. x .. "`" end))
        put("")
      end
      for _, fn in ipairs(typ.functions or {}) do
        for _, line in ipairs(signatures(typ.name .. ":" .. fn.name, fn)) do put(line) end
      end
      put("")
    end
    for _, enum in ipairs(module.enums or {}) do
      put("### `" .. enum.name .. "`")
      put("")
      put(list(enum.constants or {}, function(c) return "`" .. tostring(c.name) .. "`" end))
      put("")
    end
  end
  if API.callbacks and #API.callbacks > 0 then
    put("## Callbacks")
    put("")
    for _, fn in ipairs(API.callbacks) do
      for _, line in ipairs(signatures("love." .. fn.name, fn)) do put(line) end
    end
    put("")
  end
  local handle = assert(io.open(out_path, "wb"))
  handle:write(table.concat(lines, "\n"), "\n")
  handle:close()
  print("wrote " .. out_path .. " (" .. #lines .. " lines)")
  love.event.quit(0)
end
