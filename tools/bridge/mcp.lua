-- The MCP server between an agent and a running program: JSON-RPC 2.0 over stdio, one JSON
-- object per line, relayed to the program through the run directory's files.
--
-- No LÖVE here: stdin, stdout, the clock and base64 arrive in `opts`, so a test drives the
-- server with request tables and a fake program on the same run directory, with no process.
-- The wire to the program is `modules.core.dev.protocol` with `side = "bridge"`, the same
-- module the program uses for its end.
local json = require("modules.core.json")

local Mcp = {}
Mcp.__index = Mcp

Mcp.VERSION = "0.1.0"

--- The MCP protocol versions this server speaks, newest first. `initialize` answers with the client's
--- version when it is one of these, else the newest.
Mcp.PROTOCOL_VERSIONS = { "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" }

--- The version to answer a client that asked for `requested`.
function Mcp.protocol_version(requested)
  for _, version in ipairs(Mcp.PROTOCOL_VERSIONS) do
    if version == requested then return version end
  end
  return Mcp.PROTOCOL_VERSIONS[1]
end

Mcp.INSTRUCTIONS = [[You are working beside a running LÖVE program through the ai-wright development platform.
The human uses the program in its own window and talks to you here. The program is the source of truth.
When the human says they pinned something, or refers to what they are looking at, call program_pin first:
it returns the exact frame, state and note from the moment they paused on.
Use program_screenshot before judging visuals (it never includes the dev panel); use program_state,
program_logs, program_events and program_context to understand the current moment.
Edit source with the normal coding tools; changed modules reload by themselves, and program_reload forces it.
A runtime error soon after a reload rolls it back; any other stops the program in an error state where every tool still
works: read program_logs or program_context (focus "error") for the traceback, fix and save (or program_reload), or program_resume.
Prefer small, reversible changes. Keep mechanical logic in pure Lua modules and keep
love.*, rendering, input and audio at the edges. Do not put program rules in UI code.
If a change touches the bootstrap or core loop, restart the program instead of hot-reloading it.
When the human asks you to type, fix or change text in the field they are in, call program_text to see
the field (its text, caret and line), then program_text_edit; their Ctrl+Z undoes your edit.
To read or operate the interface, use program_ui (every control's id, role, label, value, rect and state, as data)
and program_act (press, type, drag, tap... by id or label) instead of guessing pixels from a screenshot; program_act
answers with what changed, and shot=true adds the frame. Use program_screenshot to check how things look.
To see what the human did, call program_steps with the cursor from your last call. To react when they do something,
program_watch a control or an action, then program_wait (or follow .ai-wright/run/watch.jsonl); every answer carries the
same clock block (wall, uptime, frame, program).]]

local obj = json.object

Mcp.TOOLS = {
  {
    name = "program_screenshot",
    description = "Capture exactly what the player sees now, plus frame/scene metadata. Returns a PNG and a JSON descriptor.",
    inputSchema = {
      type = "object",
      properties = {
        label = { type = "string", description = "Short label used in the artifact name." },
        frame = { type = "number", description = "Optional frame number to include in metadata." },
      },
    },
  },
  {
    name = "program_pin",
    description = "What the human pinned with the dev panel (the ` key): the frame they paused on as a PNG, the state at that moment, their recent actions and their note. Call this when they say 'look at my pin' or 'see what I see'. Returns the latest pin, or pin n.",
    inputSchema = {
      type = "object",
      properties = { n = { type = "number", description = "A pin number. Omit for the latest." } },
    },
  },
  {
    name = "program_state",
    description = "Return the program's current data-only state snapshot.",
    inputSchema = { type = "object", properties = obj() },
  },
  {
    name = "program_logs",
    description = "Read recent structured ledger records from the program.",
    inputSchema = {
      type = "object",
      properties = { limit = { type = "number", description = "Maximum records (default 80)." } },
    },
  },
  {
    name = "program_events",
    description = "Read recent program events (not the full log).",
    inputSchema = {
      type = "object",
      properties = { limit = { type = "number", description = "Maximum events (default 40)." } },
    },
  },
  {
    name = "program_context",
    description = "Build a bounded context packet for the current moment: state, timeline, events, logs, artifacts and optional screenshot.",
    inputSchema = {
      type = "object",
      properties = {
        budget_tokens = { type = "number", description = "Approximate token budget (default 6000)." },
        focus = { type = "string", enum = { "current", "error", "reload", "test" }, description = "What to prioritize." },
      },
    },
  },
  {
    name = "program_reload",
    description = "Reload changed Lua modules as a transaction. Returns the report, including a rollback error if the new generation failed.",
    inputSchema = {
      type = "object",
      properties = {
        paths = {
          type = "array",
          items = { type = "string" },
          description = "Changed files or module names. Omit to reload the queued/watch set.",
        },
      },
    },
  },
  {
    name = "program_resume",
    description = "Leave the error state (the program stopped on a runtime error and shows the human a short message): continue, or with restart=true rebuild the scene first. A successful program_reload also resumes.",
    inputSchema = {
      type = "object",
      properties = { restart = { type = "boolean", description = "Rebuild the scene before continuing." } },
    },
  },
  {
    name = "program_test",
    description = "Run an in-engine test suite (worker thread by default). Returns the test reports.",
    inputSchema = {
      type = "object",
      properties = {
        suite = { type = "string", description = "Lua module name of a suite returning function(t)." },
        name = { type = "string", description = "Display name for the suite." },
        thread = { type = "boolean", description = "Run on a worker thread (default true)." },
      },
    },
  },
  {
    name = "program_time",
    description = "Pause, resume, or step the program while inspecting it.",
    inputSchema = {
      type = "object",
      properties = {
        action = { type = "string", enum = { "pause", "resume", "step" } },
        dt = { type = "number", description = "Step size in seconds for action=step." },
      },
      required = { "action" },
    },
  },
  {
    name = "program_control",
    description = "Mark the program window as AI-controlled: locked (block player input), warn (allow input with a banner), or off.",
    inputSchema = {
      type = "object",
      properties = {
        mode = { type = "string", enum = { "locked", "warn", "off" } },
      },
      required = { "mode" },
    },
  },
  {
    name = "program_text",
    description = "Read the text field the human is in (the focused one), or the field with this id: its text, caret { offset, line, col, rect }, selection { from, to, text }, the caret's line (current_line), line_count, multiline, read_only, max_length, and its rect on screen (screenshot pixels). Use it when the human asks you to type, fix or change text in the field they are in, before program_text_edit. Positions are characters, not bytes: an offset counts the characters before it (0 = start), lines are 1-based, col counts the characters before the caret on its line. A password field gives only its length, never its text. If no field has focus, the error lists the fields on screen.",
    inputSchema = {
      type = "object",
      properties = { id = { type = "string", description = "A field's id. Omit for the field the human is in." } },
    },
  },
  {
    name = "program_text_edit",
    description = "Type into, or edit, the text field the human is in (or the field with this id), when they ask you to type, fix, delete or replace its text. The edit goes through the field exactly like typing (its limits apply, the program sees the change, and the human can undo it with Ctrl+Z), is applied on the next frame and is logged as yours; the result is the field after the edit (as program_text), with applied = whether the text changed. Ops: insert {text} at the caret; replace_selection {text} (\"\" deletes it); replace_line {line?, text} (default: the caret's line; the newline stays); delete_line {line?} (the line and its newline); replace_range {from, to, text} (character offsets, to excluded); set_text {text}; set_caret {offset} or {line, col}; select {from, to} or {line}; undo (the field's own undo, the last edit whoever made it). Read with program_text first so line numbers and offsets are current. A password field refuses edits unless the program allows them.",
    inputSchema = {
      type = "object",
      properties = {
        op = {
          type = "string",
          enum = { "insert", "replace_selection", "replace_line", "delete_line", "replace_range", "set_text", "set_caret", "select", "undo" },
        },
        id = { type = "string", description = "A field's id. Omit for the field the human is in." },
        text = { type = "string", description = "The text to type (insert, replace_selection, replace_line, replace_range, set_text)." },
        line = { type = "number", description = "A 1-based line (replace_line, delete_line, set_caret, select). Omit for the caret's line." },
        col = { type = "number", description = "Characters before the caret on its line (set_caret with line)." },
        offset = { type = "number", description = "Characters before the caret in the whole text (set_caret)." },
        from = { type = "number", description = "Start offset (replace_range, select)." },
        to = { type = "number", description = "End offset, excluded (replace_range, select)." },
      },
      required = { "op" },
    },
  },
  {
    name = "program_ui",
    description = "The program's interface as data, from the last drawn frame: every control's id, role, label, value, rect [x, y, w, h] in screenshot pixels, and its state (focused, hovered, disabled, checked for a checkbox/switch, selected for a row/tab/radio, secret for a password field, which never shows its value), the accessibility actions it takes, and children (rows under their list, tabs under their tablist). Controls in a menu, dialog or window are under `layers` (bottom to top); top_layer is the one on top and modal the topmost one that captures input. Also focus, hover, screen {w, h}, scale and the clock. Read this before program_act, instead of guessing positions from a screenshot. Empty fields are left out; use id, depth and roles to keep it small.",
    inputSchema = {
      type = "object",
      properties = {
        id = { type = "string", description = "Only this control and what is under it." },
        depth = { type = "number", description = "Levels of children to include (default 6; 1 = none, with `more` counting them)." },
        visible_only = { type = "boolean", description = "Leave out controls off the window or with no area (default true)." },
        roles = { type = "array", items = { type = "string" }, description = "Only these roles, e.g. [\"button\", \"checkbox\"]." },
        max_nodes = { type = "number", description = "At most this many controls (default 400)." },
      },
    },
  },
  {
    name = "program_act",
    description = "Do one thing to the program's interface the way a person would, through the same input path: press/click {button 1|2|3, double, mods}, set_value {value}, focus, type {text}, key {key, mods} (\"return\", \"escape\", \"ctrl+s\"), scroll {dx, dy}, drag {to}, hover, and touch: tap, touch_drag {to}, swipe {dx, dy}, long_press {seconds}, pinch {from, to} (finger spread in px), rotate {radians}. target is an exact id from program_ui, a selector (\"label=Save\", \"role=checkbox\", {\"role\":\"tab\",\"label\":\"Lists\"}) or {x, y}; type, key and scroll may omit it (the focused control, the pointer). It runs over the next frames, marked as the agent's (a locked window still takes it; the human's watches ignore it), and answers after the frame that shows the result: ok, applied (whether anything changed), focused, changed [{id, field, from, to}], appeared/gone ids, focus {from, to}, frames, clock. tree=true adds the target's subtree; shot=true adds a screenshot of the result. A target that is not there is an error listing close matches.",
    inputSchema = {
      type = "object",
      properties = {
        action = { type = "string", enum = { "press", "click", "set_value", "focus", "type", "key", "scroll", "drag", "hover",
          "tap", "touch_drag", "swipe", "long_press", "pinch", "rotate" } },
        target = { type = { "string", "object" }, description = "An id, a selector string, {role, label}, or {x, y}." },
        id = { type = "string", description = "Same as target, an exact id." },
        text = { type = "string", description = "type: the text." },
        key = { type = "string", description = "key: a key name, or a chord like \"ctrl+s\"." },
        mods = { type = "array", items = { type = "string" }, description = "Modifiers held: ctrl, shift, alt, cmd." },
        value = { type = { "string", "number", "boolean" }, description = "set_value: the new value." },
        button = { type = "number", description = "press/drag: 1 left (default), 2 right, 3 middle." },
        double = { type = "boolean", description = "press: a double click." },
        dx = { type = "number", description = "scroll/swipe: horizontal amount (scroll in wheel steps, swipe in px)." },
        dy = { type = "number", description = "scroll/swipe: vertical amount (scroll: positive is up)." },
        to = { type = { "string", "object" }, description = "drag/touch_drag: where to, a target or {x, y}." },
        seconds = { type = "number", description = "long_press: how long (default 0.8)." },
        from = { type = "number", description = "pinch: finger spread at the start in px (default 80)." },
        radians = { type = "number", description = "rotate: the turn, clockwise positive (default pi/4)." },
        tree = { type = "boolean", description = "Also return the target's subtree after the step." },
        shot = { type = "boolean", description = "Also return a screenshot after the step." },
        host = { type = "boolean", description = "Send it as host input (the program's own LÖVE callbacks, untagged) as if the human did it: a lock blocks it and watches hit. Only to test the program's input wiring or your watches." },
      },
      required = { "action" },
    },
  },
  {
    name = "program_steps",
    description = "What the human did, as semantic steps from the program's audit: click (id, role, label), type (text; a password field shows <secret>), key, scroll, focus, change (a checkbox/slider/select took a value, a row/tab became selected), gesture (tap, swipe, touch_drag, long_press, pinch, rotate), layer_open/layer_close (menus, dialogs), error. Each step has a seq, a source (human, program, system; agent only with agent=true) and the clock block. Pass the returned cursor as since next time to get only what is new, never missing or repeating a step (after a restart of the program it starts over with reset=true); without since, the latest steps.",
    inputSchema = {
      type = "object",
      properties = {
        since = { type = { "string", "number" }, description = "The cursor from the last call (\"run:seq\"). A cursor from before the program restarted starts over (reset=true)." },
        limit = { type = "number", description = "At most this many steps (default 50, max 200); more=true means call again." },
        agent = { type = "boolean", description = "Include the agent's own steps (default false)." },
      },
    },
  },
  {
    name = "program_watch",
    description = "Listen for something the human does, so it can wake you: match fields (all optional, all must hold) id, id_prefix, role, label (part of it), action (press, change, focus, type, key, scroll, gesture, layer_open, layer_close, error, a11y), value, gesture. Each matching human step is a hit {hit, watch, note, step, clock}, appended as one JSON line to .ai-wright/run/watch.jsonl (follow it with a monitor: tail -n0 -F .ai-wright/run/watch.jsonl) and returned by program_wait. Your own program_act steps never hit unless agent=true. Returns the watch with its id and the file.",
    inputSchema = {
      type = "object",
      properties = {
        match = { type = "object", description = "{id?, id_prefix?, role?, label?, action?, value?, gesture?}." },
        once = { type = "boolean", description = "Remove the watch after its first hit." },
        note = { type = "string", description = "Why you are watching; it comes back with every hit." },
        cooldown = { type = "number", description = "Seconds to ignore further hits after one." },
        agent = { type = "boolean", description = "Also hit on the agent's own steps (default false)." },
      },
    },
  },
  {
    name = "program_unwatch",
    description = "Remove a watch by its id.",
    inputSchema = { type = "object", properties = { id = { type = "string" } }, required = { "id" } },
  },
  {
    name = "program_watches",
    description = "The watches that are set, with their match, note and hit count, and the hit file.",
    inputSchema = { type = "object", properties = obj() },
  },
  {
    name = "program_wait",
    description = "Wait until a watch hits, then return every hit you have not been given yet ({hits, clock}); returns at once if one is already waiting, or {hits: [], timed_out: true} after timeout seconds.",
    inputSchema = {
      type = "object",
      properties = {
        watch = { type = "string", description = "Only this watch's hits (default: any)." },
        timeout = { type = "number", description = "Seconds to wait (default 60, max 300)." },
      },
    },
  },
}

--- MCP tool name -> the program's tool name.
Mcp.PROGRAM_TOOL = {
  program_screenshot = "screenshot",
  program_pin = "pin",
  program_state = "state",
  program_logs = "logs",
  program_events = "events",
  program_context = "context",
  program_reload = "reload",
  program_resume = "resume",
  program_test = "test",
  program_time = "time",
  program_control = "control",
  program_text = "text",
  program_text_edit = "text_edit",
  program_ui = "ui",
  program_act = "act",
  program_steps = "steps",
  program_watch = "watch",
  program_unwatch = "unwatch",
  program_watches = "watches",
  program_wait = "wait",
}

--- Program tools whose answers go to the agent as compact JSON (they can be large), without a
--- second copy as structuredContent.
Mcp.COMPACT = { ui = true, act = true, steps = true, wait = true }

local MAX_IMAGE = 16 * 1024 * 1024

-- -- paths ---------------------------------------------------------------

local windows = package.config:sub(1, 1) == "\\"

local function absolute_path(path)
  return path:sub(1, 1) == "/" or path:match("^%a:[/\\]") ~= nil
end

--- `path` made absolute against `base` with `.` and `..` removed (like Node's path.resolve).
function Mcp.resolve(base, path)
  path = tostring(path)
  if windows then path, base = path:gsub("\\", "/"), base and base:gsub("\\", "/") end
  if not absolute_path(path) then path = (base or ".") .. "/" .. path end
  local prefix = path:match("^%a:/") or "/"
  local parts = {}
  for part in path:sub(#prefix + 1):gmatch("[^/]+") do
    if part == ".." then parts[#parts] = nil
    elseif part ~= "." then parts[#parts + 1] = part end
  end
  return prefix .. table.concat(parts, "/")
end

-- LuaJIT's FFI realpath(3), for the one question a string cannot answer: where a path really is, with
-- every symlink resolved. nil where there is none (Windows, or no FFI): then paths compare as written.
local c_realpath = nil
do
  local has_ffi, ffi = pcall(require, "ffi")
  if has_ffi and ffi.os ~= "Windows" then
    pcall(ffi.cdef, "char *realpath(const char *path, char *resolved_path);")
    c_realpath = function(path)
      local buffer = ffi.new("char[?]", 4097)
      local result = ffi.C.realpath(path, buffer)
      if result == nil then return nil end
      return ffi.string(buffer)
    end
  end
end

--- `path` with every symlink resolved, or nil when it does not exist; `path` itself where this platform
--- cannot resolve one.
function Mcp.realpath(path)
  if not c_realpath then return path end
  local ok, real = pcall(c_realpath, path)
  if ok then return real end
  return path
end

local function under(path, root)
  return path == root or path:sub(1, #root + 1) == (root:sub(-1) == "/" and root or root .. "/")
end

-- -- JSON text for the agent ----------------------------------------------

local function is_list(value)
  local mark = getmetatable(value)
  mark = type(mark) == "table" and mark.__json or nil
  if mark == "object" then return false end
  if mark == "array" or next(value) == nil then return true end -- a decoded `[]` carries no mark
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" then return false end
    count = count + 1
  end
  return count == #value
end

--- A value as indented JSON (JSON.stringify(value, null, 2)); keys sorted, as json.encode does.
function Mcp.pretty(value, indent)
  indent = indent or ""
  if type(value) ~= "table" or value == json.null then return json.encode(value) end    -- json.null: an array's null
  local inner = indent .. "  "
  local out = {}
  if is_list(value) then
    if #value == 0 then return "[]" end
    for index = 1, #value do out[index] = inner .. Mcp.pretty(value[index], inner) end
    return "[\n" .. table.concat(out, ",\n") .. "\n" .. indent .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  if #keys == 0 then return "{}" end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for index, key in ipairs(keys) do
    out[index] = inner .. json.encode(tostring(key)) .. ": " .. Mcp.pretty(value[key], inner)
  end
  return "{\n" .. table.concat(out, ",\n") .. "\n" .. indent .. "}"
end

-- -- the server ----------------------------------------------------------

--- opts.protocol      a `modules.core.dev.protocol` with side = "bridge"
--- opts.root          the program root (absolute); images must be under it
--- opts.cwd           where relative image paths resolve (default: root)
--- opts.write(line)   writes one protocol line to stdout (no newline given)
--- opts.base64(bytes) encodes a string as base64
--- opts.clock()       seconds, monotonic (timeouts)
--- opts.now()         UTC epoch seconds (the heartbeat's age); default os.time
--- opts.log(message)  diagnostics (stderr); never stdout
--- opts.stale_seconds a request waiting this long while the heartbeat is this old fails (default 5)
--- opts.realpath(path) where a path really is (default `Mcp.realpath`)
function Mcp.new(opts)
  return setmetatable({
    realpath = opts.realpath or Mcp.realpath,
    wait_after = nil, -- the newest watch hit given to the agent: the program re-sends any later one
    protocol = assert(opts.protocol, "Mcp.new needs a protocol"),
    root = assert(opts.root, "Mcp.new needs a root"),
    cwd = opts.cwd or opts.root,
    write = assert(opts.write, "Mcp.new needs write"),
    base64 = assert(opts.base64, "Mcp.new needs base64"),
    clock = assert(opts.clock, "Mcp.new needs a clock"),
    now = opts.now or os.time,
    log = opts.log or function() end,
    stale_seconds = opts.stale_seconds or 5,
    pending = {},     -- program request id -> { rpc_id, tool, sent, deadline, checked }
    count = 0,
    seq = 0,
  }, Mcp)
end

function Mcp:send(message)
  self.write(json.encode(message))
end

function Mcp:ok(id, result)
  self:send({ jsonrpc = "2.0", id = id, result = result })
end

function Mcp:fail(id, code, message)
  self:send({ jsonrpc = "2.0", id = id, error = { code = code, message = message } })
end

--- How many tool calls are waiting for the program.
function Mcp:pending_count()
  return self.count
end

function Mcp:image(file)
  local resolved = Mcp.resolve(self.cwd, file)
  local root = Mcp.resolve(nil, self.root)
  -- Where the file and the root really are: the program may name the project through a symlink the bridge
  -- does not (or the reverse), and a link inside the root must not reach a file outside it.
  local real = self.realpath(resolved)
  if not real then error("cannot read screenshot " .. resolved, 0) end
  local inside = false
  for _, base in ipairs({ root, root .. "/.ai-wright" }) do
    local real_base = self.realpath(base)
    if real_base and under(real, real_base) then inside = true end
  end
  if not inside then
    error("screenshot path is outside the program root: " .. resolved, 0)
  end
  local handle = io.open(real, "rb")
  if not handle then error("cannot read screenshot " .. resolved, 0) end
  local size = handle:seek("end") or 0
  if size > MAX_IMAGE then handle:close() error("screenshot is too large", 0) end
  handle:seek("set", 0)
  local bytes = handle:read("*a") or ""
  handle:close()
  return { type = "image", data = self.base64(bytes), mimeType = "image/png" }
end

--- The MCP answer to a program result.
function Mcp:content(tool, result)
  local content = {}
  if tool == "screenshot" and type(result) == "table" and result.path then
    content[#content + 1] = self:image(result.path)
    content[#content + 1] = { type = "text", text = json.encode(result) }
  elseif Mcp.COMPACT[tool] then
    if tool == "act" and type(result) == "table" and type(result.shot) == "table" and result.shot.path then
      content[#content + 1] = self:image(result.shot.path)
    end
    content[#content + 1] = { type = "text", text = json.encode(result) }
    return { content = content, isError = false }
  elseif tool == "pin" and result then
    if type(result) == "table" and result.screenshot then content[#content + 1] = self:image(result.screenshot) end
    content[#content + 1] = { type = "text", text = Mcp.pretty(result) }
  else
    content[#content + 1] = { type = "text", text = Mcp.pretty(result) }
  end
  local answer = { content = content, isError = false }
  if type(result) == "table" and not is_list(result) then answer.structuredContent = result end
  return answer
end

function Mcp:tool_error(rpc_id, message)
  self:ok(rpc_id, { content = { { type = "text", text = tostring(message) } }, isError = true })
end

function Mcp:settle(id, ok, value)
  local entry = self.pending[id]
  if not entry then return end
  self.pending[id] = nil
  self.count = self.count - 1
  if not ok then return self:tool_error(entry.rpc_id, value) end
  if entry.tool == "wait" and type(value) == "table" and type(value.hits) == "table" then
    for _, hit in ipairs(value.hits) do
      local n = type(hit) == "table" and tonumber(hit.hit)
      if n and (self.wait_after == nil or n > self.wait_after) then self.wait_after = n end
    end
  end
  local done, answer = pcall(self.content, self, entry.tool, value)
  if done then self:ok(entry.rpc_id, answer) else self:tool_error(entry.rpc_id, answer) end
end

function Mcp:call(rpc_id, params)
  local name = params.name
  -- The deprecated tool names, game_*, still reach their program_* tools.
  local tool = Mcp.PROGRAM_TOOL[name]
    or type(name) == "string" and Mcp.PROGRAM_TOOL[(name:gsub("^game_", "program_"))] or nil
  if not tool then
    return self:fail(rpc_id, -32602, "unknown tool: " .. (name == nil and "undefined" or tostring(name)))
  end
  local args = params.arguments
  if type(args) ~= "table" then args = json.object() end
  self.seq = self.seq + 1
  local id = string.format("req-%d-%d", self.seq, self.now() * 1000)
  local sent = self.clock()
  local wait = tool == "wait" and math.min(300, math.max(0, tonumber(args.timeout) or 60)) or nil
  -- A hit the program sent to a wait the agent had already left is sent again: say which it really has.
  -- (Before this bridge's first wait it says nothing: hits an earlier bridge was given are not given again.)
  if wait and args.after == nil and (self.wait_after ~= nil or self.waited) then args.after = self.wait_after or 0 end
  if wait then self.waited = true end
  self.pending[id] = { rpc_id = rpc_id, tool = tool, sent = sent, checked = sent,
    deadline = sent + (wait and (wait + 2) or tool == "test" and 300 or 120) }
  self.count = self.count + 1
  local wrote, why = self.protocol:send({ type = "request", id = id, name = tool, args = args })
  if not wrote then self:settle(id, false, "cannot write to the program: " .. tostring(why)) end
end

--- Forget a call nobody waits for any more, and tell the program to drop it.
function Mcp:drop(key)
  if not self.pending[key] then return end
  self.pending[key] = nil
  self.count = self.count - 1
  self.protocol:send({ type = "cancel", id = key })
end

--- Handle one line from stdin.
function Mcp:handle(line)
  line = line:gsub("\r$", "")
  if not line:find("%S") then return end
  local parsed, message = pcall(json.decode, line)
  if not parsed then
    self.write('{"error":{"code":-32700,"message":"Parse error"},"id":null,"jsonrpc":"2.0"}')
    return
  end
  if type(message) == "table" and message[1] ~= nil then
    -- A JSON-RPC batch. MCP dropped batches (2025-06-18) and this server does not take them: one error,
    -- so the client is not left waiting for answers that will never come.
    self.write('{"error":{"code":-32600,"message":"Invalid Request: JSON-RPC batches are not supported; '
      .. 'send one message per line"},"id":null,"jsonrpc":"2.0"}')
    return
  end
  if type(message) ~= "table" or type(message.method) ~= "string" then return end -- a response or junk: nothing to answer
  local id, method, params = message.id, message.method, message.params
  if type(params) ~= "table" then params = {} end
  if id == nil then
    -- A notification is never answered. A cancelled call is dropped: its answer is not wanted.
    -- The program is told too, so a `program_wait` it is holding does not take the next hit for nobody.
    if method == "notifications/cancelled" and params.requestId ~= nil then
      local dropped = {}
      for key, entry in pairs(self.pending) do
        if entry.rpc_id == params.requestId then dropped[#dropped + 1] = key end
      end
      for _, key in ipairs(dropped) do self:drop(key) end
    end
    return
  end
  local done, err = pcall(function()
    if method == "initialize" then
      return self:ok(id, {
        protocolVersion = Mcp.protocol_version(params.protocolVersion),
        capabilities = { tools = obj() },
        serverInfo = { name = "ai-wright-program", version = Mcp.VERSION },
        instructions = Mcp.INSTRUCTIONS,
      })
    end
    if method == "ping" then return self:ok(id, obj()) end
    if method == "tools/list" then return self:ok(id, { tools = Mcp.TOOLS }) end
    if method == "tools/call" then return self:call(id, params) end
    if method == "resources/list" then return self:ok(id, { resources = json.array() }) end
    if method == "prompts/list" then return self:ok(id, { prompts = json.array() }) end
    return self:fail(id, -32601, "method not found: " .. method)
  end)
  if not done then
    self.log("bridge: " .. tostring(err))
    self:fail(id, -32603, "internal error: " .. tostring(err))
  end
end

--- Read the program's answers and fail what has waited too long. Call a few times a second.
function Mcp:poll()
  local records, malformed = self.protocol:poll()
  for _, bad in ipairs(malformed or {}) do
    self.log("bad program record at byte " .. tostring(bad.offset) .. ": " .. tostring(bad.error))
  end
  for _, record in ipairs(records) do
    if record.type == "response" and record.id and self.pending[record.id] then
      local entry = self.pending[record.id]
      if record.ok == false then
        self:settle(record.id, false, record.error or ("program tool " .. entry.tool .. " failed"))
      else
        self:settle(record.id, true, record.result)
      end
    end
  end
  if self.count == 0 then return end
  local now = self.clock()
  local expired = {}
  for id, entry in pairs(self.pending) do
    if now >= entry.deadline and entry.tool == "wait" then
      expired[#expired + 1] = { id, { hits = json.array(), timed_out = true }, true }   -- a quiet wait is an answer
    elseif now >= entry.deadline then
      expired[#expired + 1] = { id, "timed out waiting for program tool " .. entry.tool }
    elseif now - entry.sent >= self.stale_seconds and now - entry.checked >= 1 then
      -- A live program wakes for a request and refreshes its heartbeat at once.
      entry.checked = now
      local age = self.protocol:heartbeat_age(self.now())
      if age == nil then
        expired[#expired + 1] = { id, "program not responding (no heartbeat at " .. self.protocol.status_path
          .. ": is the program running?)" }
      elseif age >= self.stale_seconds then
        expired[#expired + 1] = { id, string.format("program not responding (last heartbeat %ds ago): it may be stuck "
          .. "in a loop or a blocking call, or not running", math.floor(age + 0.5)) }
      end
    end
  end
  for _, item in ipairs(expired) do
    self:settle(item[1], item[3] == true, item[2])
    self.protocol:send({ type = "cancel", id = item[1] })   -- the program stops holding what nobody waits for
  end
end

return Mcp
