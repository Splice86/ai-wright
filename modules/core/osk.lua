-- The on-screen keyboard: a keyboard drawn by the toolkit, for screens with no other one.
--
-- A Linux kiosk or an IoT panel often has a touch screen and nothing else: no hardware
-- keyboard and no system on-screen keyboard. This draws one, docked at the bottom of the
-- window, whenever a field wants text. Every key is a zone with an id (`osk:key:a`,
-- `osk:backspace`, `osk:shift`...), so a test or an agent presses it like any button.
--
-- It types through the *same path as a hardware keyboard*: a letter is a `text` event, and
-- backspace, enter, tab and the arrows are `key` events, queued into the Ui and delivered on
-- the next frame. So a field's own rules apply unchanged -- undo, selection, max_length,
-- readonly, Enter-submits, Shift+arrow selects (Shift is held for the next key), Tab moves
-- focus. Pressing a key never takes focus from the field (`keep_focus` zones).
--
--   -- last thing in the frame, after dialogs, so it is on top of everything:
--   osk.widget(ui)                         -- shows when a finger tapped an editable field
--   osk.widget(ui, { when = "focus" })     -- whenever an editable field has focus (a kiosk
--                                          -- whose touch screen reports itself as a mouse)
--
-- Layouts are data (`osk.layouts`): "qwerty" (letters, shift and caps lock, two symbol pages:
-- every printable ASCII character is reachable) and "numeric" (a number pad). A field picks
-- one with `field.widget{ keyboard = "numeric" }`; a table of pages works too.
--
-- Keys that repeat when held (characters, space, backspace, arrows) send once on the press
-- and again after `repeat_delay`, every `repeat_rate` seconds, on the dt clock.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local icons = require("modules.core.icons")

local osk = {}

local REPEAT_DELAY = 0.45
local REPEAT_RATE = 0.06
local CAPS_TAP = 0.4        -- two taps on shift within this many seconds is caps lock

local function k(action, w, extra)
  local key = { action = action, w = w or 1 }
  if extra then for name, value in pairs(extra) do key[name] = value end end
  return key
end

local NAV = { k("page", 1.5, { page = "symbols", label = "?123" }), k("hide", 1.5),
  k("space", 5.5), k("left"), k("down"), k("right") }

--- Layouts. A layout is { pages = { name = rows }, first = name, max_width = px }.
--- A row is a list of keys. A key is a string (a character; on the letters page Shift makes
--- it upper case) or a table: { text = ",", shifted = "<" } (a character with its own
--- shifted form), or { action = "shift"|"backspace"|"enter"|"tab"|"space"|"hide"|"page"|
--- "left"|"right"|"up"|"down", page = name (for "page"), label = "...", w = units }.
osk.layouts = {
  qwerty = {
    first = "letters",
    max_width = 960,
    pages = {
      letters = {
        { "q", "w", "e", "r", "t", "y", "u", "i", "o", "p", k("backspace", 1.5) },
        { k("tab"), "a", "s", "d", "f", "g", "h", "j", "k", "l", k("enter", 1.5) },
        { k("shift", 1.5), "z", "x", "c", "v", "b", "n", "m",
          { text = ",", shifted = "<" }, { text = ".", shifted = ">" }, k("up") },
        NAV,
      },
      symbols = {
        { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", k("backspace", 1.5) },
        { k("tab"), "-", "/", ":", ";", "(", ")", "$", "&", "@", "\"", k("enter", 1.5) },
        { k("page", 1.5, { page = "more", label = "#+=" }), ".", ",", "?", "!", "'", "_", k("up") },
        { k("page", 1.5, { page = "letters", label = "ABC" }), k("hide", 1.5),
          k("space", 5.5), k("left"), k("down"), k("right") },
      },
      more = {
        { "[", "]", "{", "}", "#", "%", "^", "*", "+", "=", k("backspace", 1.5) },
        { k("tab"), "_", "\\", "|", "~", "<", ">", "`", k("enter", 1.5) },
        { k("page", 1.5, { page = "symbols", label = "123" }), ".", ",", "?", "!", "'", k("up") },
        { k("page", 1.5, { page = "letters", label = "ABC" }), k("hide", 1.5),
          k("space", 5.5), k("left"), k("down"), k("right") },
      },
    },
  },
  numeric = {
    first = "digits",
    max_width = 380,
    pages = {
      digits = {
        { "7", "8", "9", k("backspace", 1.5) },
        { "4", "5", "6", k("tab", 1.5) },
        { "1", "2", "3", k("enter", 1.5) },
        { "-", "0", ".", k("left", 0.75), k("right", 0.75) },
        { k("hide", 4.5) },
      },
    },
  },
}

local LABELS = {
  backspace = "Backspace", enter = "Enter", tab = "Tab", space = "Space", hide = "Hide",
  shift = "Shift", left = "Left", right = "Right", up = "Up", down = "Down",
}
local ARROWS = { left = "chevron-left", right = "chevron-right", up = "chevron-up", down = "chevron-down" }
local REPEATS = { backspace = true, space = true, left = true, right = true, up = true, down = true }

local function find_zone(ui, id)
  if id == nil then return nil end
  return ui:find_zone(id)
end

local function editable(zone)
  return zone ~= nil and zone.role == "textbox" and not zone.disabled and not zone.readonly
end

local function layout_of(ui, opts, zone)
  local wanted = (zone and zone.keyboard) or opts.layout or "qwerty"
  if type(wanted) == "table" then return wanted, "custom" end
  return osk.layouts[wanted] or osk.layouts.qwerty, osk.layouts[wanted] and wanted or "qwerty"
end

--- The id of a key's zone.
function osk.key_id(key)
  if type(key) == "string" then return "osk:key:" .. key end
  if key.text then return "osk:key:" .. key.text end
  if key.action == "page" then return "osk:page:" .. tostring(key.page) end
  return "osk:" .. key.action
end

--- Should the keyboard be up this frame? `when` as in `osk.widget`.
function osk.wanted(ui, when, state)
  if when == false or when == "never" then return false end
  if when == "always" then return true end
  local touched = ui:wants_text_input() ~= nil and not ui:system_keyboard()
  if when == "focus" then
    if ui.focus ~= nil and ui:clicked(ui.focus) then state.hidden_for = nil end
    if ui.focus == nil or state.hidden_for ~= ui.focus then state.hidden_for = nil end
    if touched then return true end
    local zone = find_zone(ui, ui.focus)
    return editable(zone) and state.hidden_for ~= ui.focus
  end
  return touched
end

-- What a key does. Characters and named keys are queued as the events a hardware keyboard
-- produces, so the focused field handles them exactly as it handles typing.
local function send(ui, state, key)
  local mods = {}
  if state.shift then mods.shift = true end
  if type(key) == "string" or key.text then
    local char = type(key) == "string" and key or key.text
    local upper = state.shift or state.caps
    if upper then
      if type(key) == "table" and key.shifted then char = key.shifted
      elseif state.page == state.first then char = char:upper() end
    end
    ui:queue_event({ type = "text", text = char })
    if state.shift and not state.caps then state.shift = false end
    return
  end
  local action = key.action
  if action == "space" then
    ui:queue_event({ type = "text", text = " " })
  elseif action == "backspace" or action == "enter" or action == "tab" or ARROWS[action] then
    ui:queue_event({ type = "key", key = action, mods = mods })
    -- Shift stays held across arrows (Shift+arrow extends a selection) and is let go after
    -- anything else, like a person lifting a finger off the shift key.
    if state.shift and not state.caps and not ARROWS[action] then state.shift = false end
  elseif action == "shift" then
    if state.caps then
      state.caps, state.shift = false, false
    elseif state.shift and ui.time - (state.shift_at or -10) <= CAPS_TAP then
      state.caps, state.shift = true, false
    else
      state.shift = not state.shift
    end
    state.shift_at = ui.time
  elseif action == "page" then
    state.page = key.page
    state.shift = false
  elseif action == "hide" then
    state.hidden_for = ui.focus
    state.shift = false
    ui:hide_keyboard()
  end
end

local function label_of(state, key)
  if type(key) == "string" then
    if (state.shift or state.caps) and state.page == state.first then return key:upper() end
    return key
  end
  if key.text then
    if (state.shift or state.caps) and key.shifted then return key.shifted end
    return key.text
  end
  if key.action == "shift" and state.caps then return "Caps" end
  return key.label or LABELS[key.action] or key.action
end

local function draw_backspace(ui, r, color)
  local s = math.min(r.w, r.h) * 0.42
  local cx, cy = r.x + r.w / 2, r.y + r.h / 2
  local left, right, top, bottom = cx - s, cx + s, cy - s * 0.6, cy + s * 0.6
  local tip = left + s * 0.55
  ui.backend.set_color(color)
  ui.backend.polygon("line", { left, cy, tip, top, right, top, right, bottom, tip, bottom })
  local mx = (tip + right) / 2 + s * 0.08
  local arm = s * 0.28
  ui.backend.line(mx - arm, cy - arm, mx + arm, cy + arm)
  ui.backend.line(mx - arm, cy + arm, mx + arm, cy - arm)
end

--- Draw the keyboard if it is wanted. Call it last in the frame (after dialogs), so it is
--- above everything; it is an ambient layer that a dialog does not block.
---   when        "touch" (default): a finger tapped an editable field and the platform shows
---               no keyboard of its own; "focus": any editable field has focus (also after a
---               mouse click); "always"; "never" or false
---   layout      a name in `osk.layouts` or a layout table (default "qwerty"); a focused
---               field's `keyboard` option wins
---   rect        the area to dock in (default the window); the keyboard sits at its bottom
---   key_height  default the theme's touch target (44 px at scale 1)
---   gap         between keys (default theme space.xs)
--- Returns the rect it covers (also `ui:keyboard_cover()`), or nil when hidden.
function osk.widget(ui, opts)
  opts = opts or {}
  local state = ui:state("osk")
  if not osk.wanted(ui, opts.when or "touch", state) then
    state.repeating = nil
    return nil
  end

  local t = ui.theme
  local zone = find_zone(ui, ui.focus)
  local layout, layout_name = layout_of(ui, opts, zone)
  if state.layout ~= layout_name or not (layout.pages[state.page or ""]) then
    state.layout = layout_name
    state.page = layout.first
    state.shift, state.caps = false, false
  end
  state.first = layout.first
  local rows = layout.pages[state.page]

  local area = opts.rect or ui:root()
  local gap = opts.gap or t.space.xs
  local key_h = opts.key_height or t.target or ui:px(44)
  local panel_h = #rows * key_h + (#rows + 1) * gap
  local panel = rect.new(area.x, area.y + area.h - panel_h, area.w, panel_h)

  local units = 0
  for _, row in ipairs(rows) do
    local width = 0
    for _, key in ipairs(row) do width = width + (type(key) == "table" and key.w or 1) end
    units = math.max(units, width)
  end
  local max_w = opts.max_width or (layout.max_width and ui:px(layout.max_width)) or panel.w
  local inner_w = math.min(panel.w - gap * 2, max_w)
  local unit = (inner_w + gap) / units
  local inner_x = panel.x + (panel.w - inner_w) / 2

  ui:begin_layer({ id = "osk", rect = panel, capture = false, modal = false, keyboard = false,
    ambient = true })
  ui.backend.set_color(t.color.panel)
  ui.backend.rect("fill", panel.x, panel.y, panel.w, panel.h)
  ui.backend.set_color(t.color.line)
  ui.backend.rect("fill", panel.x, panel.y, panel.w, t.hairline)
  -- The panel itself is a zone, so a finger between two keys is not a tap on what is behind,
  -- and it does not blur the field either.
  ui:zone({ id = "osk", rect = panel, keep_focus = true, hold = false })

  local font = opts.font or t.font.body
  local held_any = false
  for row_index, row in ipairs(rows) do
    local width = 0
    for _, key in ipairs(row) do width = width + (type(key) == "table" and key.w or 1) end
    local x = inner_x + (units - width) * unit / 2
    local y = panel.y + gap + (row_index - 1) * (key_h + gap)
    for _, key in ipairs(row) do
      local w = (type(key) == "table" and key.w or 1) * unit - gap
      local r = rect.new(math.floor(x + 0.5), y, math.floor(w + 0.5), key_h)
      local id = osk.key_id(key)
      local action = type(key) == "table" and key.action or nil
      local active = ui:is_active(id)
      local on = (action == "shift" and (state.shift or state.caps))
      local fill = on and t.color.accent or (active and t.color.press
        or (action and t.color.panel2 or t.color.raised))
      ui.backend.set_color(fill)
      ui.backend.rect("fill", r.x, r.y, r.w, r.h, t.radius_sm)
      ui.backend.set_color(t.color.line)
      ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, t.radius_sm)

      local label = label_of(state, key)
      local ink = on and t.color.accent_ink or (action and t.color.ink_dim or t.color.ink)
      if ARROWS[action] then
        local s = math.min(r.w, r.h) * 0.5
        icons.draw(ui, ARROWS[action], rect.align(r, s, s, 0.5, 0.5), ink)
      elseif action == "backspace" then
        draw_backspace(ui, r, ink)
      elseif action ~= "space" then
        local key_font = action and (opts.small_font or t.font.small) or font
        text.draw(ui.backend, text.ellipsize(label, key_font, math.max(0, r.w - 4)), r.x,
          text.middle(r.y, r.h, key_font), { font = key_font, color = ink, align = "center", width = r.w })
      end
      ui:zone({ id = id, rect = r, role = "button", label = label, keep_focus = true,
        hold = false, cursor = "hand" })

      local repeats = action == nil or REPEATS[action]
      if repeats then
        -- Sent on the press, then repeated while held: what a hardware key does.
        if ui:is_pressed(id) then
          send(ui, state, key)
          state.repeating = { id = id, at = ui.time + (opts.repeat_delay or REPEAT_DELAY) }
        elseif active and state.repeating and state.repeating.id == id then
          held_any = true
          while ui.time >= state.repeating.at do
            send(ui, state, key)
            state.repeating.at = state.repeating.at + (opts.repeat_rate or REPEAT_RATE)
          end
          ui:request_frame(math.max(0.001, state.repeating.at - ui.time))
        end
        if ui:is_pressed(id) then held_any = true end
      elseif ui:clicked(id) then
        send(ui, state, key)
      end
      x = x + w + gap
    end
  end
  if not held_any then state.repeating = nil end
  ui:end_layer()
  ui:set_keyboard_cover(panel)
  return panel
end

--- Every character a layout can type, page by page, shifted forms included. For a test
--- that a layout reaches what it should.
function osk.characters(layout)
  layout = type(layout) == "string" and osk.layouts[layout] or layout
  local seen = {}
  for name, rows in pairs(layout.pages) do
    for _, row in ipairs(rows) do
      for _, key in ipairs(row) do
        if type(key) == "string" then
          seen[key] = true
          if name == layout.first then seen[key:upper()] = true end
        elseif key.text then
          seen[key.text] = true
          if key.shifted then seen[key.shifted] = true end
        elseif key.action == "space" then
          seen[" "] = true
        end
      end
    end
  end
  return seen
end

return osk
