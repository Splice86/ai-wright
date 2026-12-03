-- The theme: one palette, one type scale, one spacing grid.
--
-- A theme is data, not behaviour. `theme.build` turns a palette plus a scale into the table
-- every widget reads, so a light theme, a high-DPI theme, or a program-branded theme is a new
-- table -- not an options screen inside every widget.
--
-- Colours are {r, g, b, a} with components 0..1, because that is what every backend wants.

local theme = {}

local function hex(text, alpha)
  text = text:gsub("#", "")
  return {
    tonumber(text:sub(1, 2), 16) / 255,
    tonumber(text:sub(3, 4), 16) / 255,
    tonumber(text:sub(5, 6), 16) / 255,
    alpha or 1,
  }
end

local function tint(color, alpha)
  return { color[1], color[2], color[3], alpha or 1 }
end

theme.hex = hex
theme.tint = tint

-- -- palettes as data --------------------------------------------------------
--
-- A palette is one data file in a folder: `modules/core/themes/<id>.lua` for the built-ins,
-- any folder a program passes to `theme.register_dir` for its own. A file returns a plain table
-- (no functions, no `require`) with a display `name`, a `kind` ("dark" | "light") and colours
-- as strings: "11151b" (rrggbb, opaque) or "6ee7b7@0.30" (with alpha 0..1). Only `bg`, `ink`
-- and `accent` are required; every other colour is derived from them, and any key given wins
-- over the derived one. `need` (optional) is the contrast the theme promises for body text,
-- 4.5 (WCAG AA) by default; 7 is AAA.
--
-- The derivation (`theme.define`):
--   surfaces   sunk, panel, panel2, raised, hover, press, line, line_strong: `bg` with its
--              lightness stepped (up for a dark theme, mostly down for a light one), so they
--              keep the background's hue
--   text       ink_dim, mute, faint: `ink` mixed 20%, 38% and 50% of the way toward `bg`
--   accent_ink near-black tinted with the accent in a dark theme, white in a light one
--   status     ok, warn, bad, info, violet: fixed hues, light tints for a dark theme and deep
--              tones for a light one
--   sel        `accent` at 30% (dark) or 22% (light); shadow and overlay are dark washes
-- Then every pair in `theme.text_pairs` is held to `need` (+0.1): a text colour that fails has
-- its lightness moved away from its surfaces until it passes; if it cannot (white on a pale
-- accent), the surface moves instead. A derived `mute` is kept clearly stronger than `faint`.

--: The colour keys of a palette, in a stable order.
theme.keys = {
  "sunk", "bg", "panel", "panel2", "raised", "hover", "press", "line", "line_strong",
  "ink", "ink_dim", "mute", "faint", "accent", "accent_ink",
  "ok", "warn", "bad", "info", "violet", "sel", "shadow", "overlay",
}

--: The built-in themes, in the order `theme.list` gives them; each is `modules/core/themes/<id>.lua`.
--: Any other file in that folder is listed after these, by id.
theme.builtin = { "dark", "light", "midnight", "ember", "paper", "contrast" }
theme.builtin_dir = "modules/core/themes"

--- Read a colour string: "rrggbb", "#rrggbb", or either with "@alpha" (0..1) after it.
--- Returns {r, g, b, a}, or nil and why.
function theme.parse_color(text)
  if type(text) ~= "string" then
    return nil, "a colour is a string such as \"11151b\" or \"6ee7b7@0.30\", not a " .. type(text)
  end
  local digits, alpha = text:match("^#?(%x%x%x%x%x%x)@([%d%.]+)$")
  if not digits then digits = text:match("^#?(%x%x%x%x%x%x)$") end
  if not digits then
    return nil, "not a colour: \"" .. text .. "\" (write rrggbb or rrggbb@alpha, e.g. \"11151b\" or \"6ee7b7@0.30\")"
  end
  local a = alpha and tonumber(alpha)
  if alpha and (not a or a < 0 or a > 1) then return nil, "alpha must be 0..1 in \"" .. text .. "\"" end
  return hex(digits, a)
end

--- A colour as the string a theme file uses: "rrggbb", or "rrggbb@0.30" when not opaque.
function theme.format_color(color)
  local function byte(v) return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5) end
  local out = string.format("%02x%02x%02x", byte(color[1]), byte(color[2]), byte(color[3]))
  local a = color[4] or 1
  if a < 1 then out = out .. string.format("@%.2f", a) end
  return out
end

local function rgb_to_hsl(c)
  local r, g, b = c[1], c[2], c[3]
  local max, min = math.max(r, g, b), math.min(r, g, b)
  local l = (max + min) / 2
  if max == min then return 0, 0, l end
  local d = max - min
  local s = l > 0.5 and d / (2 - max - min) or d / (max + min)
  local h
  if max == r then h = (g - b) / d + (g < b and 6 or 0)
  elseif max == g then h = (b - r) / d + 2
  else h = (r - g) / d + 4 end
  return h / 6, s, l
end

local function hsl_to_rgb(h, s, l, a)
  if s == 0 then return { l, l, l, a or 1 } end
  local function hue(p, q, t)
    if t < 0 then t = t + 1 end
    if t > 1 then t = t - 1 end
    if t < 1 / 6 then return p + (q - p) * 6 * t end
    if t < 1 / 2 then return q end
    if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
    return p
  end
  local q = l < 0.5 and l * (1 + s) or l + s - l * s
  local p = 2 * l - q
  return { hue(p, q, h + 1 / 3), hue(p, q, h), hue(p, q, h - 1 / 3), a or 1 }
end

local function clamp01(v) return math.max(0, math.min(1, v)) end

-- `color` with its HSL lightness moved by `dl`.
local function shift(color, dl)
  local h, s, l = rgb_to_hsl(color)
  return hsl_to_rgb(h, s, clamp01(l + dl), color[4])
end

local function worst_on(fg, palette, surfaces)
  local worst = math.huge
  for _, name in ipairs(surfaces) do
    local ratio = theme.contrast(fg, palette[name])
    if ratio < worst then worst = ratio end
  end
  return worst
end

-- Move `color` by lightness, `direction` +1 lighter or -1 darker, until `ok(candidate)`.
-- Returns the colour that passes, or nil when the end of the range is reached first.
local function walk(color, direction, ok)
  local h, s, l = rgb_to_hsl(color)
  for _ = 1, 400 do
    local candidate = hsl_to_rgb(h, s, l, color[4])
    if ok(candidate) then return candidate end
    if (direction > 0 and l >= 1) or (direction < 0 and l <= 0) then return nil end
    l = clamp01(l + direction * 0.0025)
  end
  return nil
end

local function lighter_than(fg, palette, surfaces)
  local sum = 0
  for _, name in ipairs(surfaces) do sum = sum + theme.luminance(palette[name]) end
  return theme.luminance(fg) >= sum / #surfaces
end

local DEFAULTS = {
  dark = { ok = "6ee7b7", warn = "e5b567", bad = "ef7a7a", info = "7db3f0", violet = "b9a3f0" },
  light = { ok = "0d7d5e", warn = "966411", bad = "b03a3a", info = "1f6fb2", violet = "6b4fb3" },
}

-- Hold every pair of `theme.text_pairs` to `need` + 0.1, moving text first and the surface only
-- when the text cannot get there. Records what moved in `notes`.
local function settle(palette, need, notes)
  local function fix_text(name, surfaces, target)
    local fg = palette[name]
    if worst_on(fg, palette, surfaces) >= target then return true end
    local away = lighter_than(fg, palette, surfaces) and 1 or -1
    local ok = function(c) return worst_on(c, palette, surfaces) >= target end
    local moved = walk(fg, away, ok)
    if moved then
      palette[name] = moved
      notes[#notes + 1] = name .. " " .. theme.format_color(fg) .. " -> " .. theme.format_color(moved)
      return true
    end
    return false
  end
  local function fix_surface(text_name, surface, target)
    local fg, bg = palette[text_name], palette[surface]
    if theme.contrast(fg, bg) >= target then return true end
    local away = theme.luminance(bg) > theme.luminance(fg) and 1 or -1
    local moved = walk(bg, away, function(c) return theme.contrast(fg, c) >= target end)
      or walk(bg, -away, function(c) return theme.contrast(fg, c) >= target end)
    if moved then
      palette[surface] = moved
      notes[#notes + 1] = surface .. " " .. theme.format_color(bg) .. " -> " .. theme.format_color(moved)
      return true
    end
    return false
  end
  for _ = 1, 3 do
    for _, entry in ipairs(theme.text_pairs) do
      local target = (entry.large and 3 or need) + 0.1
      local floor = entry.large and 3 or need
      for _, name in ipairs(entry.text) do
        if palette[name] and worst_on(palette[name], palette, entry.on) < floor then
          if not fix_text(name, entry.on, target) then
            for _, surface in ipairs(entry.on) do fix_surface(name, surface, target) end
          end
          -- The last resort: text the other way (dark text on a surface that is mid-grey).
          if worst_on(palette[name], palette, entry.on) < floor then
            local fg = palette[name]
            local back = walk(fg, lighter_than(fg, palette, entry.on) and -1 or 1,
              function(c) return worst_on(c, palette, entry.on) >= target end)
            if back then
              palette[name] = back
              notes[#notes + 1] = name .. " " .. theme.format_color(fg) .. " -> " .. theme.format_color(back)
            end
          end
        end
      end
    end
  end
end

-- The full palette for a checked definition (colours as strings). Returns palette, notes.
local function derive(def)
  local given = {}
  for _, key in ipairs(theme.keys) do
    if def[key] ~= nil then given[key] = assert(theme.parse_color(def[key])) end
  end
  local dark = def.kind == "dark"
  local bg, ink, accent = given.bg, given.ink, given.accent
  local p = {}
  local steps = dark
    and { sunk = -0.025, panel = 0.025, panel2 = 0.045, raised = 0.075, hover = 0.06, press = 0.1,
          line = 0.1, line_strong = 0.19 }
    or { sunk = -0.05, panel = 0.02, panel2 = -0.02, raised = 0.03, hover = -0.03, press = -0.065,
         line = -0.12, line_strong = -0.22 }
  for name, dl in pairs(steps) do p[name] = shift(bg, dl) end
  p.bg, p.ink, p.accent = bg, ink, accent
  p.ink_dim = theme.mix(ink, bg, 0.2)
  p.mute = theme.mix(ink, bg, 0.38)
  p.faint = theme.mix(ink, bg, 0.5)
  p.accent_ink = dark and theme.mix(accent, { 0, 0, 0, 1 }, 0.88) or { 1, 1, 1, 1 }
  for name, text in pairs(DEFAULTS[def.kind]) do p[name] = hex(text) end
  p.sel = tint(accent, dark and 0.30 or 0.22)
  p.shadow = dark and { 0, 0, 0, 0.45 } or tint(theme.mix(ink, { 0, 0, 0, 1 }, 0.5), 0.18)
  p.overlay = dark and tint(theme.mix(bg, { 0, 0, 0, 1 }, 0.6), 0.55) or tint(theme.mix(ink, { 0, 0, 0, 1 }, 0.3), 0.35)
  for key, color in pairs(given) do p[key] = color end

  local need = def.need or 4.5
  local notes = {}
  settle(p, need, notes)
  -- Two grey levels that read as one are one level: a derived `mute` stays clearly stronger.
  if not given.mute then
    local surfaces = theme.text_pairs[1].on
    local target = worst_on(p.faint, p, surfaces) + 0.75
    if worst_on(p.mute, p, surfaces) < target then
      local away = lighter_than(p.mute, p, surfaces) and 1 or -1
      local moved = walk(p.mute, away, function(c) return worst_on(c, p, surfaces) >= target end)
      if moved then p.mute = moved end
    end
  end
  return p, notes
end

local Content = require("modules.core.content")

local function schema()
  local fields = {
    name = "string",
    kind = { type = "string", one_of = { "dark", "light" } },
    need = { type = "number", optional = true, min = 3, max = 21 },
  }
  local seed = { bg = true, ink = true, accent = true }
  for _, key in ipairs(theme.keys) do fields[key] = { type = "string", optional = not seed[key] } end
  return {
    fields = fields,
    check = function(def)
      for _, key in ipairs(theme.keys) do
        if def[key] ~= nil then
          local ok, why = theme.parse_color(def[key])
          if not ok then return false, key .. ": " .. why end
        end
      end
      return true
    end,
  }
end

local function new_store()
  return Content.new():kind("theme", schema())
end

--- A full palette from a theme definition (the table a theme file returns): checked, the
--- missing colours derived from `bg`, `ink` and `accent`, every text pair held to `need`.
--- Returns palette, notes (what was moved to pass: { "mute 6a7585 -> 5b6676" ... }), or nil and
--- a message naming the bad field.
function theme.define(spec, id)
  local def, errors = new_store():add("theme", id or "theme", spec)
  if not def then return nil, Content.format(errors) end
  return derive(def)
end

-- The registry: palettes by id (`theme.palettes`) and what `theme.list` reports, in order.
-- Module state by design: a theme is chosen by id from anywhere, as `palette = "dark"` always was.
theme.palettes = {}
local entries, order = {}, {}

local function store(id, def, palette)
  if not entries[id] then order[#order + 1] = id end
  entries[id] = { id = id, name = def.name, kind = def.kind, need = def.need }
  theme.palettes[id] = palette
  return palette
end

--- Register a theme from a definition table (see `theme.define`). A program adds its own this
--- way; registering an id again replaces it in place. Returns the palette, or nil and why.
function theme.register(id, spec)
  assert(type(id) == "string" and id ~= "", "theme.register needs an id")
  local palette, why = theme.define(spec, id)
  if not palette then return nil, why end
  return store(id, spec, palette)
end

--- Forget a registered theme (a program's, when its file is removed or before a test ends).
--- Returns true if there was one.
function theme.unregister(id)
  if not entries[id] then return false end
  entries[id] = nil
  theme.palettes[id] = nil
  for index, name in ipairs(order) do
    if name == id then table.remove(order, index) break end
  end
  return true
end

local function default_fs()
  local Fs = require("modules.core.fs")
  if love and love.filesystem and love.filesystem.getDirectoryItems then return Fs.love() end
  return nil
end

-- Load a folder of theme files; `first` lists ids to register before the rest (which go by id).
local function load_dir(dir, fs, first)
  local content = new_store()
  content:load_dir("theme", dir, fs)
  local ids, seen = {}, {}
  for _, id in ipairs(first or {}) do
    if content:has("theme", id) then ids[#ids + 1] = id seen[id] = true end
  end
  for _, id in ipairs(content:ids("theme")) do
    if not seen[id] then ids[#ids + 1] = id end
  end
  for _, id in ipairs(ids) do
    local def = content:get("theme", id)
    store(id, def, (derive(def)))
  end
  local errors = content:errors()
  return ids, #errors > 0 and Content.format(errors) or nil
end

--- Register every `*.lua` theme file in `dir` (the id is the file name), in id order. `fs` is a
--- `modules.core.fs` filesystem, LÖVE's by default. Returns the ids registered, and a message
--- listing the files refused (nil when none was): a bad file does not stop the rest.
function theme.register_dir(dir, fs)
  fs = fs or default_fs()
  assert(fs, "theme.register_dir needs a filesystem outside LÖVE: pass require(\"modules.core.fs\").memory{...}")
  return load_dir(dir, fs)
end

--- The registered themes, built-ins first in `theme.builtin` order, then the rest in the order
--- they were registered: { { id, name, kind }... }. A fresh list each call.
function theme.list()
  local out = {}
  for index, id in ipairs(order) do
    local entry = entries[id]
    out[index] = { id = id, name = entry.name, kind = entry.kind }
  end
  return out
end

--- What `theme.list` says about one theme ({ id, name, kind, need }), or nil.
function theme.info(id)
  local entry = entries[id]
  if not entry then return nil end
  return { id = entry.id, name = entry.name, kind = entry.kind, need = entry.need }
end

-- The built-ins through LÖVE's filesystem, or, outside LÖVE (or a LÖVE rooted elsewhere), read
-- through `package.path`.
local function builtin_fs()
  local fs = default_fs()
  if fs and fs.is_dir(theme.builtin_dir) then return fs end
  local Fs = require("modules.core.fs")
  local files = {}
  for _, id in ipairs(theme.builtin) do
    local path = package.searchpath and package.searchpath("modules.core.themes." .. id, package.path)
    local handle = path and io.open(path, "rb")
    if handle then
      files[theme.builtin_dir .. "/" .. id .. ".lua"] = handle:read("*a")
      handle:close()
    end
  end
  return Fs.memory(files)
end

--: Type sizes before scaling. A desktop toolkit needs about six.
theme.font_sizes = { tiny = 11, small = 12, body = 14, ui = 15, title = 17, big = 21 }

--: A 4px grid. Named so a layout reads as rhythm rather than arithmetic.
theme.space_base = { xs = 4, sm = 8, md = 12, lg = 16, xl = 24, xxl = 32 }

--: The faces to try, in order, when no explicit font file is given. Missing files are not
--: an error: `new_font` is always the fallback, so a toolkit never fails to start because a
--: laptop lacks Menlo.
theme.font_candidates = {
  "assets/fonts/Inter-Regular.ttf",
  "/usr/share/fonts/truetype/inter/Inter-Regular.ttf",
  "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
  "/usr/share/fonts/TTF/DejaVuSans.ttf",
  "/System/Library/Fonts/SFNS.ttf",
  "/System/Library/Fonts/Helvetica.ttc",
  "C:/Windows/Fonts/segoeui.ttf",
  "C:/Windows/Fonts/arial.ttf",
}

--- Faces tried, in order, for codepoints the primary face does not cover. LÖVE 11.4+ has
--- `Font:setFallbacks`, which consults these before drawing a tofu box. Missing or
--- unloadable faces (bitmap-only emoji at a text size, for example) are skipped.
theme.fallback_candidates = {
  "/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoSansHebrew-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoSansBengali-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoSansThai-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoLoopedThai-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
  "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
  "/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf",
  "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf",
  "/System/Library/Fonts/PingFang.ttc",
  "/System/Library/Fonts/Apple Color Emoji.ttc",
  "C:/Windows/Fonts/msyh.ttc",
  -- Stock Windows faces for the scripts Segoe UI lacks. Without these, Thai and Devanagari
  -- drew as boxes. Nirmala UI is a .ttc from Windows 10, a .ttf on 8.1; Mangal is Windows 7.
  "C:/Windows/Fonts/Nirmala.ttc",
  "C:/Windows/Fonts/Nirmala.ttf",
  "C:/Windows/Fonts/mangal.ttf",
  "C:/Windows/Fonts/LeelawUI.ttf",
  "C:/Windows/Fonts/tahoma.ttf",
  "C:/Windows/Fonts/YuGothR.ttc",
  "C:/Windows/Fonts/malgun.ttf",
  "C:/Windows/Fonts/ebrima.ttf",
  "C:/Windows/Fonts/seguiemj.ttf",
  "C:/Windows/Fonts/seguisym.ttf",
}

local function scale_table(source, factor)
  local out = {}
  for key, value in pairs(source) do out[key] = math.floor(value * factor + 0.5) end
  return out
end

local function load_face(backend, path, size)
  if path then
    local handle = backend.load_font and backend.load_font(path, size)
    if handle then return handle end
    if backend.load_font_file then return backend.load_font_file(path, size) end
    local bytes = backend.file_bytes and backend.file_bytes(path)
    if bytes then
      local ok, font = pcall(backend.load_font_bytes, bytes, size)
      if ok and font then return font end
    end
  end
  -- A missing candidate must not stop the list: the caller tries the next one and only falls
  -- back to the host's built-in face when none of them load.
  return nil
end

--- Build a theme table.
---   backend   the installed backend (needed to load fonts)
---   palette   a theme id ("dark", "light", any id in `theme.list()`) or a palette table
---   scale     logical-to-device scale for type and spacing (default 1)
---   font      a font file path, or false to always use the backend's built-in face
---   density   "normal" (default) | "touch": rows and controls at least 44 px (at scale 1),
---             a wider splitter gutter and a larger touch hit slop -- for fingers
function theme.build(opts)
  opts = opts or {}
  local backend = assert(opts.backend, "theme.build: a backend is required")
  local scale = opts.scale or 1
  local palette = opts.palette
  if type(palette) == "string" or palette == nil then
    palette = theme.palettes[palette or "dark"]
  end
  assert(palette, "theme.build: unknown palette " .. tostring(opts.palette))

  local built = {
    scale = scale,
    color = palette,
    space = scale_table(theme.space_base, scale),
    radius = math.floor(5 * scale + 0.5),
    radius_sm = math.floor(3 * scale + 0.5),
    hairline = math.max(1, math.floor(scale)),
    font = {},
    row = math.floor(26 * scale + 0.5),
    control = math.floor(30 * scale + 0.5),
    gutter = math.floor(8 * scale + 0.5),
    -- The smallest thing a finger can hit reliably (Apple HIG 44pt, Material 48dp).
    target = math.floor(44 * scale + 0.5),
    -- The smallest control a pointer should be asked to hit (WCAG 2.2 target size, 24 px);
    -- `target` under the touch density. `Testkit.exercise` reports anything smaller.
    min_target = math.floor(24 * scale + 0.5),
    -- How far outside a control a finger may land and still mean it (touch input only).
    touch_slop = math.floor(8 * scale + 0.5),
    density = "normal",
  }
  if opts.density == "touch" then
    built.density = "touch"
    built.row = math.floor(44 * scale + 0.5)
    built.control = math.floor(44 * scale + 0.5)
    built.gutter = math.floor(16 * scale + 0.5)
    built.touch_slop = math.floor(12 * scale + 0.5)
    built.min_target = built.target
  end

  for name, size in pairs(theme.font_sizes) do
    local px = math.floor(size * scale + 0.5)
    local face = nil
    if opts.font ~= false then
      face = load_face(backend, opts.font, px)
    end
    if not face then
      if opts.font == false then
        face = backend.new_font(px)
      else
        for _, candidate in ipairs(opts.font_candidates or theme.font_candidates) do
          face = load_face(backend, candidate, px)
          if face then break end
        end
        face = face or backend.new_font(px)
      end
    end
    if face and face.setFallbacks and opts.fallbacks ~= false then
      local fallbacks = {}
      local seen = {}
      for _, candidate in ipairs(opts.fallback_candidates or theme.fallback_candidates) do
        if candidate ~= opts.font and not seen[candidate] then
          seen[candidate] = true
          local fallback = load_face(backend, candidate, px)
          if fallback and fallback ~= face then fallbacks[#fallbacks + 1] = fallback end
        end
      end
      if #fallbacks > 0 then pcall(face.setFallbacks, face, unpack(fallbacks)) end
    end
    built.font[name] = face
  end

  built.font.mono = built.font.body
  -- What it was built from, less the scale, so `theme.rescale` can build it again.
  built.options = {
    palette = palette, font = opts.font, fallbacks = opts.fallbacks, density = opts.density,
    font_candidates = opts.font_candidates, fallback_candidates = opts.fallback_candidates,
  }
  -- Widgets say `t.alpha(color, a)`: the built theme carries the helpers so a themed
  -- widget never needs a second import.
  built.alpha = theme.alpha
  built.mix = theme.mix
  return built
end

--- Copies onto `rebuilt` every top-level field of `old` that the build did not produce (an
--- program-set `transition = 0`, a program's own key), so a rebuild keeps what the program put there.
--- Fields the build derives (fonts, spacing, colours) are the rebuilt ones. Returns `rebuilt`.
function theme.carry(old, rebuilt)
  for key, value in pairs(old or {}) do
    if rebuilt[key] == nil then rebuilt[key] = value end
  end
  return rebuilt
end

--- The same theme at another scale: fonts, spacing and sizes rebuilt from the options it
--- was built with. A hand-made theme table without `options` keeps only its palette. Fields
--- the program set on it that the build does not produce (`transition`) carry over.
function theme.rescale(built, backend, scale)
  local opts = {}
  for key, value in pairs(built.options or { palette = built.color }) do opts[key] = value end
  opts.backend = backend
  opts.scale = scale
  return theme.carry(built, theme.build(opts))
end

--- The scale for a window, from a scaling spec. Pure: a number in, a number out.
---   width, height   a reference resolution (the size the UI was designed at); without
---                   one the window does not enter into it and the base is 1
---   min, max        clamp on the window factor (defaults 0 and math.huge)
---   user            a player's UI-scale setting, multiplied after the clamp (default 1)
---   dpi             true: multiply by the `dpi` argument (the backend's `dpi()`)
---   step            quantum the result is rounded to (default 0.05), so a drag-resize
---                   rebuilds the fonts a few times rather than every pixel
--- s = clamp(min(W / width, H / height), min, max) * user * (dpi and dpi or 1)
function theme.fit_scale(spec, window_w, window_h, dpi)
  spec = spec or {}
  local s = 1
  if spec.width and spec.height and window_w and window_h then
    s = math.min(window_w / spec.width, window_h / spec.height)
    s = math.max(spec.min or 0, math.min(spec.max or math.huge, s))
  end
  s = s * (spec.user or 1)
  if spec.dpi then s = s * (dpi or 1) end
  local step = spec.step or 0.05
  if step > 0 then s = math.floor(s / step + 0.5) / (1 / step) end
  return math.max(step > 0 and step or 0.01, s)
end

-- -- contrast --------------------------------------------------------------

--: The text colours the widgets draw, and the surfaces they draw them on: what `check_contrast`
--: holds to WCAG AA. `large = true` on an entry holds it to the large-text 3:1 instead of 4.5:1.
theme.text_pairs = {
  -- Body text on every surface; `mute` on `sunk` is also a progress bar's label off its fill.
  { text = { "ink", "ink_dim", "mute", "faint" }, on = { "bg", "panel", "panel2", "raised", "sunk" } },
  { text = { "ok", "warn", "bad", "info" }, on = { "bg", "panel", "panel2" } },
  -- Primary and danger buttons, and a progress bar's label where it lies over the fill.
  { text = { "accent_ink" }, on = { "accent", "bad" } },
}

local function channel(value)
  if value <= 0.03928 then return value / 12.92 end
  return ((value + 0.055) / 1.055) ^ 2.4
end

--- The relative luminance of an {r, g, b} colour (components 0..1), as WCAG 2 defines it:
--- 0 for black, 1 for white.
function theme.luminance(color)
  return 0.2126 * channel(color[1]) + 0.7152 * channel(color[2]) + 0.0722 * channel(color[3])
end

--- The WCAG contrast ratio of two opaque colours, from 1 (the same) to 21 (black on white).
function theme.contrast(a, b)
  local la, lb = theme.luminance(a), theme.luminance(b)
  if la < lb then la, lb = lb, la end
  return (la + 0.05) / (lb + 0.05)
end

--- Check a palette's text-on-surface pairs against WCAG AA: 4.5:1 for body text, 3:1 for large.
--- `palette` is an id ("dark"), a palette table or a built theme; `pairs` defaults to
--- `theme.text_pairs`; `need` replaces 4.5 for body text (default: the registered theme's own
--- `need` when `palette` is an id, else 4.5). A colour the palette lacks is skipped. Returns
--- { ok, checked, worst = { text, on, ratio }, failures = { { text, on, ratio, need }... } },
--- failures worst first; ratios are rounded to two places.
function theme.check_contrast(palette, pairs, need)
  if type(palette) == "string" then
    need = need or (entries[palette] and entries[palette].need)
    palette = assert(theme.palettes[palette], "theme: unknown palette " .. palette)
  end
  if palette.color then palette = palette.color end
  local report = { ok = true, checked = 0, failures = {} }
  for _, entry in ipairs(pairs or theme.text_pairs) do
    local wanted = entry.large and 3 or need or 4.5
    for _, text_name in ipairs(entry.text) do
      for _, surface in ipairs(entry.on) do
        local fg, bg = palette[text_name], palette[surface]
        if fg and bg then
          report.checked = report.checked + 1
          local ratio = theme.contrast(fg, bg)
          if not report.worst or ratio < report.worst.ratio then
            report.worst = { text = text_name, on = surface, ratio = ratio }
          end
          if ratio < wanted then
            report.failures[#report.failures + 1] = { text = text_name, on = surface,
              ratio = math.floor(ratio * 100 + 0.5) / 100, need = wanted }
          end
        end
      end
    end
  end
  if report.worst then report.worst.ratio = math.floor(report.worst.ratio * 100 + 0.5) / 100 end
  table.sort(report.failures, function(a, b) return a.ratio < b.ratio end)
  report.ok = #report.failures == 0
  return report
end

function theme.alpha(color, alpha)
  return tint(color, alpha)
end

--- Linear blend, used for hover and press states. A widget that jumps from one colour to
--- another looks broken; a widget that fades looks intentional.
function theme.mix(from, to, t)
  t = math.max(0, math.min(1, t or 0))
  return {
    from[1] + (to[1] - from[1]) * t,
    from[2] + (to[2] - from[2]) * t,
    from[3] + (to[3] - from[3]) * t,
    (from[4] or 1) + ((to[4] or 1) - (from[4] or 1)) * t,
  }
end

-- The built-in themes. A broken built-in is a toolkit bug, so it stops the load loudly.
do
  local _, problems = load_dir(theme.builtin_dir, builtin_fs(), theme.builtin)
  if problems then error("theme: a built-in theme file was refused:\n" .. problems) end
  for _, id in ipairs(theme.builtin) do
    if not theme.palettes[id] then error("theme: the built-in theme " .. id .. " is missing (" .. theme.builtin_dir .. ")") end
  end
end

return theme
