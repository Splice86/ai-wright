-- Themes as data files: the six built-ins, seeds-only definitions, refusals, register_dir and list.
local theme = require("modules.core.theme")
local Fs = require("modules.core.fs")

local SURFACES = { "bg", "panel", "panel2", "raised", "sunk" }

local function worst(palette, name)
  local low = math.huge
  for _, surface in ipairs(SURFACES) do low = math.min(low, theme.contrast(palette[name], palette[surface])) end
  return low
end

local function describe(report)
  local parts = {}
  for _, failure in ipairs(report.failures) do
    parts[#parts + 1] = string.format("%s on %s %.2f:1 (needs %g)", failure.text, failure.on, failure.ratio, failure.need)
  end
  return table.concat(parts, ", ")
end

return function(t)
  t.test("theme.list gives the six built-ins first, in their defined order, with names and kinds", function()
    local list = theme.list()
    local ids, names, kinds = {}, {}, {}
    for index = 1, 6 do
      ids[index], names[index], kinds[index] = list[index].id, list[index].name, list[index].kind
    end
    t.eq(table.concat(ids, ","), "dark,light,midnight,ember,paper,contrast")
    t.eq(table.concat(names, ","), "Dark,Light,Midnight,Ember,Paper,High Contrast")
    t.eq(table.concat(kinds, ","), "dark,light,dark,dark,light,dark")
    list[1].name = "changed"
    t.eq(theme.list()[1].name, "Dark", "the list is a copy")
  end)

  t.test("theme.palettes.dark and .light are the same colours as before the move to files", function()
    t.eq(theme.format_color(theme.palettes.dark.bg), "11151b")
    t.eq(theme.format_color(theme.palettes.dark.accent), "6ee7b7")
    t.eq(theme.format_color(theme.palettes.dark.sel), "6ee7b7@0.30")
    t.eq(theme.format_color(theme.palettes.light.panel), "ffffff")
    t.eq(theme.format_color(theme.palettes.light.accent), "0e8564")
    for _, key in ipairs(theme.keys) do
      t.ok(theme.palettes.dark[key] and theme.palettes.light[key], "a palette lacks " .. key)
    end
    local built = theme.build({ backend = require("modules.core.backend").stub(), font = false, palette = "midnight" })
    t.eq(built.color, theme.palettes.midnight, "build takes any registered id")
  end)

  t.test("Light's two grey levels, mute and faint, are told apart", function()
    local light = theme.palettes.light
    t.ok(worst(light, "mute") >= worst(light, "faint") + 0.75,
      string.format("mute %.2f, faint %.2f", worst(light, "mute"), worst(light, "faint")))
  end)

  t.test("High Contrast holds body text to AAA, 7:1", function()
    t.eq(theme.info("contrast").need, 7)
    local report = theme.check_contrast("contrast")
    t.ok(report.ok, describe(report))
    t.ok(report.worst.ratio >= 7, "worst " .. report.worst.ratio)
    t.eq(#theme.check_contrast(theme.palettes.dark, nil, 7).failures > 0, true, "need = 7 is stricter than AA")
  end)

  t.test("colour strings: rrggbb, #rrggbb and @alpha read; anything else is refused with the format", function()
    local c = theme.parse_color("ff8000@0.5")
    t.near(c[1], 1, 1e-9)
    t.near(c[2], 128 / 255, 1e-9)
    t.eq(c[4], 0.5)
    t.eq(theme.parse_color("#000000")[4], 1)
    local bad, why = theme.parse_color("fff")
    t.eq(bad, nil)
    t.contains(why, "rrggbb")
    t.eq(theme.parse_color("000000@2"), nil, "alpha past 1")
    t.eq(theme.format_color(theme.parse_color("0a0b0c@0.25")), "0a0b0c@0.25")
  end)

  local function seeds_pass(label, spec)
    local palette, notes = theme.define(spec, label)
    t.ok(palette, tostring(notes))
    for _, key in ipairs(theme.keys) do t.ok(palette[key], label .. " derived no " .. key) end
    local report = theme.check_contrast(palette, nil, spec.need)
    t.ok(report.ok, label .. ": " .. describe(report))
    t.ok(worst(palette, "mute") >= worst(palette, "faint") + 0.7, label .. ": mute and faint read as one level")
    return palette, notes
  end

  t.test("seeds alone (bg, ink, accent) derive a full palette that passes, dark and light", function()
    local dark = seeds_pass("forest", { name = "Forest", kind = "dark", bg = "0f1a14", ink = "e4f0e8", accent = "4ade80" })
    t.ok(theme.luminance(dark.panel) > theme.luminance(dark.bg), "a dark theme's panels are lighter than its background")
    t.ok(theme.luminance(dark.sunk) < theme.luminance(dark.bg))
    t.ok(theme.luminance(dark.accent_ink) < 0.05, "dark text on a bright accent")
    local light = seeds_pass("rose", { name = "Rose", kind = "light", bg = "fbf5f6", ink = "2a1a1f", accent = "b4234f" })
    t.eq(theme.format_color(light.accent_ink), "ffffff")
    t.ok(theme.luminance(light.line) < theme.luminance(light.bg))
    local given = theme.define({ name = "X", kind = "dark", bg = "101010", ink = "f0f0f0", accent = "66ccff",
      warn = "ffcc00" })
    t.eq(theme.format_color(given.warn), "ffcc00", "a key given wins over the derived one")
  end)

  t.test("low-contrast seeds are nudged by lightness until every pair passes", function()
    local dark, notes = seeds_pass("murk", { name = "Murk", kind = "dark", bg = "303030", ink = "5a5a5a", accent = "404040" })
    t.ok(#notes > 0, "nothing was nudged")
    t.ok(theme.luminance(dark.ink) > theme.luminance(theme.hex("5a5a5a")), "the ink got lighter")
    local _, light_notes = seeds_pass("fog", { name = "Fog", kind = "light", bg = "c8c8c8", ink = "9a9a9a", accent = "b0d0ff" })
    t.ok(#light_notes > 0)
    seeds_pass("aaa", { name = "AAA", kind = "light", need = 7, bg = "ffffff", ink = "777777", accent = "3399ff" })
  end)

  t.test("a definition with a bad colour, a missing seed, a typo or a wrong kind is refused, by name", function()
    local base = { name = "Bad", kind = "dark", bg = "101010", ink = "f0f0f0", accent = "66ccff" }
    local function with(key, value)
      local spec = {}
      for k, v in pairs(base) do spec[k] = v end
      spec[key] = value
      return spec
    end
    local palette, why = theme.define(with("panel", "12345g"), "bad")
    t.eq(palette, nil)
    t.contains(why, "panel")
    t.contains(why, "12345g")
    _, why = theme.define(with("accent", nil), "bad")
    t.contains(why, "accent")
    t.contains(why, "missing")
    _, why = theme.define(with("acent", "66ccff"), "bad")
    t.contains(why, "acent")
    _, why = theme.define(with("kind", "sepia"), "bad")
    t.contains(why, "dark, light")
    _, why = theme.register("bad", with("bg", 0x101010))
    t.contains(why, "bg")
    t.eq(theme.palettes.bad, nil, "a refused theme is not registered")
  end)

  t.test("register_dir picks up a program's theme files after the built-ins; a bad file does not stop the rest", function()
    local fs = Fs.memory({
      ["mine/themes/sunset.lua"] = 'return { name = "Sunset", kind = "dark", bg = "1c1420", ink = "f6e8ef", accent = "ff8a5c" }',
      ["mine/themes/broken.lua"] = 'return { name = "Broken", kind = "dark", bg = "nope", ink = "ffffff", accent = "ff0000" }',
      ["mine/themes/abyss.lua"] = 'return { name = "Abyss", kind = "dark", bg = "02060a", ink = "d0e0f0", accent = "00b3b3" }',
      ["mine/themes/sneaky.lua"] = 'return { name = require("x"), kind = "dark", bg = "000000", ink = "ffffff", accent = "ff0000" }',
    })
    local ids, problems = theme.register_dir("mine/themes", fs)
    t.eq(table.concat(ids, ","), "abyss,sunset", "in id order")
    t.contains(problems, "broken")
    t.contains(problems, "nope")
    t.contains(problems, "sneaky")
    local list = theme.list()
    t.eq(#list, 8)
    t.eq(list[7].id, "abyss")
    t.eq(list[8].name, "Sunset")
    t.ok(theme.check_contrast("sunset").ok)
    -- Registering again replaces in place: same position, new colours.
    theme.register("abyss", { name = "Abyss 2", kind = "dark", bg = "000000", ink = "ffffff", accent = "00ffff" })
    t.eq(theme.list()[7].name, "Abyss 2")
    t.eq(theme.unregister("abyss"), true)
    t.eq(theme.unregister("sunset"), true)
    t.eq(theme.unregister("sunset"), false)
    t.eq(#theme.list(), 6)
    t.eq(theme.palettes.sunset, nil)
  end)
end
