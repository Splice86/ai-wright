-- The backend contract, and a headless one that proves it.
--
-- A backend is a table. It may draw to a GPU, a framebuffer, or a log; the toolkit only
-- calls these functions. `backend.stub` implements all of them without a display, so the
-- widget logic can be tested on CI, on a train, or over ssh -- and so a new port has an
-- executable specification to satisfy rather than a paragraph of prose.
--
-- Required drawing:
--   rect(mode, x, y, w, h, radius, width?)   mode "fill" | "line"
--   line(x1, y1, x2, y2, width?)     a hairline, or `width` pixels thick
--   circle(mode, x, y, radius, width?)
--   polygon(mode, points, width?)    flat {x1,y1,x2,y2,...}
--   print(text, x, y, decoration?)   at the current colour and font; decoration = true marks an
--                                    offset copy (a text shadow or outline), not more text, so a
--                                    recorder of visible text can skip it
--   draw_image(handle, x, y, w, h, tint, source?)
--                                    source = {x, y, w, h} in image pixels: draw that part only
--   set_color({r,g,b,a})             components 0..1
--   set_font(handle)
--   push_clip(x, y, w, h) / pop_clip()
--                                    x, y, w, h are in the current transform; the clip is their
--                                    screen-space bounding box, intersected with the one outside
--   set_dpi_scale?                   optional; the toolkit stays in logical pixels
--
-- Optional drawing (a caller tests for the function before it uses it):
--   width? above                     an outline width; a backend that ignores it draws hairlines
--   set_blend(mode)                  "alpha" (the default, also nil) | "add" | "multiply"
--   set_shader(handle|nil)           a host shader handle; nil clears it
--   push_transform(x, y, sx, sy, angle) / pop_transform()
--                                    translate, then rotate (radians), then scale; nests
--   canvas_new(w, h) -> handle, pixel_w, pixel_h   an offscreen picture at the window's DPI
--   canvas_begin(handle, x, y) / canvas_end()      draw into it (cleared; (x, y) at its corner;
--                                    no clip inside), then back to the target and clip outside
--   canvas_draw(handle, x, y, alpha?) / canvas_release(handle)
--                                    alpha (default 1) fades the premultiplied picture
--                                    `ui:cached` uses these; without them it calls its fn every frame
--
-- Required text:
--   new_font(size) -> handle         handle: getWidth(s), getHeight(), getWrap(s, w)
--   load_font(path, size) -> handle|nil
--   load_font_bytes(bytes, size) -> handle
--   load_font_file?(path, size) -> handle|nil   optional; a system face outside any sandbox,
--                                    read once and shared across sizes
--   new_image(path) -> handle|nil
--   image_size(handle) -> width, height
--
-- Required system (may return nil/false if unavailable):
--   size() -> width, height
--   dpi() -> number
--   clipboard_get() -> string|nil
--   clipboard_set(text)
--   cursor(kind) -> handle           "arrow" | "hand" | "ibeam" | "resize-h" | "resize-v"
--   use_cursor(handle)
--   set_title(text)
--   open_url(url)
--   capture(path, done)              write the current frame to a file
--   quit(code)                       optional; end the process (a driver's `quit` verb uses it)
--   platform() -> "linux" | "macos" | "windows" | "unknown"
--   mouse_position() -> x, y          optional; wheel events carry no coordinates
--   drop_event(dropped, directory) -> event   optional; a love.filedropped File or a
--                                    love.directorydropped path as a `file_drop` Ui event
--   text_input(on, x, y, w, h) -> shown   optional; ask for (or put away) the platform's
--                                    on-screen keyboard for a field at that rect. Answers true
--                                    only when the platform shows one (a desktop answers false,
--                                    and the built-in `osk` can take over)
--   has_screen_keyboard() -> bool    optional; does the platform have its own on-screen keyboard

local backend = {}

--- What `backend.check` requires. The optional drawing functions in the header are not listed:
--- a backend written before them still installs, and callers test for them.
backend.names = {
  "rect", "line", "circle", "polygon", "print", "draw_image", "set_color", "set_font",
  "push_clip", "pop_clip", "new_font", "new_image", "image_size",
}

--- Fail loudly at install time, not at the first redraw two hours into a session.
function backend.check(candidate)
  assert(type(candidate) == "table", "ai-wright: a backend must be a table")
  local missing = {}
  for _, name in ipairs(backend.names) do
    if type(candidate[name]) ~= "function" then missing[#missing + 1] = name end
  end
  assert(#missing == 0, "ai-wright: backend is missing " .. table.concat(missing, ", "))
  return candidate
end

--- A dashed polyline through flat `points` {x1,y1,x2,y2,...}, drawn with `b.line`, so any backend can
--- draw one. `opts`: dash (6), gap (4), width (hairline), phase (0: how far into the pattern the path
--- starts; advance it over time to march the dashes), closed (false: join the last point to the first).
--- The pattern runs on across corners, so a path of short segments dashes like one long one.
function backend.dashed(b, points, opts)
  opts = opts or {}
  local dash = math.max(0.5, opts.dash or 6)
  local period = dash + math.max(0, opts.gap or 4)
  local width = opts.width
  local count = #points
  if opts.closed and count >= 4 then count = count + 2 end
  local at = (opts.phase or 0) % period
  for index = 1, count - 3, 2 do
    local x1, y1 = points[index], points[index + 1]
    local x2, y2 = points[index + 2] or points[1], points[index + 3] or points[2]
    local dx, dy = x2 - x1, y2 - y1
    local length = math.sqrt(dx * dx + dy * dy)
    local travelled = 0
    while travelled < length do
      local step = math.min(length - travelled, (at < dash and dash or period) - at)
      if at < dash and step > 0 then
        local a, c = travelled / length, (travelled + step) / length
        b.line(x1 + dx * a, y1 + dy * a, x1 + dx * c, y1 + dy * c, width)
      end
      travelled = travelled + step
      at = (at + step) % period
    end
  end
end

-- -- affine transforms (the stub's; the LÖVE backend uses LÖVE's) -----------

--- {a, b, c, d, e, f}: x' = a*x + c*y + e, y' = b*x + d*y + f.
local IDENTITY = { 1, 0, 0, 1, 0, 0 }

local function compose(m, x, y, sx, sy, angle)
  local cos, sin = math.cos(angle or 0), math.sin(angle or 0)
  sx = sx or 1
  sy = sy or sx
  -- local = T(x, y) * R(angle) * S(sx, sy)
  local la, lb, lc, ld = cos * sx, sin * sx, -sin * sy, cos * sy
  return {
    m[1] * la + m[3] * lb, m[2] * la + m[4] * lb,
    m[1] * lc + m[3] * ld, m[2] * lc + m[4] * ld,
    m[1] * (x or 0) + m[3] * (y or 0) + m[5], m[2] * (x or 0) + m[4] * (y or 0) + m[6],
  }
end

--- The screen-space bounding box of rect (x, y, w, h) under `point(x, y) -> sx, sy`. Exact for a
--- translate or a scale; for a rotation it is the axis-aligned box around the turned rect, which is the
--- most a scissor can express.
function backend.clip_box(point, x, y, w, h)
  local x1, y1 = point(x, y)
  local x2, y2 = point(x + w, y)
  local x3, y3 = point(x, y + h)
  local x4, y4 = point(x + w, y + h)
  local left, top = math.min(x1, x2, x3, x4), math.min(y1, y2, y3, y4)
  local right, bottom = math.max(x1, x2, x3, x4), math.max(y1, y2, y3, y4)
  return left, top, right - left, bottom - top
end

--- Intersect screen rect {x, y, w, h} with `outer` (nil: no clip outside). Never negative.
function backend.intersect(outer, x, y, w, h)
  if not outer then return { x = x, y = y, w = w, h = h } end
  local left = math.max(outer.x, x)
  local top = math.max(outer.y, y)
  local right = math.min(outer.x + outer.w, x + w)
  local bottom = math.min(outer.y + outer.h, y + h)
  return { x = left, y = top, w = math.max(0, right - left), h = math.max(0, bottom - top) }
end

-- -- the headless backend ------------------------------------------------

local StubFont = {}
StubFont.__index = StubFont

function StubFont:getWidth(text)
  return #tostring(text) * self.char_width
end

function StubFont:getHeight()
  return self.line_height
end

--- Greedy wrap, by bytes -- enough for tests that only care about line counts. The real
--- backends use the font engine, which is the only thing that knows about kerning.
function StubFont:getWrap(text, width)
  local columns = math.max(1, math.floor(width / self.char_width))
  local lines = {}
  for paragraph in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
    if paragraph == "" then
      lines[#lines + 1] = ""
    else
      local line = ""
      for word in paragraph:gmatch("%S+%s*") do
        if #line > 0 and #line + #word > columns then
          lines[#lines + 1] = line
          line = word
        else
          line = line .. word
        end
      end
      lines[#lines + 1] = line:gsub("%s+$", "")
    end
  end
  if #lines == 0 then lines[1] = "" end
  return width, lines
end

function StubFont:setFilter() end

--- A backend that records instead of rendering. Returns the backend and its operation log.
--- `stub{ char_width = 8, line_height = 16 }` makes every measurement predictable, which is
--- exactly what a layout test wants.
function backend.stub(opts)
  opts = opts or {}
  local log = {}
  local clip = {}
  local font = setmetatable({
    char_width = opts.char_width or 8,
    line_height = opts.line_height or 16,
    size = opts.size or 14,
  }, StubFont)
  local dimensions = { width = opts.width or 1024, height = opts.height or 640 }

  local function record(op)
    log[#log + 1] = op
  end

  local stub = {
    log = log,
    font = font,
    color = { 1, 1, 1, 1 },
    current_font = font,
    clipboard = "",
    cursors = {},
    used_cursor = "arrow",
    captures = {},
    ops = 0,
  }

  function stub.rect(mode, x, y, w, h, radius, width)
    record({ op = "rect", mode = mode, x = x, y = y, w = w, h = h, radius = radius, width = width })
  end

  function stub.line(x1, y1, x2, y2, width)
    record({ op = "line", x1 = x1, y1 = y1, x2 = x2, y2 = y2, width = width })
  end

  function stub.circle(mode, x, y, radius, width)
    record({ op = "circle", mode = mode, x = x, y = y, r = radius, width = width })
  end

  function stub.polygon(mode, points, width)
    record({ op = "polygon", mode = mode, points = points, width = width })
  end

  function stub.print(text, x, y, decoration)
    record({ op = "print", text = text, x = x, y = y, font = stub.current_font,
      decoration = decoration or nil, color = stub.color })
  end

  local images = {}

  function stub.new_image(path)
    if opts.images == false then return nil end
    local handle = { path = path, width = opts.image_width or 64, height = opts.image_height or 64 }
    images[#images + 1] = handle
    return handle
  end

  function stub.image_size(handle)
    return handle.width or opts.image_width or 64, handle.height or opts.image_height or 64
  end

  function stub.draw_image(handle, x, y, w, h, tint, source)
    record({ op = "image", handle = handle, x = x, y = y, w = w, h = h, tint = tint, source = source })
  end

  stub.blend = "alpha"
  stub.shader = nil
  local BLENDS = { alpha = true, add = true, multiply = true }

  function stub.set_blend(mode)
    mode = mode or "alpha"
    assert(BLENDS[mode], "ai-wright: unknown blend mode " .. tostring(mode))
    stub.blend = mode
    record({ op = "blend", mode = mode })
  end

  function stub.set_shader(handle)
    stub.shader = handle
    record({ op = "shader", handle = handle })
  end

  -- The transform stack, so a clip pushed inside a zoom lands where LÖVE's would.
  local transforms = { IDENTITY }

  function stub.push_transform(x, y, sx, sy, angle)
    transforms[#transforms + 1] = compose(transforms[#transforms], x, y, sx, sy, angle)
    record({ op = "transform", x = x, y = y, sx = sx, sy = sy, angle = angle })
  end

  function stub.pop_transform()
    assert(#transforms > 1, "ai-wright: pop_transform without a push")
    transforms[#transforms] = nil
    record({ op = "untransform" })
  end

  --- Where (x, y) in the current transform lands on the screen.
  function stub.transform_point(x, y)
    local m = transforms[#transforms]
    return m[1] * x + m[3] * y + m[5], m[2] * x + m[4] * y + m[6]
  end

  function stub.set_color(color)
    stub.color = color
  end

  function stub.clear(color)
    record({ op = "clear", color = color })
  end

  function stub.set_font(handle)
    stub.current_font = handle or font
  end

  --- The op keeps the rect as given; `screen` is the scissor a GPU would set: transformed, then
  --- intersected with the clip outside it. `stub.clip()` is the one in force.
  function stub.push_clip(x, y, w, h)
    local sx, sy, sw, sh = backend.clip_box(stub.transform_point, x, y, w, h)
    local screen = backend.intersect(clip[#clip], sx, sy, sw, sh)
    clip[#clip + 1] = screen
    record({ op = "clip", x = x, y = y, w = w, h = h, screen = screen })
  end

  function stub.clip()
    return clip[#clip]
  end

  function stub.pop_clip()
    clip[#clip] = nil
    record({ op = "unclip" })
  end

  function stub.size()
    return dimensions.width, dimensions.height
  end

  function stub.set_size(w, h)
    dimensions.width, dimensions.height = w, h
  end

  function stub.new_font(size)
    if size == stub.font.size then return stub.font end
    return setmetatable({ char_width = stub.font.char_width, line_height = size + 2, size = size }, StubFont)
  end

  function stub.load_font()
    return nil
  end

  function stub.load_font_bytes(_bytes, size)
    return stub.new_font(size)
  end

  function stub.dpi()
    return opts.dpi or 1
  end

  function stub.clipboard_get()
    return stub.clipboard
  end

  function stub.clipboard_set(text)
    stub.clipboard = text or ""
  end

  function stub.cursor(kind)
    return kind
  end

  function stub.use_cursor(handle)
    stub.used_cursor = handle
  end

  function stub.set_title(title)
    stub.title = title
  end

  function stub.open_url(url)
    stub.url = url
    return true
  end

  function stub.platform()
    return opts.platform or "linux"
  end

  function stub.publish_accessibility(nodes, focus)
    stub.accessibility = nodes
    stub.accessibility_focus = focus
  end

  function stub.capture(path, done)
    record({ op = "capture", path = path })
    stub.captures[#stub.captures + 1] = path
    if done then done(true) end
  end

  function stub.quit(code)
    stub.quit_code = code or 0
  end

  --- `opts.screen_keyboard = true` plays a phone: `text_input` answers true and records.
  stub.text_inputs = {}
  function stub.text_input(on, x, y, w, h)
    stub.text_inputs[#stub.text_inputs + 1] = { on = on, x = x, y = y, w = w, h = h }
    stub.text_input_on = on and true or false
    return opts.screen_keyboard == true and on == true
  end

  function stub.has_screen_keyboard()
    return opts.screen_keyboard == true
  end

  function stub.ime_rect(x, y, w, h)
    stub.ime_position = { x = x, y = y, w = w, h = h }
  end

  function stub.clear_log()
    for index = #log, 1, -1 do log[index] = nil end
  end

  return stub, log
end

return backend
