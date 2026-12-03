-- Xml: just enough XML reading for discovery replies: the text of elements found by their
-- local name, whatever namespace prefix a device chose.
--
--   Xml.all(text, "XAddrs")            -> { "http://192.168.1.64/onvif/device_service", ... }
--   Xml.first(text, "friendlyName")    -> "Camera 1" | nil
--   Xml.blocks(text, "ProbeMatch")     -> the inner XML of each <d:ProbeMatch>...</d:ProbeMatch>
--
-- Not a general parser: no DTDs, no validation, and an element is assumed not to nest inside
-- one of its own name (true of every field discovery reads). Entities and CDATA are decoded.
--
-- Boundaries: pure. Strings in, strings out.
local Xml = {}

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = "\"", apos = "'" }

-- A code point that is not a Unicode scalar value (beyond U+10FFFF, a surrogate, negative,
-- or not an integer) becomes U+FFFD: a reply must never be able to raise here.
local function utf8_char(code)
  if code ~= code or code < 0 or code > 0x10FFFF or code % 1 ~= 0
    or (code >= 0xD800 and code <= 0xDFFF) then
    return "\239\191\189"
  end
  if code < 0x80 then return string.char(code) end
  if code < 0x800 then return string.char(0xc0 + math.floor(code / 64), 0x80 + code % 64) end
  if code < 0x10000 then
    return string.char(0xe0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
  end
  return string.char(0xf0 + math.floor(code / 262144), 0x80 + math.floor(code / 4096) % 64,
    0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
end

--- Decode entities (&amp; &#65; &#x41;) and CDATA sections in element text.
function Xml.text(s)
  s = s:gsub("<!%[CDATA%[(.-)%]%]>", function(inner)
    return (inner:gsub("[&<]", { ["&"] = "&amp;", ["<"] = "&lt;" }))
  end)
  s = s:gsub("&(#?x?)(%w+);", function(kind, body)
    if kind == "#x" then return utf8_char(tonumber(body, 16) or 63) end
    if kind == "#" then return utf8_char(tonumber(body) or 63) end
    return ENTITIES[body] or ("&" .. body .. ";")
  end)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Each element named `name` (local part): returns a list of inner XML strings.
function Xml.blocks(text, name)
  local out = {}
  local pos = 1
  while true do
    local s, e, tag, rest = text:find("<([%w_%.%-]*:?" .. name .. ")([%s/>])", pos)
    if not s then break end
    -- `tag` may have matched a longer local name that merely ends with `name`.
    local localname = tag:match(":(.+)$") or tag
    if localname ~= name then
      pos = e
    else
      local close_start = text:find(">", e - 1, true)
      if not close_start then break end
      if rest == "/" or text:sub(close_start - 1, close_start - 1) == "/" then
        out[#out + 1] = ""                                   -- <x/>
        pos = close_start + 1
      else
        local cs, ce = text:find("</" .. tag:gsub("%-", "%%-"):gsub("%.", "%%.") .. "%s*>", close_start + 1)
        if not cs then break end
        out[#out + 1] = text:sub(close_start + 1, cs - 1)
        pos = ce + 1
      end
    end
  end
  return out
end

--- The decoded text of every element named `name`.
function Xml.all(text, name)
  local out = {}
  for i, inner in ipairs(Xml.blocks(text, name)) do out[i] = Xml.text(inner) end
  return out
end

--- The decoded text of the first element named `name`, or nil.
function Xml.first(text, name)
  local inner = Xml.blocks(text, name)[1]
  return inner and Xml.text(inner) or nil
end

return Xml
