-- In-window multiple windows: floating frames with a title bar, drag, resize, raise and close.
--
-- LÖVE has exactly one OS window. This is the other half of multi-window parity: several
-- `Ui` roots composed in one viewport, each with its own layer, focus and z-order. A host
-- that can open real windows gives each `Ui` its own `windows` set (or none) and owns ids.

local rect = require("modules.core.rect")
local text = require("modules.core.text")

local windows = {}
local WindowSet = {}
WindowSet.__index = WindowSet

function windows.new(opts)
  opts = opts or {}
  return setmetatable({
    rect = opts.rect or rect.new(0, 0, 800, 600),
    min_width = opts.min_width or 220,
    min_height = opts.min_height or 140,
    -- nil: the theme's, so the close button in the title bar is a target at every scale.
    title_height = opts.title_height,
    windows = {},
    order = {},
  }, WindowSet)
end

function WindowSet:add(spec)
  assert(spec.id, "a window needs an id")
  local win = {
    id = spec.id,
    title = spec.title or tostring(spec.id),
    rect = rect.copy(spec.rect or rect.new(20, 20, 360, 240)),
    build = spec.build,
    resizable = spec.resizable ~= false,
    closable = spec.closable ~= false,
    min_width = spec.min_width or self.min_width,
    min_height = spec.min_height or self.min_height,
    open = true,
  }
  self.windows[win.id] = win
  self:raise(win.id)
  return win
end

function WindowSet:get(id) return self.windows[id] end

function WindowSet:raise(id)
  for index = #self.order, 1, -1 do
    if self.order[index] == id then table.remove(self.order, index) break end
  end
  self.order[#self.order + 1] = id
end

function WindowSet:top()
  return self.order[#self.order]
end

function WindowSet:close(id)
  local win = self.windows[id]
  if not win then return end
  win.open = false
  for index = #self.order, 1, -1 do
    if self.order[index] == id then table.remove(self.order, index) break end
  end
end

function WindowSet:open(id)
  local win = self.windows[id]
  if not win then return end
  win.open = true
  self:raise(id)
end

function WindowSet:set_rect(id, r)
  local win = self.windows[id]
  if win then win.rect = rect.copy(r) end
end

local function clamp_rect(win, bounds)
  local width = math.max(win.min_width, math.min(win.rect.w, bounds.w))
  local height = math.max(win.min_height, math.min(win.rect.h, bounds.h))
  win.rect.w, win.rect.h = width, height
  win.rect.x = math.max(bounds.x, math.min(win.rect.x, bounds.x + bounds.w - width))
  win.rect.y = math.max(bounds.y, math.min(win.rect.y, bounds.y + bounds.h - height))
end

-- Was one of this layer's zones pressed this frame?
local function holds_press(ui, layer)
  for _, zone in ipairs(layer.zones) do
    if zone.id ~= nil and ui:is_pressed(zone.id) then return true end
  end
  return false
end

function WindowSet:draw(ui)
  local t = ui.theme
  local order = { unpack(self.order) }
  for _, id in ipairs(order) do
    local win = self.windows[id]
    if win and win.open then
      local r = win.rect
      ui:begin_layer({ id = "window:" .. id, rect = r, capture = false, modal = false })

      -- Frame and the zone behind its content. Content zones register later and win.
      ui.backend.set_color(t.color.panel)
      ui.backend.rect("fill", r.x, r.y, r.w, r.h, t.radius)
      ui.backend.set_color(t.color.line_strong)
      ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, t.radius)
      ui:zone({ id = id .. ":frame", rect = r, role = "window", label = win.title })

      local title_h = self.title_height or math.max(t.control - t.space.xs, t.min_target or 0)
      local title = rect.new(r.x + 1, r.y + 1, r.w - 2, title_h)
      ui.backend.set_color(t.color.panel2)
      ui.backend.rect("fill", title.x, title.y, title.w, title.h, t.radius)
      text.draw(ui.backend, win.title, title.x + 10,
        text.middle(title.y, title.h, t.font.small),
        { font = t.font.small, color = t.color.ink })
      ui:zone({ id = id .. ":title", rect = title, role = "windowtitle",
        label = win.title, draggable = true, cursor = "hand" })

      if ui:is_pressed(id .. ":title") then win.drag_origin = rect.copy(r) end
      if ui:is_dragging(id .. ":title") and win.drag_origin then
        local dx, dy = ui:drag_delta()
        r.x = win.drag_origin.x + dx
        r.y = win.drag_origin.y + dy
        clamp_rect(win, self.rect)
      end

      local close = rect.new(title.x + title.w - title_h, title.y, title_h, title_h)
      if win.closable then
        local hot = ui:is_hovered(id .. ":close")
        if hot then
          ui.backend.set_color(t.alpha(t.color.bad, 0.18))
          ui.backend.rect("fill", close.x, close.y, close.w, close.h, t.radius_sm)
        end
        local cx, cy = rect.center(close)
        ui.backend.set_color(hot and t.color.bad or t.color.mute)
        ui.backend.line(cx - 3, cy - 3, cx + 3, cy + 3)
        ui.backend.line(cx - 3, cy + 3, cx + 3, cy - 3)
        ui:zone({ id = id .. ":close", rect = close, role = "button", label = "Close " .. win.title,
          cursor = "hand", closes = true })
      end

      local closed = false
      if win.closable and ui:clicked(id .. ":close") then
        self:close(id)
        closed = true
      end

      if not closed and win.resizable then
        local grip = rect.new(r.x + r.w - 16, r.y + r.h - 16, 15, 15)
        ui.backend.set_color(ui:is_hovered(id .. ":resize") and t.color.mute or t.color.line_strong)
        for at = 0, 2 do
          ui.backend.line(grip.x + 10 + at * 2, grip.y + 4,
            grip.x + 10 + at * 2, grip.y + 13 - at * 2)
        end
        ui:zone({ id = id .. ":resize", rect = grip, role = "separator",
          label = "Resize " .. win.title, draggable = true, cursor = "resize" })
        if ui:is_pressed(id .. ":resize") then win.resize_origin = rect.copy(r) end
        if ui:is_dragging(id .. ":resize") and win.resize_origin then
          local dx, dy = ui:drag_delta()
          r.w = math.max(win.min_width, win.resize_origin.w + dx)
          r.h = math.max(win.min_height, win.resize_origin.h + dy)
          clamp_rect(win, self.rect)
        end
      end

      if not closed then
        local content = rect.inset(r, 1, title_h + 1, 1, 1)
        ui.backend.push_clip(content.x, content.y, content.w, content.h)
        if win.build then win.build(ui, content, win) end
        ui.backend.pop_clip()
      end
      local layer = ui:end_layer()
      -- A press on anything inside the window raises it. A control in the content takes the press
      -- from the frame behind it, so asking about the frame and title alone misses it.
      if win.open and holds_press(ui, layer) then self:raise(id) end
    end
  end
end

return windows
