-- The video widget: a stream's newest frame in a rect, or what the stream is doing instead.
--
--   local video = require("modules.video")
--   video.widget(ui, { id = "cam:door", rect = r, stream = cam, fit = "contain" })
--
-- It draws the frame fitted ("contain" letterboxes, "cover" fills and crops, "stretch"),
-- or, before the first frame and after a failure, a panel saying "connecting…" or
-- "offline: connection refused (retry in 4s)". A frame that has stopped arriving is still
-- drawn, with the state over it, so a stalled camera is not mistaken for a still scene.
--
-- Its zone has role "image", label (opts.alt, else the stream's label: the URL with
-- credentials hidden) and value (the state and resolution: "playing 640x360"), so a
-- plan can check that a camera is live without looking at pixels.
--
-- `opts.stream` needs only image(), status() and describe(), so a test can pass a stand-in.
--
-- Boundaries: presentation. It reads the stream; it does not start, stop or change it.
local image = require("modules.core.image")
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

local PLACEHOLDER = { connecting = "connecting\u{2026}" }

--- opts: id, rect, stream, fit ("contain" default | "cover" | "stretch"), alt, tint.
--- Returns the rect the frame was drawn in, or nil when there was no frame.
return function(ui, o)
  assert(o and o.id ~= nil and o.rect, "video.widget needs an id and a rect")
  local t = ui.theme
  local box = o.rect
  local stream = o.stream
  local handle = stream and stream:image() or nil
  local state = stream and (stream:status().state) or "closed"
  local value = stream and stream:describe() or "no stream"
  local drawn = nil

  if handle then
    local width, height = ui.backend.image_size(handle)
    drawn = image.fit(box, width, height, o.fit)
    local clip = rect.intersect(box, drawn)
    if clip then
      ui.backend.push_clip(clip.x, clip.y, clip.w, clip.h)
      ui.backend.draw_image(handle, drawn.x, drawn.y, drawn.w, drawn.h, o.tint)
      ui.backend.pop_clip()
    end
  else
    ui.backend.set_color(t.color.panel)
    ui.backend.rect("fill", box.x, box.y, box.w, box.h, t.radius)
    ui.backend.set_color(t.color.line)
    ui.backend.rect("line", box.x, box.y, box.w, box.h, t.radius)
  end

  if not handle or state ~= "playing" then
    local font = t.font.body
    local line = font:getHeight() + t.space.sm * 2
    local band = rect.new(box.x, box.y + (box.h - line) / 2, box.w, line)
    if handle then
      ui.backend.set_color(t.alpha(t.color.panel, 0.85))
      ui.backend.rect("fill", band.x, band.y, band.w, band.h, 0)
    end
    widgets.label(ui, {
      rect = rect.inset(band, t.space.sm), text = PLACEHOLDER[state] or value,
      color = t.color.mute, align = "center",
    })
  end

  ui:zone({ id = o.id, rect = box, role = "image", label = o.alt or (stream and stream.label) or "video",
    value = value })
  return drawn
end
