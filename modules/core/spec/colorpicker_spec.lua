local helpers = require("modules.core.spec.helpers")
local colorpicker = require("modules.core.colorpicker")
local rect = require("modules.core.rect")

local function make(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    a.color, a.changed = colorpicker.widget(ui, {
      id = "accent", rect = rect.new(10, 10, 200, 32), value = a.color,
      label = "Accent", enabled = opts.enabled,
    })
  end, { program = program })
end

--- A screen with the popup already open, one frame after the click that opened it.
local function opened(program, opts)
  local s = make(program, opts)
  s:frame()
  s:click("accent")
  return s
end

local function hsv_of(color)
  return colorpicker.rgb_to_hsv(color[1], color[2], color[3])
end

return function(t)
  -- -- pure colour maths --------------------------------------------------

  t.test("a hex round-trips through a colour table", function()
    for _, hex in ipairs({ "#000000", "#ffffff", "#6ee7b7", "#123456", "#ff8800", "#0a0b0c" }) do
      local r, g, b = colorpicker.from_hex(hex)
      t.ok(r ~= nil, "from_hex accepts " .. hex)
      t.eq(colorpicker.to_hex({ r, g, b }), hex, "to_hex gives back " .. hex)
    end
  end)

  t.test("from_hex forgives the hash and rejects what is not a colour", function()
    local r, g, b = colorpicker.from_hex("ff0000")
    t.near(r, 1, 0.001)
    t.near(g, 0, 0.001)
    t.near(b, 0, 0.001)
    local sr, sg, sb = colorpicker.from_hex("#0f0")
    t.near(sr, 0, 0.001)
    t.near(sg, 1, 0.001)
    t.near(sb, 0, 0.001)
    t.eq(colorpicker.from_hex("nope"), nil)
    t.eq(colorpicker.from_hex("#12345"), nil)
    t.eq(colorpicker.from_hex("#1234567"), nil)
    t.eq(colorpicker.from_hex(""), nil)
    t.eq(colorpicker.from_hex(nil), nil)
  end)

  t.test("hsv and rgb round-trip, greys and black included", function()
    local cases = {
      { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 1, 1, 1 },
      { 0.5, 0.5, 0.5 }, { 0, 0, 0 }, { 0.2, 0.5, 0.9 }, { 0.99, 0.01, 0.4 },
    }
    for _, case in ipairs(cases) do
      local r, g, b = case[1], case[2], case[3]
      local h, s, v = colorpicker.rgb_to_hsv(r, g, b)
      t.ok(h >= 0 and h <= 1, "hue stays in 0..1")
      t.ok(s >= 0 and s <= 1, "saturation stays in 0..1")
      t.ok(v >= 0 and v <= 1, "value stays in 0..1")
      local rr, gg, bb = colorpicker.hsv_to_rgb(h, s, v)
      local label = "round trip of {" .. r .. ", " .. g .. ", " .. b .. "}"
      t.near(rr, r, 0.01, label)
      t.near(gg, g, 0.01, label)
      t.near(bb, b, 0.01, label)
    end
  end)

  t.test("grey has no hue and black has no saturation", function()
    local h, s, v = colorpicker.rgb_to_hsv(0.5, 0.5, 0.5)
    t.near(h, 0, 0.001, "a grey reports hue 0")
    t.near(s, 0, 0.001, "a grey reports no saturation")
    t.near(v, 0.5, 0.001)
    local bh, bs, bv = colorpicker.rgb_to_hsv(0, 0, 0)
    t.near(bs, 0, 0.001, "black has no saturation, not a division by zero")
    t.near(bv, 0, 0.001)
    local rh, rs, rv = colorpicker.rgb_to_hsv(0.5, 0.5, 0.5)
    local r, g, b = colorpicker.hsv_to_rgb(rh, rs, rv)
    t.near(r, 0.5, 0.01)
    t.near(g, 0.5, 0.01)
    t.near(b, 0.5, 0.01)
    local br, bg, bb = colorpicker.hsv_to_rgb(0.66, 0, 0)
    t.near(br, 0, 0.001, "value 0 is black whatever the hue")
    t.near(bg, 0, 0.001)
    t.near(bb, 0, 0.001)
  end)

  t.test("hue wraps instead of clipping", function()
    local r, g, b = colorpicker.hsv_to_rgb(1, 1, 1)
    t.near(r, 1, 0.001, "hue 1 is hue 0")
    t.near(g, 0, 0.001)
    t.near(b, 0, 0.001)
    local wr, wg, wb = colorpicker.hsv_to_rgb(-0.25, 1, 1)
    local pr, pg, pb = colorpicker.hsv_to_rgb(0.75, 1, 1)
    t.near(wr, pr, 0.001, "-0.25 wraps to the same place as 0.75")
    t.near(wg, pg, 0.001)
    t.near(wb, pb, 0.001)
  end)

  -- -- the control --------------------------------------------------------

  t.test("the closed control shows the hex and opens a capturing popup", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = make(program)
    s:frame()
    t.ok(not s.ui:layer_open("colorpicker:accent"))
    local painted = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == colorpicker.to_hex(program.color) then painted = true end
    end
    t.ok(painted, "the control prints the colour as a hex")

    s:click("accent")
    t.ok(s.ui:layer_open("colorpicker:accent"), "the popup is open")
    for _, id in ipairs({ "accent:sv", "accent:hue", "accent:hex" }) do
      t.ok(s:zone(id) ~= nil, "zone " .. id .. " exists")
    end
  end)

  t.test("the popup is painted above the content that follows the form", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = helpers.screen(function(ui, a)
      a.color, a.changed = colorpicker.widget(ui, {
        id = "accent", rect = rect.new(10, 10, 200, 32), value = a.color,
      })
      -- A pane drawn after the form: the popup must still land on top of it.
      ui.backend.set_color({ 0.2, 0.2, 0.2, 1 })
      ui.backend.rect("fill", 0, 300, 400, 200)
    end, { program = program })
    s:frame()
    s:click("accent")
    s.backend.clear_log()
    s:frame()
    local body_at, marker_at = nil, nil
    for index, op in ipairs(s.backend.log) do
      if op.op == "rect" and op.mode == "fill" and op.y == 300 then body_at = index end
      if op.op == "circle" then marker_at = index end
    end
    t.ok(body_at ~= nil, "the body was drawn")
    t.ok(marker_at ~= nil, "the saturation marker was drawn")
    t.ok(marker_at > body_at, "the popup is painted after the body")
  end)

  -- -- the square and the bar ---------------------------------------------

  t.test("a click in the saturation square changes the colour and reports it", function()
    local program = { color = { 0.4, 0.9, 0.7, 0.6 } }
    local s = opened(program)
    local before = colorpicker.to_hex(program.color)
    local zone = s:zone("accent:sv")
    -- The bottom-left corner of the square: fully unsaturated and fully dark.
    s:click_at(zone.rect.x + 1, zone.rect.y + zone.rect.h - 1)
    t.eq(program.changed, true, "the gesture reports a change")
    t.ok(colorpicker.to_hex(program.color) ~= before, "the colour moved")
    local _, saturation, brightness = hsv_of(program.color)
    t.ok(saturation < 0.1, "the left edge is unsaturated: " .. saturation)
    t.ok(brightness < 0.1, "the bottom edge is dark: " .. brightness)
    t.near(program.color[4], 0.6, 0.001, "the incoming alpha survives")
    s:frame()
    t.eq(program.changed, false, "a frame with no gesture reports no change")
  end)

  t.test("a click on the hue bar moves the hue and keeps saturation", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = opened(program)
    local _, before_s, before_v = hsv_of(program.color)
    local zone = s:zone("accent:hue")
    s:click_at(zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h * 0.17)
    t.eq(program.changed, true)
    local hue, saturation, brightness = hsv_of(program.color)
    t.near(hue, 0.17, 0.05, "the hue follows the bar")
    t.near(saturation, before_s, 0.05, "saturation is untouched by a hue pick")
    t.near(brightness, before_v, 0.05, "brightness is untouched by a hue pick")
  end)

  t.test("dragging inside the square keeps reporting changes", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = opened(program)
    local zone = s:zone("accent:sv")
    local y = zone.rect.y + zone.rect.h / 2
    s:move(zone.rect.x + zone.rect.w * 0.2, y)
    s:down(zone.rect.x + zone.rect.w * 0.2, y)
    s:frame()
    local first = colorpicker.to_hex(program.color)
    s:move(zone.rect.x + zone.rect.w * 0.9, y)
    s:frame()
    t.ok(colorpicker.to_hex(program.color) ~= first, "the colour follows the drag")
    t.eq(program.changed, true)
    s:up(zone.rect.x + zone.rect.w * 0.9, y)
    s:frame()
  end)

  -- -- the hex field ------------------------------------------------------

  t.test("a hex typed into the field and entered becomes the colour", function()
    local program = { color = { 0.4, 0.9, 0.7, 0.6 } }
    local s = opened(program)
    s:click("accent:hex")
    t.eq(s.ui.focus, "accent:hex", "the field takes the keyboard")
    s:key("a", { ctrl = true })
    s:type("ff8800")
    s:key("enter")
    t.eq(program.changed, true, "the entry is applied on the frame Enter arrives")
    t.eq(colorpicker.to_hex(program.color), "#ff8800")
    t.near(program.color[4], 0.6, 0.001, "the incoming alpha survives an entry")
    t.ok(s.ui:layer_open("colorpicker:accent"), "the popup stays open to keep tweaking")
  end)

  t.test("a half-typed hex is not applied and is not wiped", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = opened(program)
    s:click("accent:hex")
    s:key("a", { ctrl = true })
    s:type("zz")
    s:key("enter")
    s:frame()
    t.eq(colorpicker.to_hex(program.color), colorpicker.to_hex({ 0.4, 0.9, 0.7, 1 }),
      "an unparseable entry leaves the colour alone")
    local state = s.ui:state("accent:hex")
    t.eq(state.edit.text, "zz", "the field keeps what was typed")
  end)

  -- -- closing ------------------------------------------------------------

  t.test("escape closes the popup without changing the colour", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = opened(program)
    local before = colorpicker.to_hex(program.color)
    s:key("esc")
    t.ok(not s.ui:layer_open("colorpicker:accent"))
    t.eq(colorpicker.to_hex(program.color), before)
    t.eq(program.changed, false)
  end)

  t.test("a click outside closes the popup without changing the colour", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = opened(program)
    local before = colorpicker.to_hex(program.color)
    s:click_at(600, 500)
    t.ok(not s.ui:layer_open("colorpicker:accent"))
    t.eq(colorpicker.to_hex(program.color), before)
  end)

  -- -- disabled -----------------------------------------------------------

  t.test("a disabled picker neither opens nor reports a change", function()
    local program = { color = { 0.4, 0.9, 0.7, 1 } }
    local s = make(program, { enabled = false })
    s:frame()
    local zone = s:zone("accent")
    t.ok(zone ~= nil, "the control is still a zone, so it can be described")
    t.eq(zone.disabled, true)
    s:click("accent")
    t.ok(not s.ui:layer_open("colorpicker:accent"), "a disabled control does not open")
    t.eq(s:zone("accent:sv"), nil, "and registers no popup zones")
    t.eq(program.changed, false)
  end)
end
