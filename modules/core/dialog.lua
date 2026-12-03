-- Modal dialogs and toasts.
--
-- A dialog is a layer with a form in it: title, body, fields, buttons, one result. The
-- library owns whether it is open, so a caller draws it every frame and gets a result once:
--
--   dialog.open(ui, "rename", {
--     title = "Rename", fields = { { key = "name", label = "Name", value = old } },
--     buttons = { { label = "Cancel", value = false, key = "esc" },
--                 { label = "Rename", value = true, kind = "primary", default = true } },
--     on_result = function(res) if res.value then rename(res.values.name) end end,
--   })
--   -- ... later, every frame:
--   dialog.draw(ui, "rename")
--
-- Escape and a click outside both cancel. The default button answers Enter. A validation
-- function can refuse to close and say why. A button whose value is false or nil is a cancel:
-- it closes without validating (`validate = true` on the button validates anyway, `validate =
-- false` skips it for any value), and it is marked `closes` so an exerciser can hold it to that.
--
-- A dialog and a toast fade and slide in, and fade out (transition.lua): `transition = false`
-- or `duration = seconds` in the spec, `ui.theme.transition = 0` or `ui.reduced_motion = true`
-- turn that off. A dialog that is fading out is a replay of its last frame: no layer, no zones,
-- nothing that can take a click or a key.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local transition = require("modules.core.transition")

local dialog = {}

local function state_of(ui, id)
  return ui:state("dialog:" .. tostring(id))
end

local function finish(ui, id, state, result)
  if state.finished then return end
  state.finished = true
  result.values = result.values or state.values
  state.result = result
  state.spec = nil
  if state.on_result then state.on_result(result) end
end

--- Open (or replace) a dialog. `spec` in full:
---   title, body, width, fields, buttons, validate(values) -> ok, message, on_result(result)
function dialog.open(ui, id, spec)
  local state = state_of(ui, id)
  ui:invalidate()
  state.spec = spec
  state.values = {}
  state.error = nil
  state.result = nil
  state.finished = false
  state.opened = true
  state.on_result = spec.on_result
  state.motion = state.motion or {}
  state.motion_opts = { transition = spec.transition, duration = spec.duration }
  state.exit = nil
  for _, entry in ipairs(spec.fields or {}) do
    state.values[entry.key] = entry.value or ""
  end
  return state
end

function dialog.is_open(ui, id)
  return state_of(ui, id).spec ~= nil
end

function dialog.value(ui, id, key)
  return state_of(ui, id).values[key]
end

--- Close from code (a background job finished, the window is shutting down).
function dialog.close(ui, id, result)
  local state = state_of(ui, id)
  finish(ui, id, state, result or { dismissed = true })
end

local function fit_body(ui, spec, width)
  if not spec.body then return 0 end
  return text.height(spec.body, ui.theme.font.body, width)
end

local function field_height(ui, spec)
  local t = ui.theme
  return (spec.multiline and 92 or t.control)
end

local function dialog_height(ui, spec, width)
  local t = ui.theme
  local pad = t.space.lg
  local height = pad * 2 + text.line_height(t.font.title) + t.space.sm
  height = height + fit_body(ui, spec, width)
  for _, entry in ipairs(spec.fields or {}) do
    -- A checkbox carries its own label inside the control, so it does not reserve the label line a text field does.
    if entry.label and entry.type ~= "checkbox" then height = height + text.line_height(t.font.small) + 4 end
    height = height + field_height(ui, entry) + t.space.sm
  end
  if #(spec.fields or {}) > 0 then height = height + t.space.xs end
  if #(spec.buttons or {}) > 0 then height = height + t.control + t.space.md end
  -- Always one line for the error, whether or not there is one yet: `validate` can raise it *after* the panel is
  -- measured, and drawing it into space that was never reserved paints it through the last field. Reserving it
  -- costs a line of breathing room above the buttons; recomputing only when it appears costs the panel jumping.
  height = height + text.line_height(t.font.small) + 4
  if spec.footnote then height = height + text.line_height(t.font.small) + 4 end
  return math.max(height, 140)
end

--- The panel and everything in it, for a dialog that is open: the layer, the controls, the result.
-- Whether pressing this button runs `spec.validate`. Cancel must always be able to cancel.
local function validates(entry, spec)
  if not spec.validate then return false end
  if entry.validate ~= nil then return entry.validate ~= false end
  return entry.value ~= false and entry.value ~= nil
end

local function draw_panel(ui, id, state, spec, panel)
  local t = ui.theme
  local pad = t.space.lg
  local inner_w = panel.w - pad * 2

  ui:begin_layer({
    id = "dialog:" .. tostring(id),
    rect = panel,
    capture = true,
    modal = true,
    keyboard = true,
    dismiss = function(reason)
      finish(ui, id, state, { dismissed = true, reason = reason })
    end,
  })

  for _, entry in ipairs(spec.fields or {}) do
    if not entry.value and state.values[entry.key] == nil then
      state.values[entry.key] = ""
    end
  end

  ui.backend.set_color(t.color.shadow)
  ui.backend.rect("fill", panel.x + 3, panel.y + 5, panel.w, panel.h, t.radius + 2)
  widgets.fill(ui, panel, t.color.panel, t.radius + 2)
  widgets.stroke(ui, panel, t.color.line_strong, t.radius + 2)

  local y = panel.y + pad
  text.draw(ui.backend, spec.title or "", panel.x + pad, y, {
    font = t.font.title, color = t.color.ink,
  })
  y = y + text.line_height(t.font.title) + t.space.sm

  if spec.body then
    y = y + text.paragraph(ui.backend, spec.body, panel.x + pad, y, inner_w,
      { font = t.font.body, color = t.color.mute }) + t.space.sm
  end

  local submitted = false
  local first_focus = nil
  for index, entry in ipairs(spec.fields or {}) do
    local field_id = "dialog:" .. tostring(id) .. ":field:" .. entry.key
    if entry.type == "checkbox" then
      -- A checkbox owns its label and is one row; its value is the field's "0"/"1" string.
      local control = rect.new(panel.x + pad, y, inner_w, field_height(ui, entry))
      local on = state.values[entry.key] == "1" or state.values[entry.key] == true
      local value, changed = widgets.checkbox(ui, {
        id = field_id, rect = control, value = on, label = entry.label or entry.key,
      })
      if changed then
        state.values[entry.key] = tostring(value and "1" or "0")
        if entry.on_change then entry.on_change(value) end
      end
      if not first_focus then first_focus = field_id end
      y = y + control.h + t.space.sm
    else
      if entry.label then
        text.draw(ui.backend, entry.label, panel.x + pad, y,
          { font = t.font.small, color = t.color.mute })
        y = y + text.line_height(t.font.small) + 4
      end
      local control = rect.new(panel.x + pad, y, inner_w, field_height(ui, entry))
      local value, changed, accepted = field.widget(ui, {
        id = field_id, rect = control,
        value = state.values[entry.key], placeholder = entry.placeholder,
        password = entry.password, multiline = entry.multiline,
        -- The label is drawn above, by the dialog; `label` would make the field draw it again.
        zone_label = entry.label or entry.placeholder or entry.key, max_length = entry.max_length,
      })
      if changed then
        state.values[entry.key] = value
        if entry.on_change then entry.on_change(value) end
      end
      if accepted then submitted = true end
      if not first_focus then first_focus = field_id end
      y = y + control.h + t.space.sm
    end
    if index == #(spec.fields or {}) then y = y + t.space.xs end
  end

  if spec.footnote then
    text.draw(ui.backend, spec.footnote, panel.x + pad, y,
      { font = t.font.small, color = t.color.faint })
    y = y + text.line_height(t.font.small) + 4
  end

  local buttons = spec.buttons or { { label = "Close", value = true, default = true, kind = "primary" } }
  local default_button = nil
  for _, entry in ipairs(buttons) do
    if entry.default then default_button = entry end
  end

  local button_y = panel.y + panel.h - pad - t.control
  if state.error then
    -- In the line `dialog_height` reserves, ellipsized to the panel: a message that runs off the edge is a
    -- message nobody can read.
    text.draw(ui.backend, text.ellipsize(state.error, t.font.small, inner_w), panel.x + pad,
      panel.y + panel.h - pad - t.control - t.space.md - text.line_height(t.font.small),
      { font = t.font.small, color = t.color.bad })
  end

  local bx = panel.x + panel.w - pad
  local chosen = nil
  for index = #buttons, 1, -1 do
    local entry = buttons[index]
    local font = t.font.body
    local bw = math.max(84, font:getWidth(entry.label or "") + t.space.lg * 2)
    local control = rect.new(bx - bw, button_y, bw, t.control)
    local button_id = "dialog:" .. tostring(id) .. ":button:" .. index
    local enabled = entry.enabled ~= false
    if widgets.button(ui, {
      id = button_id, rect = control, label = entry.label,
      kind = entry.kind, enabled = enabled, closes = not validates(entry, spec) or nil,
    }) then
      chosen = entry
    end
    if entry.default and not first_focus then first_focus = button_id end
    bx = bx - bw - t.space.sm
  end

  -- Focus lands on the first field the first time the dialog appears, and on a field after
  -- that: a dialog must never open with the keyboard pointing at the program behind it.
  if state.opened then
    state.opened = false
    if first_focus then ui.focus = first_focus end
  end

  if submitted and default_button then chosen = default_button end
  if not chosen then
    local key = ui:take_key("enter")
    if key and default_button then chosen = default_button end
  end

  if chosen then
    local ok, message = true, nil
    if validates(chosen, spec) then ok, message = spec.validate(state.values) end
    if not ok then
      state.error = message or "That value will not do."
    else
      finish(ui, id, state, { value = chosen.value, dismissed = false,
        button = chosen.label, values = state.values })
    end
  end

  ui:end_layer()
end

--- A dialog that has closed, leaving: its last frame painted again, fading, with no layer.
local function draw_exit(ui, state)
  local exit = state.exit
  if not exit then return end
  local progress = transition.step(ui, state.motion, false, state.motion_opts)
  if progress <= 0 then
    state.exit = nil
    return
  end
  transition.replay(ui, exit.wash, progress, nil)
  transition.replay(ui, exit.panel, progress, { slide = ui.theme.space.sm })
end

local function take_result(state)
  local result = state.result
  state.result = nil
  return result
end

--- Draw the dialog if it is open. Returns its result on the frame it closes.
---   { value = <button value>, values = { ... }, dismissed = bool, reason = "escape"|"outside" }
function dialog.draw(ui, id)
  local state = state_of(ui, id)
  local spec = state.spec
  if state.result or not spec then
    if not spec then draw_exit(ui, state) end
    return take_result(state)
  end

  local t = ui.theme
  local pad = t.space.lg
  local width = math.min(spec.width or 460, math.max(240, ui.width - t.space.xxl * 2))
  local height = dialog_height(ui, spec, width - pad * 2)
  local panel = rect.align(ui:root(), width, height, 0.5, 0.5)

  -- The entrance moves the panel, never its zones: they are where the dialog will settle, so a
  -- click during the fade lands on the control it is aimed at.
  local progress = transition.step(ui, state.motion, true, state.motion_opts)
  local animated = transition.duration(ui, state.motion_opts) > 0
  local wash_ops, panel_ops
  -- The wash goes down before the layer, so the panel is never dimmed by its own overlay.
  transition.paint(ui, progress, nil, function()
    local function wash()
      ui.backend.set_color(t.color.overlay)
      ui.backend.rect("fill", 0, 0, ui.width, ui.height)
    end
    if animated then wash_ops = transition.record(ui, wash) else wash() end
  end)
  transition.paint(ui, progress, { slide = t.space.sm }, function()
    local function body() draw_panel(ui, id, state, spec, panel) end
    if animated then panel_ops = transition.record(ui, body) else body() end
  end)
  -- Kept every frame, so whichever frame turns out to be the last one is the picture that leaves.
  state.exit = animated and { wash = wash_ops, panel = panel_ops } or nil
  if state.result then return take_result(state) end
  return nil
end

-- -- sugar ---------------------------------------------------------------

function dialog.alert(ui, id, o)
  dialog.open(ui, id, {
    title = o.title or "Notice",
    body = o.body,
    width = o.width,
    buttons = { { label = o.label or "OK", value = true, kind = "primary", default = true } },
    on_result = o.on_result,
  })
end

function dialog.confirm(ui, id, o)
  dialog.open(ui, id, {
    title = o.title or "Are you sure?",
    body = o.body,
    width = o.width,
    buttons = {
      { label = o.cancel or "Cancel", value = false, key = "esc" },
      { label = o.ok or "Continue", value = true, kind = o.kind or "primary", default = true },
    },
    on_result = o.on_result,
  })
end

function dialog.prompt(ui, id, o)
  dialog.open(ui, id, {
    title = o.title or "Enter a value",
    body = o.body,
    width = o.width,
    fields = {
      { key = "value", label = o.label, value = o.value or "",
        placeholder = o.placeholder, password = o.password },
    },
    buttons = {
      { label = o.cancel or "Cancel", value = false, key = "esc" },
      { label = o.ok or "OK", value = true, kind = "primary", default = true },
    },
    validate = o.validate,
    on_result = o.on_result,
  })
end

-- -- toasts --------------------------------------------------------------

--- A short message that is drawn over everything and captures nothing. Calling with text
--- starts its life; calling again restarts it when the text is new or the previous frame did
--- not pass it (the same text passed every frame only keeps drawing it); `seconds` defaults
--- to 3. It slides up and fades in, and fades
--- out after it expires (`transition = false` or `duration` to change that); while it fades
--- out it is not a layer. Returns true while it is live.
function dialog.toast(ui, o)
  local id = "toast:" .. tostring(o.id)
  local state = ui:state(id)
  -- A toast is a wall-clock event, not an animation: an idle window still has to wake and
  -- remove it. `ui.time` only advances on frames, which is exactly what an idle window has none
  -- of. The fade is an animation, so it runs on `dt` like every other one.
  local now = ui:now()
  if o.text then
    -- Passing the same text on every frame is how a caller *draws* a toast, and it must not
    -- resurrect one that has already gone. Text that is new, or that comes after a frame
    -- without it, is a new request: it shows again, even when it says the same thing.
    local continued = o.text == state.text and state.text_frame ~= nil
      and state.text_frame >= ui.frame - 1
    if not continued then
      state.text = o.text
      state.tone = o.tone
      state.until_time = now + (o.seconds or 3)
      state.expired = false
    end
    state.text_frame = ui.frame
  end
  if not state.text then return false end
  if not state.expired and now > (state.until_time or 0) then state.expired = true end
  local live = not state.expired
  state.motion = state.motion or {}
  local progress = transition.step(ui, state.motion, live, o)
  if not live and progress <= 0 then return false end
  if live then ui:request_frame(math.max(0, (state.until_time or now) - now) + 0.01) end

  local t = ui.theme
  local font = t.font.small
  local width = math.min(ui.width - t.space.xl * 2, font:getWidth(state.text) + t.space.xl * 2)
  local height = font:getHeight() + t.space.md * 2
  local box = rect.new((ui.width - width) / 2, ui.height - height - t.space.xl, width, height)
  local tone = state.tone or t.color.ink

  if live then ui:begin_layer({ id = id, rect = box, capture = false, modal = false, keyboard = false }) end
  transition.paint(ui, progress, { slide = t.space.md }, function()
    widgets.fill(ui, box, t.color.panel2, t.radius)
    widgets.stroke(ui, box, t.alpha(tone, 0.5), t.radius)
    text.draw(ui.backend, state.text, box.x, text.middle(box.y, box.h, font), {
      font = font, color = tone, align = "center", width = box.w,
    })
  end)
  if live then ui:end_layer() end
  return live
end

return dialog
