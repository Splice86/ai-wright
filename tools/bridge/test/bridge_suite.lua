-- The bridge's tests: `love tools/bridge --test`.
--
-- The fake program is the real program side (`modules.core.dev.bridge`) on a temporary run
-- directory, with tools that answer canned results. Most cases drive the server with lines
-- and a clock the test moves; the last ones start the real `love tools/bridge` process and
-- talk to it over its stdin and stdout.
local json = require("modules.core.json")
local fileio = require("modules.core.fileio")
local Protocol = require("modules.core.dev.protocol")
local ProgramBridge = require("modules.core.dev.bridge")
local Watches = require("modules.core.dev.watches")
local Mcp = require("mcp")

local PNG = love.data.decode("string", "base64",
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2nWQAAAAASUVORK5CYII=")

local function tmpdir()
  local path = os.tmpname()
  os.remove(path)
  assert(fileio.ensure_dir(path))
  return path
end

local function write_file(path, text)
  local handle = assert(io.open(path, "wb"))
  handle:write(text)
  handle:close()
end

--- A run directory with a program that answers, and a server wired to it.
local function rig(opts)
  opts = opts or {}
  local root = tmpdir()
  local run = root .. "/.ai-wright/run"
  local program = ProgramBridge.new({ dir = run, name = "program" })
  local png = run .. "/artifacts/shot.png"
  write_file(png, PNG)
  program:tool("state", function() return { scene = "smoke", frame = 7 } end)
  program:tool("screenshot", function() return { path = png, width = 1, height = 1, scene = "smoke" } end)
  program:tool("pin", function() return { n = 3, note = "the timer overlaps the health bar", screenshot = png,
    state = { scene = "smoke" } } end)
  program:tool("text", function() return { id = "name", text = "café", length = 4,
    caret = { offset = 4, line = 1, col = 4 }, current_line = "café", line_count = 1 } end)
  program:tool("text_edit", function(args) return { id = args.id or "name", op = args.op,
    text = "café " .. (args.text or ""), applied = true } end)
  program:tool("logs", function() return {} end)
  program:tool("reload", function() return nil, "reload failed: modules/program/ui.lua:3: unexpected symbol" end)
  program:tool("test", function() return nil, nil, true end)       -- deferred, never answered
  program:tool("control", function() return nil, nil, true end)
  program:tool("ui", function(args) return { frame = 9, screen = { w = 960, h = 600 }, scale = 1, focus = "sound",
    nodes = { { id = "sound", role = "checkbox", label = "Sound", checked = false, rect = { 20, 60, 160, 24 },
      actions = { "press" } } }, count = 1, clock = { wall = "2026-11-26T10:00:00.000Z", uptime = 1.5, frame = 9 },
    asked = args } end)
  program:tool("act", function(args) return { ok = true, applied = true, action = args.action,
    target = { id = "sound", role = "checkbox", label = "Sound" }, focused = "sound",
    changed = { { id = "sound", field = "checked", from = false, to = true } }, frames = 4,
    clock = { uptime = 2 }, shot = args.shot and { path = png, width = 1, height = 1 } or nil } end)
  program:tool("steps", function(args) return { steps = { { seq = (args.since or 0) + 1, action = "click", target = "sound",
    source = "human", clock = { uptime = 3 } } }, cursor = (args.since or 0) + 1, now = { uptime = 3 } } end)
  program:tool("watch", function(args) return { watch = { id = "w1", match = args.match, note = args.note, hits = 0 },
    file = run .. "/watch.jsonl" } end)
  program:tool("unwatch", function(args) return { id = args.id, removed = true } end)
  program:tool("watches", function() return { watches = { { id = "w1", hits = 2 } } } end)
  program:tool("wait", function(args) if args.watch == "now" then
    return { hits = { { hit = 1, watch = "now", step = { action = "click" } } } } end
    return nil, nil, true end)                                     -- deferred: a hit has not come
  if opts.outside then
    program:tool("screenshot", function() return { path = "/etc/hostname" } end)
  end
  local rigged = { root = root, run = run, program = program, time = 0, out = {} }
  rigged.server = Mcp.new({
    protocol = Protocol.new({ dir = run, name = "bridge", side = "bridge" }),
    root = root,
    write = function(line) rigged.out[#rigged.out + 1] = line end,
    base64 = function(bytes) return love.data.encode("string", "base64", bytes) end,
    clock = function() return rigged.time end,
  })
  program:heartbeat({ frame = 1 })
  --- Send one JSON-RPC message, let the program answer, and return the replies written.
  function rigged.rpc(message)
    local before = #rigged.out
    rigged.server:handle(type(message) == "string" and message or json.encode(message))
    program:poll()
    rigged.server:poll()
    local replies = {}
    for index = before + 1, #rigged.out do replies[#replies + 1] = json.decode(rigged.out[index]) end
    return replies
  end
  function rigged.call(name, args, id)
    return rigged.rpc({ jsonrpc = "2.0", id = id or 1, method = "tools/call",
      params = { name = name, arguments = args or json.object() } })[1]
  end
  function rigged.close() os.execute("rm -rf '" .. root .. "'") end
  return rigged
end

return function(t)
  t.test("initialize answers the capabilities, the server and the instructions", function()
    local r = rig()
    local reply = r.rpc({ jsonrpc = "2.0", id = 1, method = "initialize", params = { protocolVersion = "2025-03-26" } })[1]
    t.eq(reply.id, 1)
    t.eq(reply.result.protocolVersion, "2025-03-26")
    t.eq(reply.result.serverInfo.name, "ai-wright-program")
    t.ok(r.out[1]:find('"tools":{}', 1, true), "capabilities.tools is an object")
    t.contains(reply.result.instructions, "call program_pin first")
    t.eq(r.rpc({ jsonrpc = "2.0", id = 2, method = "initialize", params = json.object() })[1].result.protocolVersion,
      Mcp.PROTOCOL_VERSIONS[1], "no version asked: the newest this server speaks")
    r.close()
  end)

  t.test("tools/list has all 20 tools with their schemas", function()
    local r = rig()
    local reply = r.rpc({ jsonrpc = "2.0", id = "list", method = "tools/list" })[1]
    t.eq(reply.id, "list")
    local names = {}
    for _, tool in ipairs(reply.result.tools) do
      names[#names + 1] = tool.name
      t.eq(tool.inputSchema.type, "object", tool.name)
      t.ok(type(tool.description) == "string" and #tool.description > 20, tool.name)
    end
    t.eq(table.concat(names, ","), "program_screenshot,program_pin,program_state,program_logs,program_events,program_context,"
      .. "program_reload,program_resume,program_test,program_time,program_control,program_text,program_text_edit,"
      .. "program_ui,program_act,program_steps,program_watch,program_unwatch,program_watches,program_wait")
    t.ok(r.out[1]:find('"name":"program_state"', 1, true))
    t.ok(r.out[1]:find('{"properties":{},"type":"object"}', 1, true), "program_state's empty properties is {}")
    t.eq(reply.result.tools[10].inputSchema.required[1], "action")
    t.eq(#reply.result.tools[13].inputSchema.properties.op.enum, 9)
    local by = {}
    for _, tool in ipairs(reply.result.tools) do by[tool.name] = tool end
    local ui = by.program_ui.inputSchema.properties
    t.eq(ui.id.type, "string"); t.eq(ui.depth.type, "number"); t.eq(ui.visible_only.type, "boolean")
    t.eq(ui.roles.type, "array")
    local act = by.program_act.inputSchema
    t.eq(act.required[1], "action")
    t.eq(table.concat(act.properties.action.enum, ","), "press,click,set_value,focus,type,key,scroll,drag,hover,"
      .. "tap,touch_drag,swipe,long_press,pinch,rotate")
    t.eq(act.properties.shot.type, "boolean"); t.eq(act.properties.target.type[2], "object")
    t.eq(table.concat(by.program_steps.inputSchema.properties.since.type, ","), "string,number")
    t.eq(by.program_watch.inputSchema.properties.match.type, "object")
    t.eq(by.program_unwatch.inputSchema.required[1], "id")
    t.eq(by.program_wait.inputSchema.properties.timeout.type, "number")
    r.close()
  end)

  t.test("instructions tell the agent to read program_ui and act with program_act, not guess pixels", function()
    local r = rig()
    local text = r.rpc({ jsonrpc = "2.0", id = 1, method = "initialize", params = json.object() })[1].result.instructions
    t.contains(text, "program_ui"); t.contains(text, "program_act"); t.contains(text, "instead of guessing pixels")
    t.contains(text, "program_steps"); t.contains(text, "program_watch"); t.contains(text, "watch.jsonl")
    r.close()
  end)

  t.test("program_ui round trip: compact JSON text, the arguments passed through", function()
    local r = rig()
    local reply = r.call("program_ui", { roles = { "checkbox" }, depth = 2 })
    t.eq(reply.result.isError, false)
    t.eq(#reply.result.content, 1)
    local text = reply.result.content[1].text
    t.eq(text:find("\n", 1, true), nil, "one line: no indentation spent on a big tree")
    local tree = json.decode(text)
    t.eq(tree.nodes[1].id, "sound"); t.eq(tree.nodes[1].rect[3], 160); t.eq(tree.asked.roles[1], "checkbox")
    t.eq(tree.clock.uptime, 1.5)
    t.eq(reply.result.structuredContent, nil, "not sent twice")
    r.close()
  end)

  t.test("program_act round trip: the result, and with shot = true the PNG first", function()
    local r = rig()
    local reply = r.call("program_act", { action = "press", target = "sound" })
    t.eq(#reply.result.content, 1)
    local result = json.decode(reply.result.content[1].text)
    t.eq(result.ok, true); t.eq(result.changed[1].to, true); t.eq(result.action, "press")
    reply = r.call("program_act", { action = "press", target = "sound", shot = true })
    t.eq(reply.result.content[1].type, "image")
    t.eq(love.data.decode("string", "base64", reply.result.content[1].data), PNG)
    t.eq(json.decode(reply.result.content[2].text).shot.width, 1)
    r.close()
  end)

  t.test("program_steps, program_watch, program_unwatch, program_watches round trips", function()
    local r = rig()
    local steps = json.decode(r.call("program_steps", { since = 41 }).result.content[1].text)
    t.eq(steps.cursor, 42); t.eq(steps.steps[1].source, "human")
    local watch = r.call("program_watch", { match = { id = "sound", action = "press" }, note = "toggle" })
    t.eq(watch.result.structuredContent.watch.id, "w1")
    t.eq(watch.result.structuredContent.watch.match.action, "press")
    t.contains(watch.result.structuredContent.file, "/.ai-wright/run/watch.jsonl")
    t.eq(r.call("program_unwatch", { id = "w1" }).result.structuredContent.removed, true)
    t.eq(r.call("program_watches").result.structuredContent.watches[1].hits, 2)
    r.close()
  end)

  t.test("program_wait: a hit answers at once; a quiet wait ends after its timeout as an answer, not an error", function()
    local r = rig()
    local now = json.decode(r.call("program_wait", { watch = "now" }).result.content[1].text)
    t.eq(now.hits[1].watch, "now")
    t.eq(#r.rpc({ jsonrpc = "2.0", id = 11, method = "tools/call", params = { name = "program_wait",
      arguments = { timeout = 10 } } }), 0)
    for second = 1, 11 do
      r.time = second
      r.program:heartbeat({ frame = second })
      r.server:poll()
    end
    t.eq(#r.out, 1, "still waiting at 11 s (10 s and a grace for the program's own answer)")
    r.time = 12.5
    r.server:poll()
    local reply = json.decode(r.out[2])
    t.eq(reply.id, 11); t.eq(reply.result.isError, false)
    local quiet = json.decode(reply.result.content[1].text)
    t.eq(quiet.timed_out, true); t.eq(#quiet.hits, 0)
    t.ok(reply.result.content[1].text:find('"hits":[]', 1, true), "hits is an empty array")
    r.close()
  end)

  t.test("program_state round trip: text and structured content", function()
    local r = rig()
    local reply = r.call("program_state")
    t.eq(reply.result.isError, false)
    t.contains(reply.result.content[1].text, '"scene": "smoke"')
    t.eq(reply.result.structuredContent.frame, 7)
    t.eq(r.server:pending_count(), 0)
    r.close()
  end)

  t.test("a request carries its arguments to the program", function()
    local r = rig()
    local reply = r.call("program_text_edit", { op = "insert", text = "✓" })
    t.eq(reply.result.structuredContent.op, "insert")
    t.eq(reply.result.structuredContent.text, "café ✓")
    local text = r.call("program_text")
    t.eq(text.result.structuredContent.caret.line, 1)
    r.close()
  end)

  t.test("program_screenshot returns the PNG as base64 image content", function()
    local r = rig()
    local reply = r.call("program_screenshot", { label = "smoke" })
    t.eq(reply.result.isError, false)
    t.eq(reply.result.content[1].type, "image")
    t.eq(reply.result.content[1].mimeType, "image/png")
    t.eq(love.data.decode("string", "base64", reply.result.content[1].data), PNG)
    t.eq(json.decode(reply.result.content[2].text).scene, "smoke")
    r.close()
  end)

  t.test("program_pin returns the frame and the note", function()
    local r = rig()
    local reply = r.call("program_pin")
    t.eq(reply.result.content[1].type, "image")
    t.contains(reply.result.content[2].text, "the timer overlaps")
    r.close()
  end)

  t.test("a screenshot outside the program root is refused", function()
    local r = rig({ outside = true })
    local reply = r.call("program_screenshot")
    t.eq(reply.result.isError, true)
    t.contains(reply.result.content[1].text, "screenshot path is outside the program root: /etc/hostname")
    r.close()
  end)

  t.test("an empty array result is text, not structured content", function()
    local r = rig()
    local reply = r.call("program_logs")
    t.eq(reply.result.content[1].text, "[]")
    t.eq(reply.result.structuredContent, nil)
    r.close()
  end)

  t.test("a program error is an isError result with the program's message", function()
    local r = rig()
    local reply = r.call("program_reload", { paths = json.array() })
    t.eq(reply.result.isError, true)
    t.eq(reply.result.content[1].text, "reload failed: modules/program/ui.lua:3: unexpected symbol")
    local unknown = r.rpc({ jsonrpc = "2.0", id = 9, method = "tools/call", params = { name = "program_fly" } })[1]
    t.eq(unknown.error.code, -32602)
    t.eq(unknown.error.message, "unknown tool: program_fly")
    r.close()
  end)

  t.test("a deprecated game_* tool name still reaches its program_* tool", function()
    local r = rig()
    local reply = r.call("game_state")
    t.eq(reply.error, nil)
    t.contains(reply.result.content[1].text, "smoke")
    r.close()
  end)

  t.test("a tool call times out (300 s for tests, 120 s for others)", function()
    local r = rig()
    t.eq(#r.rpc({ jsonrpc = "2.0", id = 5, method = "tools/call", params = { name = "program_test" } }), 0)
    t.eq(#r.rpc({ jsonrpc = "2.0", id = 6, method = "tools/call", params = { name = "program_control",
      arguments = { mode = "off" } } }), 0)
    t.eq(r.server:pending_count(), 2)
    for second = 1, 301 do
      r.time = second
      r.program:heartbeat({ frame = second })   -- alive: only the timeout ends the wait
      r.server:poll()
    end
    t.eq(#r.out, 2)
    local control, test = json.decode(r.out[1]), json.decode(r.out[2])
    t.eq(control.id, 6)
    t.eq(control.result.content[1].text, "timed out waiting for program tool control")
    t.eq(test.id, 5)
    t.eq(test.result.content[1].text, "timed out waiting for program tool test")
    t.eq(test.result.isError, true)
    r.close()
  end)

  t.test("a stale heartbeat fails the request after 5 s with its age", function()
    local r = rig()
    write_file(r.run .. "/status.json", '{"at":"2000-01-01T00:00:00Z","name":"program"}')
    r.rpc({ jsonrpc = "2.0", id = 7, method = "tools/call", params = { name = "program_test" } })
    r.time = 4.9
    r.server:poll()
    t.eq(#r.out, 0, "not before 5 s")
    r.time = 5
    r.server:poll()
    local reply = json.decode(r.out[1])
    t.eq(reply.id, 7)
    t.contains(reply.result.content[1].text, "program not responding (last heartbeat ")
    t.contains(reply.result.content[1].text, "s ago): it may be stuck in a loop or a blocking call, or not running")
    os.remove(r.run .. "/status.json")
    r.rpc({ jsonrpc = "2.0", id = 8, method = "tools/call", params = { name = "program_test" } })
    r.time = 11
    r.server:poll()
    t.contains(json.decode(r.out[2]).result.content[1].text, "program not responding (no heartbeat at " .. r.run
      .. "/status.json: is the program running?)")
    r.close()
  end)

  t.test("notifications get no reply; a cancelled call is dropped", function()
    local r = rig()
    t.eq(#r.rpc({ jsonrpc = "2.0", method = "notifications/initialized" }), 0)
    t.eq(#r.rpc({ jsonrpc = "2.0", method = "tools/call", params = { name = "program_state" } }), 0)
    t.eq(#r.rpc({ jsonrpc = "2.0", method = "something/unknown" }), 0)
    r.rpc({ jsonrpc = "2.0", id = 4, method = "tools/call", params = { name = "program_test" } })
    t.eq(r.server:pending_count(), 1)
    t.eq(#r.rpc({ jsonrpc = "2.0", method = "notifications/cancelled", params = { requestId = 4 } }), 0)
    t.eq(r.server:pending_count(), 0)
    r.close()
  end)

  t.test("ping, unknown methods, empty lists and a parse error", function()
    local r = rig()
    t.eq(r.rpc({ jsonrpc = "2.0", id = 1, method = "ping" })[1].id, 1)
    t.eq(r.out[1], '{"id":1,"jsonrpc":"2.0","result":{}}')
    t.eq(r.rpc({ jsonrpc = "2.0", id = 2, method = "nope" })[1].error.message, "method not found: nope")
    t.eq(r.rpc({ jsonrpc = "2.0", id = 3, method = "resources/list" })[1].result.resources[1], nil)
    t.contains(r.out[3], '"resources":[]')
    r.rpc("{not json")
    t.eq(r.out[4], '{"error":{"code":-32700,"message":"Parse error"},"id":null,"jsonrpc":"2.0"}')
    t.eq(#r.rpc("   "), 0)
    r.close()
  end)

  t.test("a JSON-RPC batch gets one Invalid Request error, not silence", function()
    local r = rig()
    local replies = r.rpc('[{"jsonrpc":"2.0","id":1,"method":"ping"},{"jsonrpc":"2.0","id":2,"method":"ping"}]')
    t.eq(#replies, 1)
    t.eq(replies[1].error.code, -32600); t.eq(replies[1].id, nil)
    t.contains(replies[1].error.message, "batches are not supported")
    r.close()
  end)

  t.test("initialize answers a version this server speaks: the client's if it is one, else the newest", function()
    local r = rig()
    local function asked(version)
      return r.rpc({ jsonrpc = "2.0", id = 1, method = "initialize", params = { protocolVersion = version } })[1]
        .result.protocolVersion
    end
    t.eq(asked("1999-01-01"), Mcp.PROTOCOL_VERSIONS[1], "an unknown version is not echoed")
    t.eq(asked("2024-11-05"), "2024-11-05")
    t.eq(asked("2025-06-18"), "2025-06-18")
    r.close()
  end)

  -- The program side of program_wait for real: `Watches` over a fake audit whose watch the test fires.
  local function waiting_rig()
    local r = rig()
    local now = 0
    local audit = { watch = function(self, match, fn) self.fn = fn return "w1" end }
    local watches = Watches.new({ audit = audit, path = r.run .. "/watch.jsonl", mono = function() return now end })
    r.program:tool("watch", function(args) return watches:add(args) end)
    r.program:tool("wait", function(args, id)
      watches:wait(id, args.watch, args.timeout, function(result, err) r.program:respond(id, err == nil, result, err) end,
        args.after)
      return nil, nil, true
    end, function(id) watches:cancel(id) end)
    r.watches = watches
    function r.press() audit.fn({ action = "click", target = "save", source = "human" }, { id = "w1" }) end
    function r.pump() r.program:poll(); watches:serve(); r.server:poll() end
    function r.later(seconds) now = now + seconds; r.time = r.time + seconds end
    r.call("program_watch", { match = { id = "save" } })
    return r
  end

  t.test("a cancelled program_wait is dropped in the program too: the next hit goes to the next wait", function()
    local r = waiting_rig()
    r.rpc({ jsonrpc = "2.0", id = 2, method = "tools/call", params = { name = "program_wait", arguments = { timeout = 60 } } })
    t.eq(#r.watches.waiters, 1, "the program holds the wait")
    r.rpc({ jsonrpc = "2.0", method = "notifications/cancelled", params = { requestId = 2 } })
    r.pump()
    t.eq(#r.watches.waiters, 0, "the cancel reached the program and dropped its waiter")
    r.press()
    r.pump()
    local before = #r.out
    r.rpc({ jsonrpc = "2.0", id = 3, method = "tools/call", params = { name = "program_wait", arguments = { timeout = 1 } } })
    r.pump()
    local reply = json.decode(r.out[before + 1])
    t.eq(reply.id, 3)
    local answer = json.decode(reply.result.content[1].text)
    t.eq(#answer.hits, 1, "the hit was kept for this wait"); t.eq(answer.hits[1].watch, "w1")
    r.close()
  end)

  t.test("a hit the program gave a wait nobody was still on is given again to the next one", function()
    local r = waiting_rig()
    r.rpc({ jsonrpc = "2.0", id = 2, method = "tools/call", params = { name = "program_wait", arguments = { timeout = 60 } } })
    r.press()
    r.pump()
    t.eq(#json.decode(json.decode(r.out[#r.out]).result.content[1].text).hits, 1, "a live wait gets the hit")
    -- The next wait is abandoned without a cancel reaching the program first: the program answers it anyway.
    r.rpc({ jsonrpc = "2.0", id = 3, method = "tools/call", params = { name = "program_wait", arguments = { timeout = 60 } } })
    r.server.pending = {}; r.server.count = 0            -- the bridge gave up on it (a client gone, a restart)
    r.press()
    r.pump()
    local before = #r.out
    r.rpc({ jsonrpc = "2.0", id = 4, method = "tools/call", params = { name = "program_wait", arguments = { timeout = 1 } } })
    r.pump()
    local answer = json.decode(json.decode(r.out[before + 1]).result.content[1].text)
    t.eq(#answer.hits, 1, "the second hit was not lost"); t.eq(answer.hits[1].hit, 2)
    r.close()
  end)

  t.test("a screenshot named through a symlink to the project is inside the root; a link out of it is not", function()
    local r = rig()
    local link = r.root .. "-link"
    os.execute(string.format("ln -s '%s' '%s'", r.root, link))
    local through = link .. "/.ai-wright/run/artifacts/shot.png"
    if not fileio.read_all(through) then os.remove(link) r.close() t.skip("needs symlinks") end
    r.program:tool("screenshot", function() return { path = through, width = 1, height = 1 } end)
    local reply = r.call("program_screenshot")
    t.eq(reply.result.isError, false, reply.result.content[1].text)
    t.eq(reply.result.content[1].type, "image")
    -- A bridge started inside the link, with the program naming the real path.
    r.server.root = link
    r.program:tool("screenshot", function() return { path = r.run .. "/artifacts/shot.png" } end)
    t.eq(r.call("program_screenshot").result.isError, false)
    r.server.root = r.root
    os.execute(string.format("ln -s /etc/hostname '%s/artifacts/escape.png'", r.run))
    r.program:tool("screenshot", function() return { path = r.run .. "/artifacts/escape.png" } end)
    local escape = r.call("program_screenshot")
    t.eq(escape.result.isError, true)
    t.contains(escape.result.content[1].text, "outside the program root")
    os.remove(link)
    r.close()
  end)

  t.test("the program's start moves the channel files aside, and the bridge reads on without a gap", function()
    local r = rig()
    t.eq(r.call("program_state").result.structuredContent.frame, 7)
    -- The program restarts on the same run directory while the bridge keeps running.
    local program = ProgramBridge.new({ dir = r.run, name = "program" })
    program:tool("state", function() return { frame = 99 } end)
    t.ok(fileio.read_all(r.run .. "/to_bridge.jsonl.1"), "the old file was moved aside")
    local before = #r.out
    r.server:handle(json.encode({ jsonrpc = "2.0", id = 5, method = "tools/call", params = { name = "program_state" } }))
    program:poll()
    r.server:poll()
    t.eq(#r.out, before + 1)
    t.eq(json.decode(r.out[before + 1]).result.structuredContent.frame, 99, "the new program answers on the new file")
    r.close()
  end)

  -- The real process: stdin and stdout, startup time, EOF.
  t.test("the bridge process answers over stdio, keeps stdout clean and exits on EOF", function()
    local r = rig()
    local source = love.filesystem.getSource()
    local out, err = r.root .. "/stdout.jsonl", r.root .. "/stderr.txt"
    local started = love.timer.getTime()
    local pipe = assert(io.popen(string.format("love '%s' --root '%s' > '%s' 2> '%s'", source, r.root, out, err), "w"))
    local function send(message) pipe:write(json.encode(message), "\n") pipe:flush() end
    local function lines()
      local text = fileio.read_all(out) or ""
      local found = {}
      for line in text:gmatch("([^\n]*)\n") do found[#found + 1] = line end
      return found
    end
    local function wait_for(count)
      local deadline = love.timer.getTime() + 5
      while love.timer.getTime() < deadline do
        r.program:poll()
        r.program:heartbeat({ frame = 1 })
        if #lines() >= count then return lines() end
        love.timer.sleep(0.005)
      end
      error("the bridge wrote " .. #lines() .. " lines, wanted " .. count .. "; stderr: " .. tostring(fileio.read_all(err)))
    end
    send({ jsonrpc = "2.0", id = 1, method = "initialize", params = { protocolVersion = "2024-11-05" } })
    local got = wait_for(1)
    local startup = love.timer.getTime() - started
    t.ok(startup < 2, "answered initialize in " .. startup .. " s")
    send({ jsonrpc = "2.0", method = "notifications/initialized" })
    send({ jsonrpc = "2.0", id = 2, method = "tools/call", params = { name = "program_state", arguments = json.object() } })
    send({ jsonrpc = "2.0", id = 3, method = "tools/call", params = { name = "program_screenshot",
      arguments = { label = "smoke" } } })
    got = wait_for(3)
    local replies = {}
    for _, line in ipairs(got) do
      local ok, message = pcall(json.decode, line)
      t.ok(ok and message.jsonrpc == "2.0", "stdout carries only protocol JSON: " .. line:sub(1, 80))
      replies[message.id] = message
    end
    t.eq(#got, 3, "the notification got no reply")
    t.contains(replies[2].result.content[1].text, "smoke")
    t.eq(replies[3].result.content[1].type, "image")
    local closing = love.timer.getTime()
    local closed, how, code = pipe:close()
    t.ok(love.timer.getTime() - closing < 2, "exited on EOF")
    t.ok(closed == true or code == 0, "exit status " .. tostring(how) .. " " .. tostring(code))
    t.eq(fileio.read_all(err) or "", "", "nothing on stderr")
    print(string.format("     (process startup to initialize reply: %.0f ms)", startup * 1000))
    r.close()
  end)

  t.test("an unknown argument exits 2 with the usage on stderr", function()
    local root = tmpdir()
    local status, _, code = os.execute(string.format("love '%s' --bogus </dev/null >'%s/out' 2>'%s/err'",
      love.filesystem.getSource(), root, root))
    t.ok(status == 2 or status == 512 or code == 2, "exit status " .. tostring(code or status))
    t.contains(fileio.read_all(root .. "/err"), "unknown argument: --bogus")
    t.eq(fileio.read_all(root .. "/out"), "")
    os.execute("rm -rf '" .. root .. "'")
  end)

  -- json.decode keeps an array's null as json.null (a table); pretty must write it as null, not [].
  t.test("pretty writes an array's null as null", function()
    t.eq(Mcp.pretty(json.decode("[1,null]")), "[\n  1,\n  null\n]")
  end)
end
