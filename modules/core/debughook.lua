-- A debug hook: let something outside the process (an LLM, a person with `cat`) see what a running window
-- shows and what its user is doing -- without being able to change either.
--
--   ai-wright . --debug /tmp/win        (or AI_WRIGHT_DEBUG=/tmp/win)
--
-- writes, beside the prefix:
--
--   <prefix>.debug.json     the state *now*, rewritten only when it changes (`changed_at` is when it last did):
--                           window size, focus, hover, pointer,
--                           open layers, the semantic tree, the text actually painted (and what was clipped away),
--                           and the last few things the user did
--   <prefix>.debug.txt      the same, as a short plain-text digest -- what to read first
--   <prefix>.events.jsonl   everything the user did, one event per line, appended as it happens: presses,
--                           keys, typed text, wheel, focus moves, layers opening and closing
--   <prefix>.shot.png       a screenshot, written when <prefix>.shot.request is created (the file is deleted once
--                           seen; `shot` in the JSON says when the new picture is ready)
--
-- READ-ONLY. Unlike `--a11y` (a11y.lua) nothing can be sent in: the only input is the existence of the shot
-- request file, and the picture always goes to the one fixed path above. A reader cannot press, type, or choose
-- where a file is written.
--
-- SECRETS. A zone marked `secret` (a password field) is never shown: its typed text and keystrokes are
-- replaced by `*`, and so is any text painted inside it. Everything else the user types IS recorded -- that is the
-- point -- so this is opt-in, and the files belong in a private directory.
--
-- NEVER HURTS THE PROGRAM. Every part runs under pcall; after a few failures the hook removes itself and logs why.
-- It works by wrapping four methods of one `Ui` and four of its backend, and `close()` puts them back.

local fileio = require("modules.core.fileio")
local inspect = require("modules.core.inspect")
local json = require("modules.core.json")
local log = require("modules.core.log")
local utf8x = require("modules.core.utf8x")

local debughook = {}

debughook.RECENT = 40              -- events kept in the snapshot
debughook.MAX_TEXT = 1500          -- painted strings recorded per frame
debughook.JOURNAL_LIMIT = 512 * 1024
debughook.MAX_ERRORS = 5

--- The files a hook with this prefix uses.
function debughook.paths(prefix)
  return {
    path = prefix .. ".debug.json",
    summary = prefix .. ".debug.txt",
    events = prefix .. ".events.jsonl",
    request = prefix .. ".shot.request",
    shot = prefix .. ".shot.png",
  }
end

-- -- small helpers -------------------------------------------------------

local function contains(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function intersect(a, b)
  local x1, y1 = math.max(a.x, b.x), math.max(a.y, b.y)
  local x2, y2 = math.min(a.x + a.w, b.x + b.w), math.min(a.y + a.h, b.y + b.h)
  return { x = x1, y = y1, w = math.max(0, x2 - x1), h = math.max(0, y2 - y1) }
end

local function round(value, places)
  local scale = 10 ^ (places or 0)
  return math.floor(value * scale + 0.5) / scale
end

local function mods_text(mods)
  local names = {}
  for name, on in pairs(mods or {}) do
    if on == true then names[#names + 1] = name end
  end
  table.sort(names)
  if #names == 0 then return nil end
  return table.concat(names, "+")
end

local function stars(text)
  return string.rep("*", utf8x.len(text or ""))
end

--- What an element is, for a reader: enough to find it again in the semantic tree.
local function describe(ui, id)
  if id == nil then return nil end
  local zone = ui:find_zone(id)
  if not zone then return { id = id } end
  return { id = id, role = zone.role, label = zone.label }
end

local function secret_focus(ui)
  local zone = ui.focus ~= nil and ui:find_zone(ui.focus)
  return zone and zone.secret == true
end

-- -- the digest ----------------------------------------------------------

local function name_of(target)
  if not target then return "nothing" end
  local parts = { target.role or "element" }
  if target.label and target.label ~= "" then parts[#parts + 1] = '"' .. tostring(target.label):gsub("%c", " ") .. '"' end
  parts[#parts + 1] = "(#" .. tostring(target.id) .. ")"
  return table.concat(parts, " ")
end

local function event_line(event)
  local kind, target = event.type, name_of(event.target)
  local what
  if kind == "pointer_down" then
    what = string.format("pressed %s at %d,%d", target, event.x or 0, event.y or 0)
    if event.button and event.button ~= 1 then what = what .. " (button " .. event.button .. ")" end
  elseif kind == "touch_down" then
    what = string.format("touched %s at %d,%d", target, event.x or 0, event.y or 0)
  elseif kind == "pointer_up" or kind == "touch_up" then
    what = string.format("released over %s", target)
  elseif kind == "key" then
    what = string.format("pressed key %s%s", event.mods and (event.mods .. "+") or "", tostring(event.key))
    what = what .. " with " .. target .. " focused"
  elseif kind == "text" or kind == "ime_commit" then
    what = string.format('typed "%s" into %s', tostring(event.text):gsub("%c", " "), target)
  elseif kind == "ime_preedit" then
    what = string.format('composing "%s" in %s', tostring(event.text):gsub("%c", " "), target)
  elseif kind == "wheel" then
    what = string.format("scrolled %s by %s", target, tostring(event.dy or 0))
  elseif kind == "focus" then
    what = "focus moved to " .. name_of(event.to)
  elseif kind == "layer_open" then
    what = "opened layer " .. tostring(event.id)
  elseif kind == "layer_close" then
    what = "closed layer " .. tostring(event.id)
  elseif kind == "resize" then
    what = string.format("window resized to %sx%s", tostring(event.width), tostring(event.height))
  elseif kind == "focus_lost" then
    what = "window lost focus"
  else
    what = tostring(kind)
  end
  if event.mods and (kind == "pointer_down" or kind == "touch_down") then what = what .. " [" .. event.mods .. "]" end
  return string.format("  [%.1fs] %s", event.t or 0, what)
end

--- A document as plain text: where the user is, what is on screen, what they just did.
function debughook.digest(doc)
  local out = {}
  local function add(line) out[#out + 1] = line end
  add(string.format("window %dx%d; last changed at %.1fs (frame %d)", doc.size.w, doc.size.h, doc.changed_at or 0,
    doc.changed_frame or 0))
  add("focus:   " .. name_of(doc.focus))
  add("hover:   " .. name_of(doc.hover))
  add(string.format("pointer: %d,%d%s", doc.pointer.x, doc.pointer.y, doc.pressed and (" (button down on " .. name_of(doc.pressed) .. ")") or ""))
  if #doc.layers > 0 then
    local names = {}
    for _, layer in ipairs(doc.layers) do
      names[#names + 1] = tostring(layer.id) .. (layer.capture and " (captures input)" or "")
    end
    add("layers:  " .. table.concat(names, ", "))
  end
  if #doc.awake > 0 then add("awake:   " .. table.concat(doc.awake, ", ")) end
  if doc.dragging then add("dragging: " .. tostring(doc.dragging)) end

  add("")
  add(string.format("on screen (%d strings%s):", #doc.text, doc.hidden_text > 0 and (", " .. doc.hidden_text .. " clipped away") or ""))
  local row, row_y = {}, nil
  local function flush()
    if #row > 0 then add(string.format("  y=%-4d %s", row_y, table.concat(row, "  "))) end
    row = {}
  end
  for index, piece in ipairs(doc.text) do
    if index > 80 then flush() add("  ...") break end
    if row_y == nil or math.abs(piece.y - row_y) > 3 then flush() row_y = piece.y end
    row[#row + 1] = '"' .. piece.text:gsub("%c", " ") .. '"'
  end
  flush()

  add("")
  add("recent input (oldest first):")
  if #doc.recent == 0 then add("  (none yet)") end
  local shown = 0
  for _, event in ipairs(doc.recent) do
    if event.type ~= "pointer_up" and event.type ~= "touch_up" then
      add(event_line(event))
      shown = shown + 1
    end
  end
  if doc.shot then
    add("")
    add(string.format("screenshot #%d: %s (%s)", doc.shot.n or 0, doc.shot.path or "?", doc.shot.ok and "written" or "failed"))
  end
  return table.concat(out, "\n") .. "\n"
end

-- -- the hook ------------------------------------------------------------

--- Install on a Ui. `opts` is `debughook.paths(prefix)`.
--- Returns { close, snapshot, digest, wants_frame, events }.
function debughook.install(ui, opts)
  assert(opts and opts.path, "debughook.install needs paths (debughook.paths(prefix))")
  local backend = ui.backend
  local self = {
    ui = ui, opts = opts, recent = {}, seq = 0, bytes = 0, texts = {}, clip = {}, font = backend.current_font,
    last_payload = nil, last_summary = nil, errors = 0, shot = nil, shot_count = 0, shot_pending = false,
    focus_id = nil, layer_ids = {}, primed = false, doc = nil, closed = false, restore = {},
  }

  -- A stale journal, request or picture from an earlier run would be read as this run's.
  for _, stale in ipairs({ opts.events, opts.request, opts.shot, opts.events and (opts.events .. ".1") }) do
    if stale then os.remove(stale) end
  end

  local close

  local function guard(label, fn, ...)
    if self.closed then return end
    local ok, err = pcall(fn, ...)
    if ok then return true end
    self.errors = self.errors + 1
    log.warn("debughook", { stage = label, error = tostring(err), failures = self.errors })
    if self.errors >= debughook.MAX_ERRORS then
      log.error("debughook", { error = "removing the debug hook after repeated failures" })
      close()
    end
    return false
  end

  -- -- events: what the user did ----------------------------------------

  local function emit(entry)
    self.seq = self.seq + 1
    entry.n = self.seq
    entry.t = round(ui.time, 3)
    entry.frame = ui.frame
    local recent = self.recent
    recent[#recent + 1] = entry
    if #recent > debughook.RECENT then table.remove(recent, 1) end
    if opts.events then
      local line = json.encode(entry)
      if fileio.append_line(opts.events, line) then
        self.bytes = self.bytes + #line + 1
        if self.bytes > debughook.JOURNAL_LIMIT then
          os.remove(opts.events .. ".1")
          os.rename(opts.events, opts.events .. ".1")
          self.bytes = 0
        end
      end
    end
  end

  local function record_event(event)
    local kind = event.type
    local secret = secret_focus(ui)
    if kind == "pointer_down" or kind == "pointer_up" or kind == "touch_down" or kind == "touch_up" then
      local zone = ui:hit(event.x, event.y)
      emit({ type = kind, x = event.x, y = event.y, button = event.button,
        mods = mods_text(event.mods or ui.modifier_state), target = zone and describe(ui, zone.id) or nil })
    elseif kind == "wheel" then
      local x, y = event.x or ui.pointer.x, event.y or ui.pointer.y
      local zone = ui:hit(x, y, function(z) return z.scrollable end)
      emit({ type = "wheel", x = x, y = y, dx = event.dx, dy = event.dy, target = zone and describe(ui, zone.id) or nil })
    elseif kind == "key" then
      local key = event.key
      if secret and type(key) == "string" and utf8x.len(key) == 1 then key = "*" end
      emit({ type = "key", key = key, mods = mods_text(event.mods or ui.modifier_state), target = describe(ui, ui.focus) })
    elseif kind == "text" or kind == "ime_commit" or kind == "ime_preedit" then
      local text = event.text or ""
      if secret then text = stars(text) end
      emit({ type = kind, text = text, target = describe(ui, ui.focus) })
    elseif kind == "resize" then
      emit({ type = "resize", width = event.width, height = event.height })
    elseif kind == "focus_lost" then
      emit({ type = "focus_lost" })
    end
  end

  -- -- painted text ------------------------------------------------------

  local function wrap(target, name, make)
    local original = target[name]
    if type(original) ~= "function" then return end
    self.restore[#self.restore + 1] = function() target[name] = original end
    target[name] = make(original)
  end

  wrap(backend, "print", function(original)
    return function(text, x, y, decoration, ...)
      local texts = self.texts
      -- A shadow or outline copy is the same text again, not more of it.
      if not decoration and #texts < debughook.MAX_TEXT and type(text) == "string" and text:find("%S") then
        texts[#texts + 1] = { text = text, x = x, y = y, font = self.font, clip = self.clip[#self.clip] }
      end
      return original(text, x, y, decoration, ...)
    end
  end)
  wrap(backend, "set_font", function(original)
    return function(handle, ...)
      self.font = handle
      return original(handle, ...)
    end
  end)
  wrap(backend, "push_clip", function(original)
    return function(x, y, w, h, ...)
      local clip = { x = x, y = y, w = w, h = h }
      local outer = self.clip[#self.clip]
      self.clip[#self.clip + 1] = outer and intersect(clip, outer) or clip
      return original(x, y, w, h, ...)
    end
  end)
  wrap(backend, "pop_clip", function(original)
    return function(...)
      self.clip[#self.clip] = nil
      return original(...)
    end
  end)

  -- -- the snapshot ------------------------------------------------------

  local function visible_text()
    local zones = ui.zones
    local out, hidden = {}, 0
    for _, piece in ipairs(self.texts) do
      local font = piece.font
      local w, h = 0, 0
      if font then
        local ok, width = pcall(font.getWidth, font, piece.text)
        if ok then w = width end
        local ok_h, height = pcall(font.getHeight, font)
        if ok_h then h = height end
      end
      local box = { x = piece.x, y = piece.y, w = math.max(1, w), h = math.max(1, h) }
      local on_screen = box.x < ui.width and box.y < ui.height and box.x + box.w > 0 and box.y + box.h > 0
      local clipped = piece.clip and (piece.clip.w <= 0 or piece.clip.h <= 0
        or box.x >= piece.clip.x + piece.clip.w or box.x + box.w <= piece.clip.x
        or box.y >= piece.clip.y + piece.clip.h or box.y + box.h <= piece.clip.y)
      if not on_screen or clipped then
        hidden = hidden + 1
      else
        local text = piece.text
        for _, zone in ipairs(zones) do
          if zone.secret and contains(zone.rect, box.x + 1, box.y + 1) then text = stars(text) break end
        end
        if #text > 200 then text = text:sub(1, 200) .. "..." end
        out[#out + 1] = { text = text, x = math.floor(box.x), y = math.floor(box.y), w = math.floor(box.w), h = math.floor(box.h) }
      end
    end
    table.sort(out, function(a, b)
      if a.y ~= b.y then return a.y < b.y end
      return a.x < b.x
    end)
    return out, hidden
  end

  local function build()
    local layers = {}
    for index, layer in ipairs(ui.layers) do
      layers[index] = { id = layer.id, capture = layer.capture, modal = layer.modal, keyboard = layer.keyboard,
        rect = layer.rect and { x = layer.rect.x, y = layer.rect.y, w = layer.rect.w, h = layer.rect.h } or nil }
    end
    local texts, hidden = visible_text()
    local nodes = inspect.semantics(ui, ui.zones)
    local drag = ui.dnd and ui.dnd.payload
    return {
      version = 1,
      size = { w = ui.width, h = ui.height },
      focus = describe(ui, ui.focus),
      hover = describe(ui, ui.hover_id),
      pressed = describe(ui, ui.pressed_id),
      pointer = { x = ui.pointer.x, y = ui.pointer.y },
      modifiers = mods_text(ui.modifier_state),
      cursor = ui.cursor_used,
      layers = layers,
      awake = ui:awake_reasons(),
      dragging = drag and (type(drag) == "table" and (drag.kind or "payload") or tostring(drag)) or nil,
      nodes = nodes,
      text = texts,
      hidden_text = hidden,
      recent = self.recent,
      log = log.path(),
      shot = self.shot,
    }
  end

  local function publish()
    -- What changed between frames that is not an input event: focus moving, layers opening and closing.
    local focus_now = ui.focus
    local layer_now = {}
    for _, layer in ipairs(ui.layers) do layer_now[layer.id] = true end
    if self.primed then
      if focus_now ~= self.focus_id then
        emit({ type = "focus", from = describe(ui, self.focus_id), to = describe(ui, focus_now) })
      end
      for id in pairs(layer_now) do
        if not self.layer_ids[id] then emit({ type = "layer_open", id = id }) end
      end
      for id in pairs(self.layer_ids) do
        if not layer_now[id] then emit({ type = "layer_close", id = id }) end
      end
    end
    self.primed = true
    self.focus_id, self.layer_ids = focus_now, layer_now

    local doc = build()
    -- `changed_frame` and `changed_at` change every frame; leaving them out of the comparison is what makes a
    -- still window cost no file writes. It also means they say when the content last *differed*, not how
    -- long the window has been up.
    local body = json.encode(doc)
    doc.changed_frame, doc.changed_at = ui.frame, round(ui.time, 3)
    self.doc = doc
    if body ~= self.last_payload then
      self.last_payload = body
      fileio.write_atomic(opts.path, json.encode(doc) .. "\n")
      if opts.summary then
        local text = debughook.digest(doc)
        fileio.write_atomic(opts.summary, text)
      end
    end
  end

  -- -- the screenshot request -------------------------------------------

  local function request_pending()
    if not opts.request then return false end
    local handle = io.open(opts.request, "rb")
    if not handle then return false end
    handle:close()
    return true
  end

  local function poll_request()
    if self.shot_pending or not request_pending() then return end
    os.remove(opts.request)
    self.shot_count = self.shot_count + 1
    local n = self.shot_count
    if not backend.capture then
      self.shot = { n = n, path = opts.shot, ok = false, error = "this backend cannot capture a screenshot" }
      return
    end
    self.shot_pending = true
    backend.capture(opts.shot, function(ok)
      self.shot_pending = false
      self.shot = { n = n, path = opts.shot, ok = ok == true, frame = ui.frame }
      ui:invalidate()
    end)
  end

  -- -- wiring ------------------------------------------------------------

  local function override(name, make)
    local original = ui[name]
    self.restore[#self.restore + 1] = function() ui[name] = nil end
    ui[name] = make(original)
  end

  override("begin_frame", function(original)
    return function(u, dt)
      self.texts, self.clip = {}, {}
      guard("request", poll_request)
      return original(u, dt)
    end
  end)
  override("dispatch", function(original)
    return function(u, event)
      guard("event", record_event, event)
      return original(u, event)
    end
  end)
  override("end_frame", function(original)
    return function(u, ...)
      local result = original(u, ...)
      guard("publish", publish)
      return result
    end
  end)

  function close()
    if self.closed then return end
    self.closed = true
    for index = #self.restore, 1, -1 do pcall(self.restore[index]) end
    self.restore = {}
  end

  ui:invalidate()
  log.info("debughook", { state = "installed", path = opts.path })

  return {
    close = close,
    --- The latest document as a table (nil before the first frame).
    snapshot = function() return self.doc end,
    --- The latest digest as text.
    digest = function() return self.doc and debughook.digest(self.doc) or "" end,
    --- True while a screenshot is waiting to be taken: an idle window must call this from its `needs_frame`.
    wants_frame = function() return not self.closed and (self.shot_pending or request_pending()) end,
    --- The events kept for the snapshot, oldest first.
    events = function() return self.recent end,
  }
end

return debughook
