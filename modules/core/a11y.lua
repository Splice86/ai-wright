-- A bridge between the semantic tree and whatever is outside this process: an OS accessibility
-- adapter, a screen reader, or another process driving this window (`remote.lua`).
--
-- The toolkit knows roles, labels, values, focus and the actions a node accepts. It does not
-- know AT-SPI, UIA or NSAccessibility, and it should not: those are platform bindings. This
-- module is the portable half: a JSON snapshot out, JSON action lines in. Inbound actions are queued
-- through `ui:action` (or one of the extra verbs in `remote.lua`), which is the same path a person's
-- input takes.
--
--   <prefix>.json            { version, focus, nodes, ack? }       rewritten only when it changes
--   <prefix>.actions.jsonl   { seq?, id?, action, value? } per line  consumed, once each
--
-- `ack = { seq, ok, error? }` is the reply to the last request that carried a `seq`. It is published
-- `SETTLE` frames after the request was applied, so the tree beside it already shows the result. A request
-- with no `seq` (an older adapter) is applied and not acknowledged, exactly as before.

local fileio = require("modules.core.fileio")
local json = require("modules.core.json")
local log = require("modules.core.log")
local remote = require("modules.core.remote")

local a11y = {}

--- Frames between applying a request and publishing its ack. A click resolves on the frame after it is
--- queued, and a dropdown's items are drawn a frame after that; three is what `Bot:click` also settles for.
a11y.SETTLE = 3

--- The files a window with `--a11y PREFIX` uses, and the two a driver also wants from it: its log and its
--- error document. One derivation, so the window and its driver agree.
function a11y.paths(prefix)
  return {
    path = prefix .. ".json",
    actions = prefix .. ".actions.jsonl",
    log = prefix .. ".log",
    error = prefix .. ".error.json",
  }
end

--- One snapshot object. `tree` is the array returned by `ui:semantics()`; `extra` fields (the `ack`) are
--- merged in.
function a11y.snapshot(tree, focus, extra)
  local document = { version = 1, focus = focus, nodes = tree or {} }
  for key, value in pairs(extra or {}) do document[key] = value end
  return json.encode(document)
end

--- A publish callback for `backend.publish_accessibility(nodes, focus)`. Writes only when
--- the document changed, so a still frame costs no file I/O.
function a11y.publisher(opts)
  local path = opts.path
  local last = nil
  return function(tree, focus, extra)
    local payload = a11y.snapshot(tree, focus, extra)
    if payload == last then return false end
    last = payload
    return fileio.write_atomic(path, payload .. "\n")
  end
end

--- Apply one request. A verb is `remote.verbs[action]`; anything else is an accessibility action for
--- `ui:action`. Returns the reply record, which settles `SETTLE` frames later (a verb that finishes
--- later, like a screenshot, sets `reply.waiting` and calls `reply.finish`).
local function apply(ui, event, verbs, channel)
  local reply = { seq = event.seq }
  function reply.finish(ok, why)
    reply.done = true
    reply.ok = ok == true
    reply.error = (not reply.ok) and (why or "refused") or nil
    reply.due = channel.frames + a11y.SETTLE
    reply.waiting = false
  end
  --- A gesture is several frames of input: press on one frame, release on the next, as a hand
  --- does (a widget sees `pressed` on the first). `steps` is a list of event lists; the first is
  --- queued now, each next one a frame later, and the reply settles after the last.
  function reply.sequence(steps)
    for _, queued in ipairs(steps[1] or {}) do
      queued.source = queued.source or "agent"
      ui:queue_event(queued)
    end
    if #steps <= 1 then return end
    reply.waiting = true
    reply.steps, reply.step = steps, 1
    -- Queued during frame N, step 1 is read at the start of N+1; step 2 goes in after N+1 ends.
    reply.next_at = channel.frames + 2
    channel.sequences = channel.sequences or {}
    channel.sequences[#channel.sequences + 1] = reply
  end
  local verb = verbs[event.action]
  local ok, why
  if verb then
    ok, why = verb(ui, event, reply)
  else
    ok = ui:action(event.id, event.action, event.value)
    if not ok then
      why = "no element '" .. tostring(event.id) .. "' accepts '" .. tostring(event.action) .. "'"
    end
  end
  -- A verb may already have finished the reply (a capture that completes inside the call); do not overwrite it.
  if not reply.waiting and not reply.done then reply.finish(ok, why) end
  return reply
end

--- Read queued requests and apply them. Returns the number accepted. A request whose action is neither a
--- verb nor addressed to an element is dropped (`ui:action` needs an id).
function a11y.poll(ui, path, verbs, channel)
  verbs = verbs or remote.verbs
  channel = channel or { frames = 0, replies = {} }
  local applied = 0
  for _, line in ipairs(fileio.take_lines(path)) do
    local ok, event = pcall(json.decode, line)
    if ok and type(event) == "table" and event.action and (event.id or verbs[event.action]) then
      local reply = apply(ui, event, verbs, channel)
      log.info("request", { seq = event.seq, action = event.action, id = event.id,
        ok = reply.waiting or reply.ok, error = reply.error })
      if reply.waiting or reply.ok then applied = applied + 1 end
      if reply.seq ~= nil then channel.replies[#channel.replies + 1] = reply end
    end
  end
  return applied
end

--- Queue the next frame of every gesture in progress; finish the ones that have played out.
local function advance(ui, channel)
  local keep = {}
  for _, reply in ipairs(channel.sequences or {}) do
    if channel.frames >= reply.next_at then
      reply.step = reply.step + 1
      for _, queued in ipairs(reply.steps[reply.step] or {}) do
        queued.source = queued.source or "agent"
        ui:queue_event(queued)
      end
      reply.next_at = channel.frames + 1
    end
    if reply.step >= #reply.steps then
      reply.finish(true)
    else
      keep[#keep + 1] = reply
    end
  end
  channel.sequences = keep
end

--- Move every reply whose settle time has come into `channel.ack`.
local function settle(channel)
  local keep = {}
  for _, reply in ipairs(channel.replies) do
    if not reply.waiting and reply.due <= channel.frames then
      channel.ack = { seq = reply.seq, ok = reply.ok, error = reply.error }
    else
      keep[#keep + 1] = reply
    end
  end
  channel.replies = keep
end

--- Install the bridge on a Ui. `opts.path` receives snapshots, `opts.actions` receives requests.
--- `opts.publish` may replace the file writer; `opts.verbs` the extra verbs.
--- Returns `poll`, `close`, and `wants_frame`: an idle window must call it from its `needs_frame`, because
--- the on-demand loop does not draw while nothing changes, and a request waiting in a file is a change the
--- loop cannot see.
function a11y.install(ui, opts)
  opts = opts or {}
  local previous = ui.backend.publish_accessibility
  local publish = opts.publish or a11y.publisher(opts)
  local verbs = opts.verbs or remote.verbs
  local channel = { frames = 0, replies = {}, sequences = {}, ack = nil }
  ui.backend.publish_accessibility = function(tree, focus)
    if previous then previous(tree, focus) end
    channel.frames = channel.frames + 1
    advance(ui, channel)
    settle(channel)
    -- `awake` says why this window keeps redrawing (`Ui:continuous`); absent when it is idle, which is the norm.
    local extra = channel.ack and { ack = channel.ack } or nil
    local reasons = ui:awake_reasons()
    if #reasons > 0 then
      extra = extra or {}
      extra.awake = reasons
    end
    publish(tree, focus, extra)
  end
  return {
    poll = function() return a11y.poll(ui, opts.actions, verbs, channel) end,
    close = function() ui.backend.publish_accessibility = previous end,
    wants_frame = function()
      return #channel.replies > 0 or #channel.sequences > 0 or fileio.has_content(opts.actions)
    end,
  }
end

return a11y
