-- The LÖVE backend: the only file in this library allowed to say `love.*`.
--
-- Everything the toolkit needs is here, including the event adapter: LÖVE's callbacks push
-- normalized events into one queue, and `input.lua` owns the vocabulary. A port to another
-- host writes this file again and changes nothing above it.

local input = require("modules.core.input")
local contract = require("modules.core.backend")
local Batch = require("modules.core.batch")

local backend = {}

local font_cache = {}
local image_cache = {}
local cursors = {}
local clips = {}

local function mods()
  local down = love.keyboard.isDown
  return {
    ctrl = down("lctrl", "rctrl"),
    shift = down("lshift", "rshift"),
    alt = down("lalt", "ralt"),
    cmd = down("lgui", "rgui"),
  }
end

backend.mods = mods

-- -- draw batching (opt-in) -------------------------------------------------
--
-- Off by default: every draw goes to LÖVE when it is called, as it always has. With
-- `backend.batching(true)` the draws a Ui frame makes are recorded instead and submitted
-- reordered at each flush, grouped by texture and scissor so LÖVE can batch them, never
-- moving a draw past one it overlaps (`modules/core/batch.lua`). A flush happens at the end
-- of every Ui frame, at every layer boundary, and before anything the recorder cannot
-- reorder: a blend mode, a shader, a transform push or pop, a clear, a capture. Code that
-- draws with `love.graphics` directly inside a frame calls `backend.flush()` first, or
-- draws inside `ui:raw(fn)`, which does. "Draw batching (opt-in)" in docs/PERFORMANCE.md.

local rec = nil          -- the recorder, while batching is on
local frames_open = 0    -- Ui frames begun and not yet ended; draws are recorded while > 0
local raw_depth = 0      -- open `raw_begin`s: direct LÖVE drawing, nothing recorded meanwhile
local recording = false  -- rec ~= nil and frames_open > 0 and raw_depth == 0
local clip_ids = 0       -- each pushed scissor gets its own id, so draws under it batch together
local clip_depth = 0     -- how many clips are in force (the stack is `clips`, below)

--- Turn draw batching on or off (default off). Turning it off submits what is pending.
--- Returns whether it was on.
function backend.batching(on)
  local was = rec ~= nil
  if on and not rec then
    rec = Batch.recorder(love.graphics)
    local r, g, b, a = love.graphics.getColor()
    rec:set_color(r, g, b, a)
    rec:set_font(love.graphics.getFont())
    local top = clips[clip_depth]
    if top then rec:set_clip(top.id, top.x, top.y, top.w, top.h) end
  elseif not on and rec then
    rec:flush()
    rec = nil
  end
  recording = rec ~= nil and frames_open > 0 and raw_depth == 0
  return was
end

--- Is batching on?
function backend.batching_on()
  return rec ~= nil
end

--- Submit every recorded draw now. A no-op when batching is off or nothing is pending.
--- Call it before drawing with `love.graphics` directly in the middle of a Ui frame.
function backend.flush()
  if rec then rec:flush() end
end

--- A Ui frame begins: draws are recorded from now until the matching `batch_end`. Ui calls
--- these; nothing else needs to.
function backend.batch_begin()
  frames_open = frames_open + 1
  recording = rec ~= nil and raw_depth == 0
  if rec then rec:resync() end      -- a direct draw since may have changed the colour or font
end

--- A Ui frame ends: flush, and stop recording when no other frame is open.
function backend.batch_end()
  if frames_open > 0 then frames_open = frames_open - 1 end
  if rec then rec:flush() end
  recording = rec ~= nil and frames_open > 0 and raw_depth == 0
end

--- Direct LÖVE drawing begins (`ui:raw` calls this): flush, and draw everything straight
--- through until the matching `raw_end`, so backend draws and `love.graphics` draws inside it
--- keep the order they were made in, and `set_color`/`set_font` reach LÖVE at once.
function backend.raw_begin()
  if rec then rec:flush() end
  raw_depth = raw_depth + 1
  recording = false
end

--- Direct drawing ends: recording resumes if a frame is open.
function backend.raw_end()
  if raw_depth > 0 then raw_depth = raw_depth - 1 end
  recording = rec ~= nil and frames_open > 0 and raw_depth == 0
  if rec then rec:resync() end
end

--- Throw away what is pending and forget open frames: for a host recovering from a frame
--- that raised before it ended, so the next frame does not draw the broken one's leftovers.
function backend.batch_reset()
  backend.canvas_unwind()
  frames_open, raw_depth = 0, 0
  recording = false
  if rec then rec:discard() end
end

--- The recorder itself, while batching is on (for tools: the benchmark times its planner).
function backend.batch_recorder()
  return rec
end

--- What batching did since it was turned on: { flushes, draws, batches, dropped } (nil when off).
function backend.batch_stats()
  return rec and rec.stats or nil
end

-- A state change the recorder cannot reorder past: submit what is pending first.
local function barrier()
  if recording then rec:flush() end
end

-- -- drawing -------------------------------------------------------------

-- An outline `width` is set for one call and put back, so a thick line never leaks into the next
-- widget's hairline. No width: exactly the call it always was.
local function stroked(width, draw, ...)
  if not width then return draw(...) end
  local previous = love.graphics.getLineWidth()
  love.graphics.setLineWidth(width)
  draw(...)
  love.graphics.setLineWidth(previous)
end

function backend.rect(mode, x, y, w, h, radius, width)
  if recording then return rec:rect(mode, x, y, w, h, radius, width) end
  stroked(mode == "line" and width, love.graphics.rectangle, mode, x, y, w, h, radius or 0, radius or 0)
end

function backend.line(x1, y1, x2, y2, width)
  if recording then return rec:line(x1, y1, x2, y2, width) end
  stroked(width, love.graphics.line, x1, y1, x2, y2)
end

function backend.circle(mode, x, y, radius, width)
  if recording then return rec:circle(mode, x, y, radius, width) end
  stroked(mode == "line" and width, love.graphics.circle, mode, x, y, radius)
end

function backend.polygon(mode, points, width)
  if recording then return rec:polygon(mode, points, width) end
  stroked(mode == "line" and width, love.graphics.polygon, mode, points)
end

function backend.print(content, x, y)
  if recording then return rec:print(content, x, y) end
  love.graphics.print(content, x, y)
end

function backend.new_image(path)
  if not path or path == "" then return nil end
  if not love.filesystem.getInfo(path) then return nil end
  local ok, handle = pcall(love.graphics.newImage, path)
  if not ok or not handle then return nil end
  image_cache[path] = handle
  return handle
end

function backend.image_size(handle)
  return handle:getDimensions()
end

local WHITE = { 1, 1, 1, 1 }

-- One Quad, re-pointed per draw: a sprite sheet drawn a thousand times a frame makes no garbage.
local quad

--- `source` = {x, y, w, h} in image pixels draws that part of the image into (x, y, w, h).
function backend.draw_image(handle, x, y, w, h, tint, source)
  local color = tint or WHITE
  if recording then
    return rec:image(handle, x, y, w, h, color[1], color[2], color[3], color[4] or 1, source)
  end
  love.graphics.setColor(color[1], color[2], color[3], color[4] or 1)
  local width, height = handle:getDimensions()
  if source then
    if quad then
      quad:setViewport(source.x, source.y, source.w, source.h, width, height)
    else
      quad = love.graphics.newQuad(source.x, source.y, source.w, source.h, width, height)
    end
    love.graphics.draw(handle, quad, x, y, 0, w / source.w, h / source.h)
    return
  end
  love.graphics.draw(handle, x, y, 0, w / width, h / height)
end

-- "multiply" darkens by the source colour, which LÖVE only defines on premultiplied alpha.
local BLEND = {
  alpha = { "alpha", "alphamultiply" },
  add = { "add", "alphamultiply" },
  multiply = { "multiply", "premultiplied" },
}

function backend.set_blend(mode)
  local blend = BLEND[mode or "alpha"]
  if not blend then error("ai-wright: unknown blend mode " .. tostring(mode), 2) end
  barrier()
  love.graphics.setBlendMode(blend[1], blend[2])
end

function backend.set_shader(handle)
  barrier()
  if handle then love.graphics.setShader(handle) else love.graphics.setShader() end
end

--- Translate, then rotate, then scale: a zoomed or offset panel draws in its own coordinates.
function backend.push_transform(x, y, sx, sy, angle)
  barrier()
  love.graphics.push("transform")
  love.graphics.translate(x or 0, y or 0)
  if angle and angle ~= 0 then love.graphics.rotate(angle) end
  if sx or sy then love.graphics.scale(sx or 1, sy or sx or 1) end
end

function backend.pop_transform()
  barrier()
  love.graphics.pop()
end

function backend.clear(color)
  barrier()
  love.graphics.clear(color[1], color[2], color[3], color[4] or 1)
end

-- While recording, the colour and font are the recorder's: each draw keeps its own, and a
-- flush leaves LÖVE's set to the current ones.
function backend.set_color(color)
  if rec then
    rec:set_color(color[1], color[2], color[3], color[4] or 1)
    if recording then return end
  end
  love.graphics.setColor(color[1], color[2], color[3], color[4] or 1)
end

function backend.set_font(handle)
  if rec then
    rec:set_font(handle)
    if recording then return end
  end
  love.graphics.setFont(handle)
end

--- Clips nest: each push intersects the previous rectangle, each pop restores it. Without
--- the intersection a panel inside a scroll view would draw outside its own panel.
---
--- The rect is in the current transform (a `push_transform`, or a camera's own translate and
--- scale); a scissor is in screen space and ignores transforms, so the rect is carried there
--- first. Under a rotation the clip is the screen box around the turned rect.
---
--- The stack keeps its rect tables between frames (`clip_depth` is how many are in force), so a
--- label that clips itself every frame makes no garbage.
function backend.push_clip(x, y, w, h)
  local sx, sy, sw, sh = contract.clip_box(love.graphics.transformPoint, x, y, w, h)
  local outer = clips[clip_depth]
  if outer then
    local left, top = math.max(outer.x, sx), math.max(outer.y, sy)
    local right, bottom = math.min(outer.x + outer.w, sx + sw), math.min(outer.y + outer.h, sy + sh)
    sx, sy, sw, sh = left, top, math.max(0, right - left), math.max(0, bottom - top)
  end
  clip_depth = clip_depth + 1
  local next_clip = clips[clip_depth]
  if next_clip then
    next_clip.x, next_clip.y, next_clip.w, next_clip.h = sx, sy, sw, sh
  else
    next_clip = { x = sx, y = sy, w = sw, h = sh }
    clips[clip_depth] = next_clip
  end
  clip_ids = clip_ids + 1
  next_clip.id = clip_ids
  if rec then
    rec:set_clip(clip_ids, sx, sy, sw, sh)
    if recording then return end      -- the scissor is set per draw at the flush
  end
  love.graphics.setScissor(sx, sy, sw, sh)
end

function backend.pop_clip()
  if clip_depth > 0 then clip_depth = clip_depth - 1 end
  local current = clips[clip_depth]
  if rec then
    if current then rec:set_clip(current.id, current.x, current.y, current.w, current.h) else rec:set_clip(0) end
    if recording then return end
  end
  if current then
    love.graphics.setScissor(current.x, current.y, current.w, current.h)
  else
    love.graphics.setScissor()
  end
end

-- -- canvases (ui:cached) ------------------------------------------------
--
-- A cached region is rendered into a canvas once and drawn from it while it stays valid
-- (modules/core/cache.lua). Rendering into one switches the render target, so it is a barrier;
-- inside it the clip stack starts empty (a scissor is relative to the target), and the one
-- outside comes back at the end. Drawing one is a barrier too: it needs premultiplied blending.

local canvas_open = {}   -- { clips, depth } saved by each open canvas_begin

--- A canvas `w` x `h` in logical pixels, at the window's DPI. Returns it, its pixel width and
--- height; nil when the host cannot make one.
function backend.canvas_new(w, h)
  if not love.graphics.newCanvas then return nil end
  local dpi = love.graphics.getDPIScale and love.graphics.getDPIScale() or 1
  local ok, canvas = pcall(love.graphics.newCanvas, w, h, { dpiscale = dpi })
  if not ok or not canvas then return nil end
  local pw, ph = canvas:getPixelDimensions()
  return canvas, pw, ph
end

--- Draws from now until `canvas_end` land in `canvas`, cleared to transparent, with the logical
--- point (x, y) at its top-left corner and no clip in force.
function backend.canvas_begin(canvas, x, y)
  if rec then rec:flush() end
  canvas_open[#canvas_open + 1] = { clips = clips, depth = clip_depth }
  clips, clip_depth = {}, 0
  love.graphics.push("all")
  love.graphics.setCanvas(canvas)
  love.graphics.origin()
  love.graphics.translate(-x, -y)
  love.graphics.setScissor()
  love.graphics.setBlendMode("alpha", "alphamultiply")
  love.graphics.clear(0, 0, 0, 0)
  if rec then rec:set_clip(0); rec:resync() end
end

--- Back to the screen (or the canvas outside), with its clip, transform, colour and font.
function backend.canvas_end()
  if rec then rec:flush() end
  local saved = table.remove(canvas_open)
  if not saved then return end
  love.graphics.pop()
  clips, clip_depth = saved.clips, saved.depth
  if rec then
    local top = clips[clip_depth]
    if top then rec:set_clip(top.id, top.x, top.y, top.w, top.h) else rec:set_clip(0) end
    rec:resync()
  end
end

--- Close every open canvas (a frame raised inside one): the screen is the target again.
function backend.canvas_unwind()
  while #canvas_open > 0 do
    local saved = table.remove(canvas_open)
    pcall(love.graphics.pop)
    clips, clip_depth = saved.clips, saved.depth
  end
end

--- Draw a canvas made by `canvas_new` at (x, y), its pixels as rendered (premultiplied alpha),
--- faded by `fade` (0..1, default 1).
function backend.canvas_draw(canvas, x, y, fade)
  barrier()
  local r, g, b, a = love.graphics.getColor()
  local mode, alpha = love.graphics.getBlendMode()
  love.graphics.setBlendMode("alpha", "premultiplied")
  fade = fade or 1
  love.graphics.setColor(fade, fade, fade, fade)
  love.graphics.draw(canvas, x, y)
  love.graphics.setBlendMode(mode, alpha)
  love.graphics.setColor(r, g, b, a)
end

function backend.canvas_release(canvas)
  canvas:release()
end

-- -- text ----------------------------------------------------------------

function backend.new_font(size)
  local cached = font_cache[size]
  if not cached then
    cached = love.graphics.newFont(size)
    font_cache[size] = cached
  end
  return cached
end

function backend.load_font(path, size)
  if not love.filesystem.getInfo(path) then return nil end
  local ok, font = pcall(love.graphics.newFont, path, size)
  if ok and font then
    font_cache[path .. ":" .. size] = font
    return font
  end
  return nil
end

function backend.load_font_bytes(bytes, size)
  local data = love.filesystem.newFileData(bytes, "face.ttf")
  return love.graphics.newFont(data, size)
end

--- An absolute path read with io: development-only, used to try system faces that LÖVE's
--- sandboxed filesystem cannot see.
function backend.file_bytes(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local bytes = handle:read("*a")
  handle:close()
  return bytes
end

-- One FileData per face file, shared by every size. The theme loads six sizes and a dozen
-- fallbacks; reading each file per size held six copies of a 20 MB CJK collection. `false`
-- remembers a path that is not there, so a missing face costs one failed open, not six.
local face_data = {}

--- A font from a file outside the sandbox (a system face), at `size`. nil when it is missing
--- or not a face LÖVE can load.
function backend.load_font_file(path, size)
  local data = face_data[path]
  if data == nil then
    local bytes = backend.file_bytes(path)
    data = false
    if bytes then
      local ok, made = pcall(love.filesystem.newFileData, bytes, path:match("[^/\\]+$") or "face.ttf")
      if ok then data = made end
    end
    face_data[path] = data
  end
  if not data then return nil end
  local ok, font = pcall(love.graphics.newFont, data, size)
  if ok and font then return font end
  return nil
end

-- -- system --------------------------------------------------------------

function backend.size()
  return love.graphics.getDimensions()
end

function backend.dpi()
  return love.window and love.window.getDPIScale and love.window.getDPIScale() or 1
end

--- Where the pointer is right now. A touchpad wheel carries no coordinates of its own, so a
--- shell cannot rely on the last mousemove having happened.
function backend.mouse_position()
  return love.mouse.getPosition()
end

function backend.clipboard_get()
  local ok, content = pcall(love.system.getClipboardText)
  if ok then return content end
  return nil
end

function backend.clipboard_set(text)
  pcall(love.system.setClipboardText, text)
end

-- The toolkit's cursor vocabulary is not LÖVE's. Map it here, once, and fall back to an
-- arrow for anything a host does not have rather than crashing on a valid widget.
local SYSTEM_CURSOR = {
  arrow = "arrow", hand = "hand", ibeam = "ibeam",
  ["resize-h"] = "sizewe", ["resize-v"] = "sizens",
}

function backend.cursor(kind)
  local name = SYSTEM_CURSOR[kind] or "arrow"
  if cursors[kind] then return cursors[kind] end
  local ok, cursor = pcall(love.mouse.getSystemCursor, name)
  if ok and cursor then cursors[kind] = cursor end
  return cursors[kind]
end

function backend.use_cursor(handle)
  if handle then pcall(love.mouse.setCursor, handle) end
end

function backend.set_title(title)
  love.window.setTitle(title)
end

function backend.open_url(url)
  return love.system.openURL(url)
end

--- End the process. The host's loop sees the `quit` event on its next pump.
function backend.quit(code)
  love.event.quit(code or 0)
end

--- POSIX directory listing for the in-window file dialog. Paths are single-quoted so a name
--- with a space or a quote cannot change the command. This repository is POSIX-only; a port
--- with a real filesystem API replaces this one function.
local function shell_quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

function backend.list_directory(path)
  local handle = io.popen("ls -1ap -- " .. shell_quote(path) .. " 2>/dev/null")
  if not handle then return nil end
  local dirs, files = {}, {}
  for line in handle:lines() do
    if line ~= "" and line ~= "./" and line ~= "../" then
      if line:sub(-1) == "/" then
        dirs[#dirs + 1] = line:sub(1, -2)
      else
        files[#files + 1] = line
      end
    end
  end
  local ok = handle:close()
  if ok == nil then return nil end
  table.sort(dirs)
  table.sort(files)
  return { path = path, dirs = dirs, files = files }
end

--- A native file dialog, when the desktop has one. This is synchronous on purpose: it is a
--- modal choice, the application is blocked while it is open anyway, and a callback API would
--- add a state machine to every caller for no benefit. Returns the chosen path or nil.
local function command_exists(name)
  local handle = io.popen("command -v " .. name .. " 2>/dev/null")
  if not handle then return false end
  local found = handle:read("*l")
  handle:close()
  return found ~= nil and found ~= ""
end

function backend.native_file_dialog(opts)
  opts = opts or {}
  local mode = opts.mode or "open"
  local title = opts.title or (mode == "save" and "Save file" or mode == "directory"
    and "Choose a folder" or "Open file")
  local command

  if command_exists("zenity") then
    local parts = { "zenity", "--file-selection", "--title=" .. shell_quote(title) }
    if opts.path then parts[#parts + 1] = "--filename=" .. shell_quote(opts.path) end
    if mode == "save" then parts[#parts + 1] = "--save" parts[#parts + 1] = "--confirm-overwrite" end
    if mode == "directory" then parts[#parts + 1] = "--directory" end
    if opts.filter then
      parts[#parts + 1] = "--file-filter=" .. shell_quote(opts.filter .. " | *")
    end
    command = table.concat(parts, " ")
  elseif command_exists("kdialog") then
    if mode == "directory" then
      command = "kdialog --getexistingdirectory " .. shell_quote(opts.path or os.getenv("HOME") or "/")
    elseif mode == "save" then
      command = "kdialog --getsavefilename " .. shell_quote(opts.path or os.getenv("HOME") or "/")
    else
      command = "kdialog --getopenfilename " .. shell_quote(opts.path or os.getenv("HOME") or "/")
    end
  else
    return nil, "no native dialog"
  end

  local handle = io.popen(command .. " 2>/dev/null")
  if not handle then return nil, "native dialog did not start" end
  local line = handle:read("*l")
  local ok = handle:close()
  if not line or line == "" then return nil, "cancelled" end
  if ok == nil and mode ~= "save" then return nil, "cancelled" end
  return line
end

--- Ask for the platform's on-screen keyboard over a text field at (x, y, w, h), or put it
--- away. Only where the platform has one (Android, iOS): on a desktop `setTextInput(false)`
--- would stop hardware typing too, so there this does nothing and answers false. Returns
--- true when the platform keyboard is (now) shown.
function backend.text_input(on, x, y, w, h)
  if not (love.keyboard.hasScreenKeyboard and love.keyboard.hasScreenKeyboard()) then return false end
  if on then
    love.keyboard.setTextInput(true, x, y, w, h)
    return true
  end
  love.keyboard.setTextInput(false)
  return false
end

function backend.has_screen_keyboard()
  return love.keyboard.hasScreenKeyboard and love.keyboard.hasScreenKeyboard() or false
end

function backend.platform()
  local os_name = love.system.getOS():lower()
  if os_name == "os x" or os_name == "macos" or os_name == "osx" then return "macos" end
  return os_name
end

--- Write the frame to an absolute path (the save directory is not where a test wants it).
function backend.capture(path, done)
  barrier()
  love.graphics.captureScreenshot(function(image)
    local ok = false
    local encoded = image:encode("png")
    local handle = io.open(path, "wb")
    if handle then
      handle:write(encoded:getString())
      handle:close()
      ok = true
    end
    if done then done(ok) end
  end)
end

-- -- event adapter -------------------------------------------------------

--- Called from love.keypressed. Returns a normalized event; repeating keys keep `repeat` so
--- a field can decide whether a held arrow should move again.
function backend.key_event(key, isrepeat)
  return { type = "key", key = key, mods = mods(), is_repeat = isrepeat == true }
end

function backend.text_event(text)
  return { type = "text", text = text }
end

function backend.touch_event(kind, id, x, y)
  return { type = kind, id = id, x = x, y = y, touch = true }
end

function backend.pointer_event(kind, x, y, button)
  return { type = kind, x = x, y = y, button = button, mods = mods() }
end

function backend.wheel_event(x, y, dx, dy)
  return { type = "wheel", x = x, y = y, dx = dx or 0, dy = dy or 0, mods = mods() }
end

--- Called from love.filedropped (a DroppedFile) and love.directorydropped (a path string). The Ui
--- sees only the OS path as a string, at the pointer's position: LÖVE 11.5 gives a drop no position.
function backend.drop_event(dropped, directory)
  local path = type(dropped) == "string" and dropped or dropped:getFilename()
  local x, y = love.mouse.getPosition()
  return { type = "file_drop", path = path, directory = directory == true, x = x, y = y, mods = mods() }
end

backend.input = input

return backend
