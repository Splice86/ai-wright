-- Flows on screen: a button that fires a flow, the live result of a flow (status, streamed
-- text, the picture, when it last ran, its error), and the notifications flows send. Built
-- from ai-wright widgets; it owns no flow state, only reads the engine and the display.
--
--   local FlowsUi = require("modules.rules.ui.flows")
--   -- between ui:begin_frame and ui:end_frame
--   FlowsUi.button(ui, { id = "site", rect = r1, label = "Check the site", engine = kit.engine })
--   FlowsUi.result(ui, { id = "site:result", rect = r2, engine = kit.engine, flow = "site", display = kit.display })
--   FlowsUi.toasts(ui, kit.display)
--
-- The button is a widgets.button whose press is fed to the engine as the fact
-- { type = "ui", action = "press", id = <id> }, which a flow's trigger matches:
-- `when = { { on = "fact", type = "ui", match = { action = "press", id = "site" } } }`.
-- That is all it does; written by hand it is three lines:
--   if widgets.button(ui, { id = "site", rect = r, label = "Check" }) then
--     engine:feed({ type = "ui", action = "press", id = "site" })
--   end
--
-- Zones: the button (role button, value "running" / "idle"); the result is a panel whose
-- status line is a text zone `<id>:status` (value "running ask", "ok 12:03:04", "failed: ..."),
-- the answer `<id>:text`, and the picture `<id>:image` (role image).
--
-- Boundaries: UI. It reads the engine's runner and the display; a press is the only thing
-- it sends, as a fact.
local widgets = require("modules.core.widgets")
local image = require("modules.core.image")
local dialog = require("modules.core.dialog")
local rect = require("modules.core.rect")
local Eval = require("modules.rules.eval")

local FlowsUi = {}

--- The fact a press sends.
function FlowsUi.press_fact(id) return { type = "ui", action = "press", id = id } end

--- A button that fires a flow. o: id (also the fact's id unless o.press), rect, label,
--- engine, flow (the flow id, for the running state; default o.press or o.id), kind
--- (default "primary"), enabled. Returns true on the frame it was pressed.
function FlowsUi.button(ui, o)
  local press = o.press or o.id
  local flow = o.flow or press
  local running = false
  if o.engine and o.engine.runner then running = o.engine.runner:busy(flow) > 0 end
  local label = o.label or tostring(press)
  assert(o.rect, "FlowsUi.button needs a rect (size it with widgets.button_width)")
  local pressed = widgets.button(ui, { id = o.id, rect = o.rect,
    label = label, kind = o.kind or "primary", enabled = o.enabled, value = running and "running" or "idle" })
  if pressed and o.engine then o.engine:feed(FlowsUi.press_fact(press)) end
  return pressed
end

local function handle_for(ui, id, picture)
  local state = ui:state(id .. ":picture")
  if state.source ~= picture then
    state.source = picture
    state.handle = nil
    if type(picture) == "userdata" and love and love.graphics and love.graphics.newImage then
      -- An ImageData from a camera step: made into an Image once per picture (main thread).
      local ok, handle = pcall(love.graphics.newImage, picture)
      state.handle = ok and handle or nil
    elseif picture ~= nil and ui.backend.new_image then
      local ok, handle = pcall(ui.backend.new_image, picture)
      state.handle = ok and handle or nil
    end
  end
  return state.handle
end

--- What the result widget shows, as plain values (so a test or an agent can read it without
--- drawing): { status, line, text, image, error, running }.
function FlowsUi.view(o)
  local engine, flow = o.engine, o.flow
  local run = engine and engine:latest(flow)
  local slot = o.display and o.display:get(o.slot or flow) or nil
  local out = { status = run and run.status or "idle" }
  local offset = engine and engine.offset or 0
  local function stamp(t) return Eval.clock_text(Eval.day_seconds(t, offset), true) end
  if not run then
    out.line = "not run yet"
  elseif run.status == "running" then
    local current
    for _, entry in ipairs(run.steps) do if entry.status == "running" then current = entry end end
    out.running = true
    out.line = "running" .. (current and (" " .. current.id) or "")
    if current and run.live[current.id] ~= nil then out.text = run.live[current.id] end
  elseif run.status == "failed" then
    out.error = run.error and run.error.message or "failed"
    out.line = "failed at " .. stamp(run.ended or run.started) .. ": " .. out.error
  else
    out.line = run.status .. " " .. stamp(run.ended or run.started) .. string.format(" (%.1f s)", run.duration or 0)
  end
  if slot then
    if out.text == nil and slot.text ~= nil then out.text = slot.text end
    out.image = slot.image
    if slot.error and not out.error and out.status ~= "ok" then out.error = slot.error end
  end
  if type(out.text) ~= "string" and out.text ~= nil then out.text = tostring(out.text) end
  return out
end

--- A flow's live result. o: id, rect, engine, flow, display, slot (default the flow id),
--- title (default the flow's name), image_width (default 40% of the rect).
function FlowsUi.result(ui, o)
  local t = ui.theme
  local view = FlowsUi.view(o)
  local rule = o.engine and o.engine:rule(o.flow)
  local inner = widgets.panel(ui, { rect = o.rect, title = o.title or (rule and (rule.name or rule.id)) or o.flow,
    right = view.status })
  local line_h = t.font.small:getHeight()
  local status_r = rect.new(inner.x, inner.y, inner.w, line_h)
  local text_x = status_r.x
  if view.running then
    widgets.activity(ui, { rect = rect.new(inner.x, inner.y, line_h, line_h) })
    text_x = inner.x + line_h + t.space.sm
  end
  widgets.label(ui, { id = o.id .. ":status", rect = rect.new(text_x, inner.y, inner.x + inner.w - text_x, line_h),
    text = view.line, font = t.font.small, color = view.error and t.color.bad or t.color.mute, zone = true })
  local body = rect.new(inner.x, inner.y + line_h + t.space.sm, inner.w, math.max(0, inner.h - line_h - t.space.sm))
  local text_r = body
  local handle = view.image ~= nil and handle_for(ui, o.id, view.image) or nil
  if handle then
    local w = math.floor(o.image_width or body.w * 0.4)
    image.widget(ui, { id = o.id .. ":image", rect = rect.new(body.x, body.y, w, body.h), image = handle, fit = "contain",
      alt = "picture from " .. tostring(o.flow) })
    text_r = rect.new(body.x + w + t.space.md, body.y, math.max(0, body.w - w - t.space.md), body.h)
  end
  widgets.label(ui, { id = o.id .. ":text", rect = text_r, text = view.text or "", wrap = true, zone = true })
  return view
end

local TONES = { good = "ok", ok = "ok", warn = "warn", bad = "bad", info = "ink" }

--- Draw the newest notification from the display as a toast. Call once a frame, last.
function FlowsUi.toasts(ui, display)
  local toast = display and display:latest_toast()
  if not toast then return false end
  local t = ui.theme
  return dialog.toast(ui, { id = "flows:" .. toast.seq, text = toast.text, seconds = toast.seconds or 4,
    tone = t.color[TONES[toast.level] or "ink"] })
end

return FlowsUi
