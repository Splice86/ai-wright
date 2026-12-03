-- The small widgets: panel, label, button, checkbox, toggle, radio, slider, progress, tabs.
--
-- Every one takes `ui` plus a spec and *returns* its result. None of them store anything
-- except transient interaction state, which lives in `ui:state(id)`. That is the whole
-- contract, and it is why a screen can be read top to bottom as a description of itself.
--
-- A widget is also responsible for its own zone: the library never guesses that a button is
-- clickable. `ui:zone` is the only registration, so what is drawn and what is hit-tested
-- cannot drift apart.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local bidi = require("modules.core.bidi")
local theme = require("modules.core.theme")

local widgets = {}

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function fill(ui, r, color, radius)
  if not color or r.w <= 0 or r.h <= 0 then return end
  ui.backend.set_color(color)
  ui.backend.rect("fill", r.x, r.y, r.w, r.h, radius or 0)
end

local function stroke(ui, r, color, radius)
  if not color or r.w <= 0 or r.h <= 0 then return end
  ui.backend.set_color(color)
  ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, radius or 0)
end

local function line(ui, x1, y1, x2, y2, color)
  ui.backend.set_color(color)
  ui.backend.line(x1, y1, x2, y2)
end

widgets.fill = fill
widgets.stroke = stroke
widgets.line = line

-- One options table for the single line a label or a button draws, refilled per call:
-- `text.draw` reads it and keeps nothing, and a table per widget per frame would be most of a
-- frame's garbage.
local line_opts = {}
local function line_options(font, color, align, width, shadow, outline)
  line_opts.font, line_opts.color, line_opts.align, line_opts.width = font, color, align, width
  line_opts.shadow, line_opts.outline = shadow, outline
  return line_opts
end

-- -- panel ---------------------------------------------------------------

--- A surface with an optional title and a note on the right. Returns the content rect.
function widgets.panel(ui, o)
  local t = ui.theme
  local r = o.rect
  fill(ui, r, o.fill or t.color.panel, o.radius or t.radius)
  stroke(ui, r, o.border or t.color.line, o.radius or t.radius)

  local pad = o.pad or t.space.md
  local top = r.y + pad
  local inner_w = r.w - pad * 2
  if o.title and o.title ~= "" then
    local font = t.font.small
    local title = text.ellipsize(o.title, font, inner_w - (o.right and 90 or 0))
    text.draw(ui.backend, title, r.x + pad, top, { font = font, color = o.title_color or t.color.mute })
    if o.right then
      local right = text.ellipsize(o.right, font, math.max(0, inner_w - 12))
      text.draw(ui.backend, right, r.x + pad, top, {
        font = font, color = o.right_color or t.color.faint, align = "right", width = inner_w,
      })
    end
    top = top + text.line_height(font) + t.space.sm
    fill(ui, rect.new(r.x, top, r.w, t.hairline), o.rule or t.color.line)
    top = top + t.hairline + t.space.xs
  end
  return rect.new(r.x + pad, top, inner_w, r.y + r.h - top - pad)
end

-- -- text ----------------------------------------------------------------

function widgets.label(ui, o)
  local font = o.font or ui.theme.font.body
  local color = o.color or ui.theme.color.ink
  local r = o.rect
  if o.wrap then
    local height = text.paragraph(ui.backend, o.text or "", r.x, r.y, r.w, {
      font = font, color = color, shadow = o.shadow, outline = o.outline,
    })
    -- The wrap branch registers the zone too, so a *wrapped* block can be asserted like a
    -- single-line one.
    if o.zone then
      ui:zone({ id = o.id, rect = r, role = "text", label = o.label or (o.text or ""), value = o.text or "" })
    end
    return height
  end
  local shown = o.ellipsize == false and (o.text or "")
    or text.ellipsize(o.text or "", font, r.w)
  local align = o.align
  if not align and bidi.base_direction(shown) == "rtl" then align = "right" end
  local clip = o.clip ~= false and r.w > 0 and r.h > 0
  if clip then ui.backend.push_clip(r.x, r.y, r.w, r.h) end
  text.draw(ui.backend, shown, r.x, r.y, line_options(font, color, align, r.w, o.shadow, o.outline))
  if clip then ui.backend.pop_clip() end
  -- Opt-in, not automatic: a zone can swallow a pointer event meant for what sits over it, so a view asks for
  -- one where it wants the text to be *assertable* by a plan (`check id=status expect {value=...}`). A label
  -- that draws no zone is invisible to automation.
  if o.zone then
    ui:zone({ id = o.id, rect = r, role = "text", label = o.label or (o.text or ""), value = shown })
  end
  return text.line_height(font)
end

function widgets.heading(ui, o)
  return widgets.label(ui, {
    rect = o.rect, text = o.text, font = o.font or ui.theme.font.title,
    color = o.color or ui.theme.color.ink, ellipsize = o.ellipsize,
  })
end

function widgets.rule(ui, o)
  local color = o.color or ui.theme.color.line
  fill(ui, rect.new(o.rect.x, o.rect.y, o.rect.w, math.max(1, o.rect.h)), color)
end

--- The size a badge will take for `content`, before drawing it: what a row reserves for a
--- trailing chip (see `list.widget`'s `trailing_width`). Returns w, h.
function widgets.badge_size(ui, content, o)
  local t = ui.theme
  local font = (o and o.font) or t.font.tiny
  local pad = t.space.sm - 1
  return math.ceil(text.width(font, content or "")) + pad * 2, font:getHeight() + 4
end

--- A short fact with a meaning: a status, a count, a tag.
function widgets.badge(ui, o)
  local t = ui.theme
  local font = o.font or t.font.tiny
  local pad = t.space.sm - 1
  local w, h = widgets.badge_size(ui, o.text, o)
  local r = rect.new(o.rect.x, o.rect.y + (o.rect.h - h) / 2, w, h)
  local tone = o.tone or t.color.mute
  fill(ui, r, t.alpha(tone, o.fill_alpha or 0.16), h / 2)
  stroke(ui, r, t.alpha(tone, 0.4), h / 2)
  text.draw(ui.backend, o.text or "", r.x + pad, r.y + 2, { font = font, color = tone })
  return w, h
end

-- -- button --------------------------------------------------------------

--- The width a button needs to show `label` whole. A button pads its label by `space.md`
--- on each side and ellipsizes whatever does not fit, so a rect sized to the text alone
--- draws "E..." for "Edit". Size from this instead. `o.font` as for the button.
function widgets.button_width(ui, label, o)
  local t = ui.theme
  local font = (o and o.font) or t.font.body
  return math.ceil(text.width(font, label or "")) + t.space.md * 2
end

--- `kind`: "default" | "primary" | "ghost" | "danger". Returns true when activated by
--- pointer or by keyboard (enter/space while focused). `closes = true` declares that pressing
--- it closes the layer it is drawn in (Cancel, Close); `Testkit.exercise` holds it to that.
function widgets.button(ui, o)
  local t = ui.theme
  local r = o.rect
  local id = o.id
  local enabled = o.enabled ~= false
  local hot = enabled and ui:is_hovered(id)
  local active = enabled and ui:is_active(id)
  local focus = ui:is_focused(id)
  local clicked = enabled and ui:clicked(id)

  if enabled and focus and ui:keyboard_here() then
    if ui:take_key("enter") or ui:take_key("space") then clicked = true end
  end

  local kind = o.kind or "default"
  local base
  if kind == "primary" then
    base = t.color.accent
  elseif kind == "danger" then
    base = t.color.bad
  elseif kind == "ghost" then
    base = t.color.panel
  else
    base = t.color.raised
  end

  local hover = ui:animate("hover:" .. tostring(id), hot and 1 or 0, 18)
  local press = ui:animate("press:" .. tostring(id), active and 1 or 0, 30)
  local bg = hover > 0 and theme.mix(base, t.color.hover, hover * 0.55) or base
  if press > 0 then bg = theme.mix(bg, t.color.press, press) end
  if not enabled then bg = t.color.panel2 end

  fill(ui, r, bg, t.radius_sm)
  if kind == "default" then stroke(ui, r, t.color.line_strong, t.radius_sm) end
  if focus then stroke(ui, rect.inset(r, -2), t.alpha(t.color.accent, 0.9), t.radius_sm + 2) end

  local font = o.font or t.font.body
  local color = o.color
  if not color then
    if not enabled then color = t.color.faint
    elseif kind == "primary" or kind == "danger" then color = t.color.accent_ink
    else color = t.color.ink end
  end
  local shown = text.ellipsize(o.label or "", font, math.max(0, r.w - t.space.md * 2))
  text.draw(ui.backend, shown, r.x + t.space.md, text.middle(r.y, r.h, font),
    line_options(font, color, "center", r.w - t.space.md * 2))

  ui:zone({
    id = id, rect = r, focusable = enabled, role = "button",
    label = o.zone_label or o.label, value = o.value, disabled = not enabled,
    cursor = enabled and "hand" or nil, closes = o.closes or nil,
    truncated = shown ~= (o.label or "") or nil,
  })
  return clicked
end

-- -- checkbox / toggle / radio -------------------------------------------

function widgets.checkbox(ui, o)
  local t = ui.theme
  local r = o.rect
  local id = o.id
  local enabled = o.enabled ~= false
  local value = o.value == true
  local changed = false

  if enabled then
    if ui:clicked(id) then changed = true end
    if ui:has_keyboard(id) and ui:take_key("space") then changed = true end
  end

  local box = math.min(r.h, t.font.body:getHeight() + 2)
  local box_r = rect.new(r.x, r.y + (r.h - box) / 2, box, box)
  local hot = enabled and ui:is_hovered(id)
  local hover = ui:animate("hover:" .. tostring(id), hot and 1 or 0, 18)

  fill(ui, box_r, value and t.color.accent or t.color.sunk, t.radius_sm)
  stroke(ui, box_r, value and t.color.accent or t.color.line_strong, t.radius_sm)
  if hover > 0 and not value then
    stroke(ui, box_r, t.alpha(t.color.accent, 0.5 * hover), t.radius_sm)
  end
  if value then
    local cx, cy = rect.center(box_r)
    line(ui, cx - box * 0.22, cy, cx - box * 0.03, cy + box * 0.18, t.color.accent_ink)
    line(ui, cx - box * 0.03, cy + box * 0.18, cx + box * 0.24, cy - box * 0.20, t.color.accent_ink)
  end

  local font = o.font or t.font.body
  local label_w = math.max(0, r.w - box - t.space.sm)
  local shown = text.ellipsize(o.label or "", font, label_w)
  text.draw(ui.backend, shown,
    box_r.x + box + t.space.sm, text.middle(r.y, r.h, font), {
      font = font, color = enabled and (o.color or t.color.ink) or t.color.faint,
    })
  if ui:is_focused(id) then stroke(ui, rect.inset(r, -2), t.alpha(t.color.accent, 0.8), t.radius_sm + 2) end

  if changed then value = not value end
  ui:zone({ id = id, rect = r, focusable = enabled, role = "checkbox", label = o.label,
    value = value, disabled = not enabled, cursor = enabled and "hand" or nil,
    truncated = shown ~= (o.label or "") or nil })
  if ui:is_focused(id) then
    ui.backend.set_color(t.alpha(t.color.accent, 0.6))
    ui.backend.rect("line", o.rect.x - 2.5, o.rect.y - 2.5, o.rect.w + 5, o.rect.h + 5,
      t.radius_sm + 2)
  end
  return value, changed
end

--- A switch. The knob animates; the value does not, because the value is the program's.
function widgets.toggle(ui, o)
  local t = ui.theme
  local r = o.rect
  local id = o.id
  local enabled = o.enabled ~= false
  local value = o.value == true
  local changed = false
  if enabled then
    if ui:clicked(id) then changed = true end
    if ui:has_keyboard(id) and ui:take_key("space") then changed = true end
  end

  local h = math.min(r.h, 22)
  local w = math.max(h * 1.75, 34)
  local track = rect.new(r.x, r.y + (r.h - h) / 2, w, h)
  local knob = h - 4
  local at = ui:animate("toggle:" .. tostring(id), value and 1 or 0, 20)
  fill(ui, track, value and t.color.accent or t.color.sunk, h / 2)
  stroke(ui, track, value and t.color.accent or t.color.line_strong, h / 2)
  local x = track.x + 2 + at * (w - knob - 4)
  ui.backend.set_color(value and t.color.accent_ink or t.color.mute)
  ui.backend.circle("fill", x + knob / 2, track.y + h / 2, knob / 2)

  local truncated = nil
  if o.label then
    local font = o.font or t.font.body
    local label_w = math.max(0, r.w - w - t.space.sm * 2)
    local shown = text.ellipsize(o.label, font, label_w)
    truncated = shown ~= o.label or nil
    text.draw(ui.backend, shown, track.x + w + t.space.sm,
      text.middle(r.y, r.h, font), { font = font, color = t.color.ink })
  end
  if ui:is_focused(id) then stroke(ui, rect.inset(r, -2), t.alpha(t.color.accent, 0.8), t.radius_sm + 2) end
  if changed then value = not value end
  ui:zone({ id = id, rect = r, focusable = enabled, role = "switch", label = o.zone_label or o.label,
    value = value, disabled = not enabled, cursor = enabled and "hand" or nil, truncated = truncated })
  return value, changed
end

-- One option's row: its line of text, and never shorter than a target.
local function radio_row(t)
  return math.max(t.font.body:getHeight() + t.space.sm, t.min_target or 0)
end

--- The height a radio group of `count` options draws in: size its rect from this, as a
--- button from `button_width`, and the rows stay inside the group.
function widgets.radio_height(ui, count)
  return radio_row(ui.theme) * count
end

--- One choice among `options = {{ value = , label = }, ...}`. Returns value, changed.
function widgets.radio(ui, o)
  local t = ui.theme
  local id = o.id
  local value = o.value
  local changed = false
  local row = radio_row(t)
  local y = o.rect.y
  local options = o.options or {}

  ui:zone({ id = id, rect = o.rect, focusable = o.enabled ~= false, role = "radiogroup",
    label = o.label or "options", cursor = "hand" })

  if o.enabled ~= false and ui:has_keyboard(id) then
    local at = 1
    for index, option in ipairs(options) do
      if option.value == value then at = index end
    end
    local direction = 0
    if ui:take_key("up") or ui:take_key("left") then direction = -1 end
    if ui:take_key("down") or ui:take_key("right") then direction = 1 end
    if direction ~= 0 and #options > 0 then
      local next_at = ((at - 1 + direction) % #options) + 1
      value = options[next_at].value
      changed = true
    end
    if ui:take_key("space") and options[at] then value = options[at].value end
  end

  for index, option in ipairs(options) do
    local r = rect.new(o.rect.x, y, o.rect.w, row)
    local zone_id = tostring(id) .. ":" .. index
    local on = option.value == value
    local hot = ui:is_hovered(zone_id)
    local dot = math.min(16, row)
    local dot_r = rect.new(r.x, r.y + (row - dot) / 2, dot, dot)
    ui.backend.set_color(on and t.color.accent or t.color.sunk)
    ui.backend.circle("fill", dot_r.x + dot / 2, dot_r.y + dot / 2, dot / 2)
    ui.backend.set_color(on and t.color.accent or t.color.line_strong)
    ui.backend.circle("line", dot_r.x + dot / 2, dot_r.y + dot / 2, dot / 2)
    if on then
      ui.backend.set_color(t.color.accent_ink)
      ui.backend.circle("fill", dot_r.x + dot / 2, dot_r.y + dot / 2, dot / 4)
    end
    local label = option.label or tostring(option.value)
    local label_w = math.max(0, r.w - dot - t.space.sm)
    local shown = text.ellipsize(label, t.font.body, label_w)
    text.draw(ui.backend, shown,
      dot_r.x + dot + t.space.sm, text.middle(r.y, row, t.font.body),
      { font = t.font.body, color = t.color.ink })
    if hot then fill(ui, r, t.alpha(t.color.accent, 0.05), t.radius_sm) end
    ui:zone({ id = zone_id, rect = r, role = "radio", label = option.label,
      selected = on or nil, focus_target = id, cursor = "hand", truncated = shown ~= label or nil })
    if ui:clicked(zone_id) and not on then
      value = option.value
      changed = true
    end
    y = y + row
  end

  return value, changed
end

-- -- slider --------------------------------------------------------------

--- A value between `min` and `max`. Drag the track, click it, or use the arrows while
--- focused. Shift makes an arrow step ten times bigger.
function widgets.slider(ui, o)
  local t = ui.theme
  local r = o.rect
  local id = o.id
  local enabled = o.enabled ~= false
  local min, max = o.min or 0, o.max or 1
  local value = clamp(o.value or min, min, max)
  local step = o.step or (max - min) / 20
  local changed = false
  local knob = 12
  local track = rect.new(r.x + knob / 2, r.y + r.h / 2 - 2, math.max(1, r.w - knob), 4)

  if enabled and ui:has_keyboard(id) then
    local key = ui:take_key("left") or ui:take_key("down")
    local other = ui:take_key("right") or ui:take_key("up")
    local modifier = (ui:mods().shift and 10 or 1)
    if key then value = clamp(value - step * modifier, min, max) changed = true end
    if other then value = clamp(value + step * modifier, min, max) changed = true end
  end

  if enabled and ui:is_active(id) then
    local px = select(1, ui:pointer_at())
    local ratio = clamp((px - track.x) / track.w, 0, 1)
    local snapped = min + ratio * (max - min)
    if step > 0 then snapped = min + math.floor((snapped - min) / step + 0.5) * step end
    value = clamp(snapped, min, max)
    changed = true
  end

  local ratio = max > min and (value - min) / (max - min) or 0
  local focus = ui:is_focused(id)
  fill(ui, track, t.color.sunk, 2)
  fill(ui, rect.resize(track, math.max(2, track.w * ratio), track.h), enabled and t.color.accent or t.color.mute, 2)
  local cx = track.x + track.w * ratio
  ui.backend.set_color(enabled and t.color.ink or t.color.mute)
  ui.backend.circle("fill", cx, r.y + r.h / 2, knob / 2)
  ui.backend.set_color(t.color.line_strong)
  ui.backend.circle("line", cx, r.y + r.h / 2, knob / 2)
  if focus then
    ui.backend.set_color(t.alpha(t.color.accent, 0.9))
    ui.backend.circle("line", cx, r.y + r.h / 2, knob / 2 + 2)
  end
  if o.label then
    text.draw(ui.backend, o.label, r.x, r.y - text.line_height(t.font.small) - 2,
      { font = t.font.small, color = t.color.mute })
  end
  if o.show_value then
    text.draw(ui.backend, o.format and o.format(value) or string.format("%.2f", value),
      r.x, r.y - text.line_height(t.font.small) - 2,
      { font = t.font.small, color = t.color.faint, align = "right", width = r.w })
  end

  -- `zone_label` names the slider for automation and accessibility when the caller draws
  -- its own caption; `label` also draws one above the track.
  ui:zone({ id = id, rect = r, focusable = enabled, draggable = enabled, role = "slider",
    label = o.zone_label or o.label or "slider", value = value, min = min, max = max, step = step,
    disabled = not enabled, cursor = enabled and "hand" or nil })
  return value, changed
end

-- -- progress ------------------------------------------------------------

--- A bar filled to `ratio` (0..1), with an optional `label` drawn on it. Given an `id` it is
--- also a zone (role "progressbar", value = the ratio), so automation and a screen reader can
--- read it; `zone_label` names it when the bar draws no label of its own.
function widgets.progress(ui, o)
  local t = ui.theme
  local r = o.rect
  local ratio = clamp(o.ratio or 0, 0, 1)
  if o.id ~= nil then
    ui:zone({ id = o.id, rect = r, role = "progressbar",
      label = o.zone_label or o.label or "progress", value = ratio })
  end
  fill(ui, r, t.color.sunk, r.h / 2)
  local split = r.x
  if ratio > 0 then
    local filled = rect.resize(r, math.max(r.h, r.w * ratio), r.h)
    fill(ui, filled, o.tone or t.color.accent, r.h / 2)
    split = filled.x + filled.w
  end
  if o.label then
    -- The label in two inks, each clipped to its side of the fill's edge: `accent_ink` over the
    -- fill, `mute` on the track (the pairs of a primary button and of body text on `sunk`).
    local font = t.font.tiny
    local x, y = r.x + t.space.sm, text.middle(r.y, r.h, font)
    local w = text.width(font, o.label)
    local top, bottom = math.floor(y) - 1, math.ceil(y + font:getHeight()) + 1   -- the glyphs, whole
    local h = bottom - top
    local left, right = math.min(x, r.x), math.max(x + w, r.x + r.w)
    if split > left then
      ui.backend.push_clip(left, top, split - left, h)
      text.draw(ui.backend, o.label, x, y, { font = font, color = t.color.accent_ink })
      ui.backend.pop_clip()
    end
    if split < right then
      ui.backend.push_clip(split, top, right - split, h)
      text.draw(ui.backend, o.label, x, y, { font = font, color = t.color.mute })
      ui.backend.pop_clip()
    end
  end
end

--- An indeterminate activity mark: eight ticks chasing each other. Use it when there is no
--- ratio to show, which is exactly when a progress bar would be a lie.
function widgets.activity(ui, o)
  local t = ui.theme
  local r = o.rect
  local size = math.min(r.w, r.h)
  local cx, cy = r.x + r.w / 2, r.y + r.h / 2
  local phase = (ui.time * (o.speed or 1.4)) % 1
  -- It moves with the clock, so it asks for the next frame itself: an on-demand loop would freeze it.
  ui:request_frame(1 / 30)
  for index = 0, 7 do
    local angle = (index / 8 + phase) * math.pi * 2
    local strength = 0.15 + 0.85 * ((index / 8 + phase) % 1)
    ui.backend.set_color(t.alpha(o.tone or t.color.accent, strength))
    local x1 = cx + math.cos(angle) * size * 0.28
    local y1 = cy + math.sin(angle) * size * 0.28
    local x2 = cx + math.cos(angle) * size * 0.44
    local y2 = cy + math.sin(angle) * size * 0.44
    ui.backend.line(x1, y1, x2, y2)
  end
end

-- -- tabs ---------------------------------------------------------------

--- A segmented control. Returns the chosen index. The strip owns focus (so tab does not
--- stop on every tab); each tab owns its own click.
function widgets.tabs(ui, o)
  local t = ui.theme
  local r = o.rect
  local id = o.id
  local index = o.index or 1
  local items = o.items or {}
  local changed = false

  if #items == 0 then return index, false end
  if ui:has_keyboard(id) then
    if ui:take_key("left") then index = ((index - 2) % #items) + 1 changed = true end
    if ui:take_key("right") then index = (index % #items) + 1 changed = true end
  end

  ui:zone({ id = id, rect = r, focusable = true, role = "tablist",
    label = o.label or "tabs", value = index, cursor = "hand" })

  local widths, total = {}, 0
  for i, item in ipairs(items) do
    local label = type(item) == "table" and item.label or tostring(item)
    local width = type(item) == "table" and item.width
    widths[i] = width or (t.font.small:getWidth(label) + t.space.md * 2)
    total = total + widths[i]
  end
  if total > r.w and total > 0 then
    local scale = r.w / total
    for i = 1, #widths do widths[i] = math.max(1, math.floor(widths[i] * scale)) end
  end
  local x = r.x
  for i, item in ipairs(items) do
    local label = type(item) == "table" and item.label or tostring(item)
    local tab = rect.new(x, r.y, widths[i], r.h)
    if i == #items then tab.w = math.max(0, r.x + r.w - tab.x) end
    local zone_id = tostring(id) .. ":" .. i
    local on = i == index
    local hot = ui:is_hovered(zone_id)
    if on then
      fill(ui, tab, o.active_fill or t.color.panel2, t.radius_sm)
      fill(ui, rect.new(tab.x + t.space.sm, tab.y + tab.h - t.hairline, tab.w - t.space.sm * 2, t.hairline),
        t.color.accent)
    elseif hot then
      fill(ui, tab, t.color.hover, t.radius_sm)
    end
    local shown = text.ellipsize(label, t.font.small, math.max(0, tab.w - t.space.sm * 2))
    text.draw(ui.backend, shown, tab.x,
      text.middle(tab.y, tab.h, t.font.small), {
        font = t.font.small, color = on and t.color.ink or (hot and t.color.ink_dim or t.color.mute),
        align = "center", width = tab.w,
      })
    ui:zone({ id = zone_id, rect = tab, role = "tab", label = label,
      selected = on or nil, focus_target = id, cursor = "hand", truncated = shown ~= label or nil })
    if ui:clicked(zone_id) and not on then index = i changed = true end
    x = x + widths[i]
  end

  if ui:is_focused(id) then stroke(ui, rect.inset(r, -2), t.alpha(t.color.accent, 0.5), t.radius_sm + 2) end
  return index, changed
end

-- -- splitter ------------------------------------------------------------

--- A draggable divider. Given the container, axis and ratio, returns the new ratio and the
--- two rects. This is how a desktop program makes "the sidebar is resizable" a two-line layout.
function widgets.splitter(ui, o)
  local t = ui.theme
  local id = o.id
  local axis = o.axis or "x"
  local gap = o.gap or t.gutter
  local r = o.rect
  local ratio = clamp(o.ratio or 0.3, o.min or 0.12, o.max or 0.88)

  local first, second, gutter
  if axis == "x" then
    first, second, gutter = rect.split_x(r, ratio, gap)
  else
    first, second, gutter = rect.split_y(r, ratio, gap)
  end

  local hot = ui:is_hovered(id)
  if hot or ui:is_dragging(id) then
    fill(ui, gutter, t.alpha(t.color.accent, 0.35), t.hairline)
    ui:set_cursor(axis == "x" and "resize-h" or "resize-v")
  end

  if ui:is_dragging(id) then
    local dx, dy = ui:drag_delta()
    local delta = axis == "x" and dx or dy
    local total = (axis == "x" and r.w or r.h) - gap
    ratio = clamp(ratio + delta / math.max(1, total), o.min or 0.12, o.max or 0.88)
  end

  ui:zone({ id = id, rect = gutter, draggable = true, role = "separator",
    cursor = axis == "x" and "resize-h" or "resize-v" })
  return ratio, first, second
end

-- -- empty state ---------------------------------------------------------

--- What is missing and, under it, a hint, centred in `o.rect` as one block measured from their
--- line heights, so the hint never runs into the message at any scale.
function widgets.empty(ui, o)
  local t = ui.theme
  local r = o.rect
  local message = o.text or "Nothing here"
  local block = text.height(message, t.font.body, r.w)
  if o.hint then block = block + t.space.xs + text.height(o.hint, t.font.small, r.w) end
  local y = r.y + math.floor((r.h - block) / 2)
  y = y + text.paragraph(ui.backend, message, r.x, y, r.w,
    { font = t.font.body, color = t.color.mute, align = "center" })
  if o.hint then
    text.paragraph(ui.backend, o.hint, r.x, y + t.space.xs, r.w,
      { font = t.font.small, color = t.color.faint, align = "center" })
  end
end

return widgets
