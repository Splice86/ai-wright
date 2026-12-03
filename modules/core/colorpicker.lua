-- A colour picker: a swatch with a hex on it, and a popup with a saturation/value square,
-- a hue bar and a hex entry.
--
--   local color, changed = colorpicker.widget(ui, {
--     id = "accent", rect = r, value = { 0.4, 0.9, 0.7, 1 }, label = "Accent",
--   })
--
-- The colour maths is pure and exported (`rgb_to_hsv`, `hsv_to_rgb`, `to_hex`, `from_hex`),
-- because a conversion is the smallest thing a program needs from a picker and a palette editor
-- or a theme loader should not have to import the widget to get one.
--
-- The popup is a capturing layer drawn through `ui:defer`, exactly like the combo box: it
-- belongs over the panes drawn after the form. Interaction is decided in the widget *body*,
-- from the zones last frame registered, so a click on the square returns its new colour on
-- the frame it happens. Only painting happens in the layer -- plus the hex field, which is a
-- widget and must draw where it lives; its Enter is read in the body (see below) so the entry
-- still lands on the frame it was typed.

local field = require("modules.core.field")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local keyboard = require("modules.core.keyboard")

local colorpicker = {}

local floor = math.floor

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

-- -- colour maths ---------------------------------------------------------
-- Everything is 0..1: h, s, v, r, g, b. One scale, no 255s outside `to_hex`.

--- Red, green, blue (0..1) -> hue, saturation, value (0..1).
function colorpicker.rgb_to_hsv(r, g, b)
  r, g, b = clamp(r or 0, 0, 1), clamp(g or 0, 0, 1), clamp(b or 0, 0, 1)
  local high = math.max(r, g, b)
  local low = math.min(r, g, b)
  local span = high - low
  local h = 0
  if span > 0 then
    if high == r then h = ((g - b) / span) % 6
    elseif high == g then h = (b - r) / span + 2
    else h = (r - g) / span + 4 end
    h = h / 6
    if h < 0 then h = h + 1 end
  end
  -- Saturation is undefined for black, where there is nothing to be saturated; reporting 0
  -- keeps `hsv_to_rgb(rgb_to_hsv(c))` a round trip instead of a NaN.
  local s = high > 0 and span / high or 0
  return h, s, high
end

--- Hue, saturation, value (0..1) -> red, green, blue (0..1). Hue wraps.
function colorpicker.hsv_to_rgb(h, s, v)
  h = (h or 0) % 1
  if h < 0 then h = h + 1 end
  s, v = clamp(s or 0, 0, 1), clamp(v or 0, 0, 1)
  local chroma = v * s
  local sector = h * 6
  local second = chroma * (1 - math.abs(sector % 2 - 1))
  local r, g, b
  if sector < 1 then r, g, b = chroma, second, 0
  elseif sector < 2 then r, g, b = second, chroma, 0
  elseif sector < 3 then r, g, b = 0, chroma, second
  elseif sector < 4 then r, g, b = 0, second, chroma
  elseif sector < 5 then r, g, b = second, 0, chroma
  else r, g, b = chroma, 0, second end
  local base = v - chroma
  return r + base, g + base, b + base
end

--- A channel as the byte a hex string shows: rounded, not truncated, so 0.5 is 80 and not 7f.
local function channel(value)
  return floor(clamp(value or 0, 0, 1) * 255 + 0.5)
end

--- {r, g, b, a} -> "#rrggbb". Alpha is deliberately absent: CSS hex3/hex6 has no place for it,
--- and the picker keeps the program's alpha untouched rather than pretending to encode it.
function colorpicker.to_hex(color)
  color = color or {}
  return string.format("#%02x%02x%02x", channel(color[1]), channel(color[2]), channel(color[3]))
end

--- "#rrggbb" (or "rrggbb", or the 3-digit form) -> r, g, b. Anything else is nil, not an
--- error: a field's contents are whatever the person last typed.
function colorpicker.from_hex(value)
  if type(value) ~= "string" then return nil end
  local digits = value:match("^%s*#?(%x+)%s*$")
  if not digits then return nil end
  if #digits == 3 then
    local r, g, b = digits:sub(1, 1), digits:sub(2, 2), digits:sub(3, 3)
    digits = r .. r .. g .. g .. b .. b
  elseif #digits ~= 6 then
    return nil
  end
  return tonumber(digits:sub(1, 2), 16) / 255,
    tonumber(digits:sub(3, 4), 16) / 255,
    tonumber(digits:sub(5, 6), 16) / 255
end

-- -- geometry -------------------------------------------------------------

--: The square is a grid of opaque cells, not a texture. A backend that can draw a rectangle
--: can draw this picker, and 20x12 is the resolution the eye needs at popup size.
local SV_COLS, SV_ROWS = 20, 12
local HUE_STEPS = 24
local CELL = 10

--- Where the popup and its parts go, in one place, so the body that hit-tests and the layer
--- that paints can never disagree about a single pixel.
local function place(ui, anchor)
  local t = ui.theme
  local scale = ui.scale or 1
  local pad = t.space.sm
  local gap = t.space.xs
  local cell = math.max(3, floor(CELL * scale + 0.5))
  local bar = math.max(10, floor(14 * scale + 0.5))
  local width = pad * 2 + cell * SV_COLS + gap + bar
  local height = pad * 2 + cell * SV_ROWS + gap + t.control

  -- Below the control, unless that would leave the window: the hex row has to be reachable,
  -- and a picker hanging off the bottom edge has lost the one part that needs typing.
  local below = anchor.y + anchor.h + 2
  local y = below
  if below + height > ui.height - t.space.sm then
    y = math.max(t.space.sm, anchor.y - height - 2)
  end
  local panel = rect.clamp_inside(rect.new(anchor.x, y, width, height), ui:root())
  local sv = rect.new(panel.x + pad, panel.y + pad, cell * SV_COLS, cell * SV_ROWS)
  return {
    panel = panel,
    cell = cell,
    sv = sv,
    hue = rect.new(sv.x + sv.w + gap, sv.y, bar, sv.h),
    hex = rect.new(sv.x, sv.y + sv.h + gap, sv.w + gap + bar, t.control),
  }
end

--- The pointer in a form both a press and a drag can use: the press point on the frame of the
--- press (the release point while the click is resolving), the live pointer while dragging.
local function pointer(ui, zone_id)
  if ui:is_dragging(zone_id) then return ui:pointer_at() end
  return ui:press_point()
end

-- -- the widget -----------------------------------------------------------

--- Draw the picker. Returns the new {r, g, b, a} and whether this frame changed it.
---   id, rect, value, label, enabled
function colorpicker.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local enabled = o.enabled ~= false
  local state = ui:state(id)
  local changed = false

  local value = o.value or { 1, 1, 1, 1 }
  local alpha = value[4] or 1
  local r, g, b = clamp(value[1] or 0, 0, 1), clamp(value[2] or 0, 0, 1), clamp(value[3] or 0, 0, 1)
  local color = { r, g, b, alpha }

  local hue, saturation, brightness = colorpicker.rgb_to_hsv(r, g, b)
  -- A grey has no hue of its own, so the picker remembers the last one it was given. Without
  -- it, dragging saturation up out of a grey would snap the square back to red mid-gesture.
  if saturation > 0.0001 or state.hue == nil then state.hue = hue end
  hue = state.hue

  if not enabled then state.open = false end

  local hex = colorpicker.to_hex(color)
  local control_id = id
  local sv_id = tostring(id) .. ":sv"
  local hue_id = tostring(id) .. ":hue"
  local hex_id = tostring(id) .. ":hex"

  if enabled and not state.open and keyboard.open(ui, control_id) then
    state.open = true
    state.hex_draft = hex
    state.hex_pushed = hex
  end

  -- The toggle comes before the box is placed so the popup appears on the frame it is opened,
  -- not one frame later.
  if enabled and ui:clicked(control_id) then
    state.open = not state.open
    if state.open then
      -- Opening re-seeds the hex field from the colour it is about to edit.
      state.hex_draft = hex
      state.hex_pushed = hex
    end
  end

  local box = (state.open and enabled) and place(ui, o.rect) or nil

  -- A valid hex in the field is applied here, in the body. The layer is painted after the
  -- program's frame has returned, so an entry handled there could not be returned until the next
  -- frame; `field.value` is the field's own text, which is exactly what Enter would apply.
  -- An unparseable entry is left alone and the key falls through to the field.
  if box and ui:is_focused(hex_id) and ui:has_key("enter") then
    local hr, hg, hb = colorpicker.from_hex(field.value(ui, hex_id))
    if hr then
      ui:take_key("enter")
      color = { hr, hg, hb, alpha }
      changed = true
      local nh, ns, nv = colorpicker.rgb_to_hsv(hr, hg, hb)
      saturation, brightness = ns, nv
      if ns > 0.0001 then hue, state.hue = nh, nh end
      hex = colorpicker.to_hex(color)
      -- The field follows the normalised value: "ff0000" becomes "#ff0000" in front of the
      -- person, so the next keystroke edits what they can see.
      state.hex_pushed = hex
      state.hex_draft = hex
    end
  end

  -- The square and the bar. A press moves the colour, a drag keeps moving it, and the release
  -- of a click samples the same point again -- which is why `changed` is carried across the
  -- pair of frames: a click is one gesture, and the frame a program reads last must not say that
  -- nothing happened.
  if box then
    local pick = nil
    if ui:is_pressed(sv_id) or ui:is_dragging(sv_id) then pick = "sv"
    elseif ui:is_pressed(hue_id) or ui:is_dragging(hue_id) then pick = "hue"
    elseif ui:clicked(sv_id) then pick = "sv"
    elseif ui:clicked(hue_id) then pick = "hue" end

    if pick then
      local px, py = pointer(ui, pick == "sv" and sv_id or hue_id)
      local before = colorpicker.to_hex(color)
      if pick == "sv" then
        saturation = clamp((px - box.sv.x) / math.max(1, box.sv.w), 0, 1)
        brightness = clamp(1 - (py - box.sv.y) / math.max(1, box.sv.h), 0, 1)
        local nr, ng, nb = colorpicker.hsv_to_rgb(hue, saturation, brightness)
        color = { nr, ng, nb, alpha }
      else
        -- 0.9999 and not 1: hue 1 *is* hue 0, and a marker that wraps to the top of the bar
        -- while the pointer is at the bottom reads as a bug.
        hue = clamp((py - box.hue.y) / math.max(1, box.hue.h), 0, 0.9999)
        state.hue = hue
        local nr, ng, nb = colorpicker.hsv_to_rgb(hue, saturation, brightness)
        color = { nr, ng, nb, alpha }
      end
      if colorpicker.to_hex(color) ~= before then state.changed_frame = ui.frame end
      hex = colorpicker.to_hex(color)
      changed = state.changed_frame == ui.frame
        or (state.changed_frame ~= nil and ui.frame - state.changed_frame == 1)
    end
  end

  -- -- the closed control: swatch, hex, chevron -------------------------------------

  local hot = enabled and ui:is_hovered(control_id)
  local hover = ui:animate("hover:" .. tostring(id), hot and 1 or 0, 18)
  local surface = t.color.sunk
  if hover > 0 then surface = t.mix(surface, t.color.hover, hover * 0.7) end
  local r0 = o.rect
  ui.backend.set_color(surface)
  ui.backend.rect("fill", r0.x, r0.y, r0.w, r0.h, t.radius_sm)
  ui.backend.set_color(ui:is_focused(control_id) and t.color.accent or t.color.line_strong)
  ui.backend.rect("line", r0.x + 0.5, r0.y + 0.5, r0.w - 1, r0.h - 1, t.radius_sm)

  local pad = t.space.xs
  local size = math.max(8, r0.h - pad * 2)
  local swatch = rect.new(r0.x + pad, r0.y + (r0.h - size) / 2, size, size)
  -- The swatch keeps the alpha the program passed: a picker that paints a 20% colour opaque is
  -- lying about the thing it is editing.
  ui.backend.set_color({ color[1], color[2], color[3], alpha })
  ui.backend.rect("fill", swatch.x, swatch.y, swatch.w, swatch.h, t.radius_sm)
  ui.backend.set_color(t.alpha(t.color.line_strong, 0.8))
  ui.backend.rect("line", swatch.x + 0.5, swatch.y + 0.5, swatch.w - 1, swatch.h - 1, t.radius_sm)

  local font = t.font.body
  local chevron = t.space.lg
  text.draw(ui.backend, text.ellipsize(hex, font, r0.w - size - pad * 3 - chevron),
    swatch.x + swatch.w + pad, text.middle(r0.y, r0.h, font),
    { font = font, color = enabled and t.color.ink or t.color.faint })

  -- Chevron: down when closed, up when open -- the same affordance the combo box uses.
  local cx = r0.x + r0.w - t.space.md
  local cy = r0.y + r0.h / 2
  local dir = state.open and -1 or 1
  ui.backend.set_color(enabled and t.color.mute or t.color.faint)
  ui.backend.line(cx - 4, cy - dir * 2, cx, cy + dir * 2)
  ui.backend.line(cx, cy + dir * 2, cx + 4, cy - dir * 2)

  if o.label then
    text.draw(ui.backend, o.label, r0.x, r0.y - text.line_height(t.font.small) - 2,
      { font = t.font.small, color = t.color.mute })
  end

  ui:zone({
    id = control_id, rect = r0, focusable = enabled, role = "button",
    label = o.label or hex, value = hex, disabled = not enabled,
    cursor = enabled and "hand" or nil,
  })

  -- -- the popup -------------------------------------------------------------------

  if box then
    ui:defer(function()
      local panel = box.panel
      ui:begin_layer({
        id = "colorpicker:" .. tostring(id),
        rect = panel,
        capture = true,
        modal = true,
        keyboard = true,
        dismiss = function() state.open = false end,
      })

      ui.backend.set_color(t.alpha(t.color.shadow, 0.7))
      ui.backend.rect("fill", panel.x + 2, panel.y + 3, panel.w, panel.h, t.radius_sm)
      ui.backend.set_color(t.color.panel2)
      ui.backend.rect("fill", panel.x, panel.y, panel.w, panel.h, t.radius_sm)
      ui.backend.set_color(t.color.line_strong)
      ui.backend.rect("line", panel.x + 0.5, panel.y + 0.5, panel.w - 1, panel.h - 1, t.radius_sm)

      -- Saturation across, brightness down, every cell opaque and sampled at the remembered
      -- hue. Half a pixel of overlap: exact cells show seams on a fractional device pixel.
      local cell = box.cell
      for row = 0, SV_ROWS - 1 do
        local v = 1 - (row + 0.5) / SV_ROWS
        for col = 0, SV_COLS - 1 do
          local s = (col + 0.5) / SV_COLS
          local cr, cg, cb = colorpicker.hsv_to_rgb(hue, s, v)
          ui.backend.set_color({ cr, cg, cb, 1 })
          ui.backend.rect("fill", box.sv.x + col * cell, box.sv.y + row * cell, cell + 0.5, cell + 0.5)
        end
      end

      local mx = box.sv.x + clamp(saturation, 0, 1) * box.sv.w
      local my = box.sv.y + (1 - clamp(brightness, 0, 1)) * box.sv.h
      -- A white ring inside a dark one: one of the two contrasts with any cell of the square.
      ui.backend.set_color({ 0, 0, 0, 0.55 })
      ui.backend.circle("line", mx, my, 7)
      ui.backend.set_color({ 1, 1, 1, 0.95 })
      ui.backend.circle("line", mx, my, 6)

      local hue_band = box.hue.h / HUE_STEPS
      for step = 0, HUE_STEPS - 1 do
        local cr, cg, cb = colorpicker.hsv_to_rgb(step / HUE_STEPS, 1, 1)
        ui.backend.set_color({ cr, cg, cb, 1 })
        ui.backend.rect("fill", box.hue.x, box.hue.y + step * hue_band, box.hue.w, hue_band + 0.5)
      end
      ui.backend.set_color({ 1, 1, 1, 0.95 })
      ui.backend.rect("fill", box.hue.x - 1, box.hue.y + hue * box.hue.h - 1.5, box.hue.w + 2, 3, 1)

      -- Draggable, not focusable: a colour square is a pointer gesture, and a tab stop that
      -- cannot be driven from the keyboard is worse than no tab stop.
      ui:zone({
        id = sv_id, rect = box.sv, draggable = true, role = "slider",
        label = o.label and (o.label .. " saturation and brightness") or "Saturation and brightness",
        value = { saturation, brightness }, cursor = "hand",
      })
      ui:zone({
        id = hue_id, rect = box.hue, draggable = true, role = "slider",
        label = o.label and (o.label .. " hue") or "Hue",
        value = hue, cursor = "hand",
      })

      -- The field follows the colour, but only when the colour actually moved: re-seeding it
      -- every frame with a freshly derived string would wipe a half-typed hex.
      local current = colorpicker.to_hex(color)
      if state.hex_pushed ~= current then
        state.hex_draft = current
        state.hex_pushed = current
      end
      state.hex_draft = field.widget(ui, {
        id = hex_id, rect = box.hex, value = state.hex_draft, placeholder = "#rrggbb",
      })

      ui:end_layer()
    end)
  end

  return color, changed
end

return colorpicker
