local a11y = require("modules.core.a11y")
local fileio = require("modules.core.fileio")
local helpers = require("modules.core.spec.helpers")
local json = require("modules.core.json")
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

return function(t)
  local function clean(path)
    os.remove(path)
    os.remove(path .. ".tmp")
    os.remove(path .. ".claim")
  end

  t.test("the bridge publishes a snapshot and applies queued actions", function()
    local snapshot_path = helpers.tmp_path("a11y-snapshot")
    local action_path = helpers.tmp_path("a11y-actions")
    clean(snapshot_path)
    clean(action_path)
    local program = { pressed = 0 }
    local s = helpers.screen(function(ui, a)
      if widgets.button(ui, {
        id = "ok", rect = rect.new(10, 10, 120, 32), label = "OK",
      }) then
        a.pressed = a.pressed + 1
      end
    end, { program = program })
    local bridge = a11y.install(s.ui, { path = snapshot_path, actions = action_path })
    s:frame()

    local payload = json.decode(fileio.read_all(snapshot_path) or "null")
    t.ok(payload, "the bridge writes a snapshot")
    t.eq(payload.version, 1)
    local found = nil
    for _, node in ipairs(payload.nodes) do
      if node.id == "ok" then found = node end
    end
    t.ok(found, "the semantic tree includes the button")
    t.eq(found.role, "button")
    t.eq(found.label, "OK")

    fileio.append_line(action_path, json.encode({ id = "ok", action = "press" }))
    t.eq(bridge.poll(), 1, "the action line is accepted")
    s:frame(2)
    t.eq(program.pressed, 1, "the queued press reaches the button")

    bridge.close()
    clean(snapshot_path)
    clean(action_path)
  end)

  t.test("a request with a seq is acknowledged a few frames later, with the reason if refused", function()
    local snapshot_path = helpers.tmp_path("a11y-ack")
    local action_path = helpers.tmp_path("a11y-ack-actions")
    clean(snapshot_path)
    clean(action_path)
    local bridge
    local s = helpers.screen(function(ui)
      bridge.poll()   -- what `Desktop:paint` does at the top of every frame
      widgets.button(ui, { id = "ok", rect = rect.new(10, 10, 120, 32), label = "OK" })
    end)
    bridge = a11y.install(s.ui, { path = snapshot_path, actions = action_path })
    s:frame()
    local function ack()
      return json.decode(fileio.read_all(snapshot_path)).ack
    end
    t.eq(ack(), nil, "nothing has been asked yet")

    fileio.append_line(action_path, json.encode({ seq = 7, id = "ok", action = "press" }))
    s:frame()
    t.eq(ack(), nil, "applied, but not settled: the tree does not show the result yet")
    s:frame(a11y.SETTLE + 1)
    t.eq(ack().seq, 7)
    t.eq(ack().ok, true)

    fileio.append_line(action_path, json.encode({ seq = 8, id = "missing", action = "press" }))
    s:frame(a11y.SETTLE + 2)
    t.eq(ack().seq, 8)
    t.eq(ack().ok, false)
    t.contains(ack().error, "missing")
    bridge.close()
    clean(snapshot_path)
    clean(action_path)
  end)

  t.test("an unchanged frame costs no file write, so an idle window does no I/O", function()
    local snapshot_path = helpers.tmp_path("a11y-quiet")
    clean(snapshot_path)
    local writes = 0
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "ok", rect = rect.new(10, 10, 120, 32), label = "OK" })
    end)
    local publish = a11y.publisher({ path = snapshot_path })
    local bridge = a11y.install(s.ui, {
      path = snapshot_path,
      publish = function(tree, focus, extra)
        if publish(tree, focus, extra) then writes = writes + 1 end
      end,
    })
    s:frame(10)
    t.eq(writes, 1, "ten identical frames wrote once")
    bridge.close()
    clean(snapshot_path)
  end)
end
