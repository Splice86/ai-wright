-- modules.tray.protocol: commands out, events in, malformed lines refused without raising.
local Protocol = require("modules.tray.protocol")
local json = require("modules.core.json")

return function(t)
  t.test("commands are one JSON object a line, keys sorted", function()
    t.eq(Protocol.command("show"), '{"cmd":"show"}')
    t.eq(Protocol.command("quit"), '{"cmd":"quit"}')
    t.eq(Protocol.command("set", { tooltip = "3 unread", icon = "mail" }), '{"cmd":"set","icon":"mail","tooltip":"3 unread"}')
    local line = Protocol.command("menu", { items = {
      { id = "open", label = "Open" }, { separator = true }, { id = "mute", label = "Mute", checked = true },
      { id = "off", enabled = false } } })
    t.eq(line, '{"cmd":"menu","items":[{"enabled":true,"id":"open","label":"Open"},{"separator":true},'
      .. '{"checked":true,"enabled":true,"id":"mute","label":"Mute"},{"enabled":false,"id":"off","label":"off"}]}')
    t.ok(not line:find("\n"), "a command is one line")
    t.eq(Protocol.command("menu", { items = {} }), '{"cmd":"menu","items":[]}')
  end)

  t.test("text that would break a line or a label is cleaned", function()
    local line = Protocol.command("set", { tooltip = "two\nlines\0 and \27[31mred" })
    t.ok(not line:find("\n", 1, true), "the newline is escaped by JSON")
    t.eq(json.decode(line).tooltip, "two\nlines and [31mred")
    local long = string.rep("é", 300)
    local label = Protocol.menu({ { id = "x", label = long } })[1].label
    t.ok(#label <= Protocol.MAX_LABEL, "cut to MAX_LABEL bytes")
    t.eq(#label % 2, 0, "cut at a character boundary")
  end)

  t.test("programmer mistakes raise with the bad value named", function()
    t.ok(not pcall(Protocol.command, "explode"), "unknown command")
    local ok, err = pcall(Protocol.menu, { { label = "no id" } })
    t.ok(not ok); t.contains(err, "needs an id")
    ok, err = pcall(Protocol.menu, { { id = "a" }, { id = "a" } })
    t.ok(not ok); t.contains(err, "used twice")
    ok, err = pcall(Protocol.menu, { { id = "a", checked = "yes" } })
    t.ok(not ok); t.contains(err, "checked")
    t.ok(not pcall(Protocol.command, "set", { icon = 3 }), "an icon must be a string")
  end)

  t.test("events decode to tables", function()
    local e = Protocol.decode('{"event":"ready","backend":"sni","pid":12,"protocol":1}')
    t.eq(e.event, "ready"); t.eq(e.backend, "sni"); t.eq(e.pid, 12)
    t.eq(Protocol.decode('{"event":"chosen","id":"open"}').id, "open")
    t.eq(Protocol.decode('{"event":"activated"}').event, "activated")
    t.eq(Protocol.decode('{"event":"exited","code":3}').code, 3)
    t.eq(Protocol.decode('{"event":"error"}').message, "the tray helper reported an error")
    t.eq(Protocol.decode('{"event":"probe","ok":false,"reason":"none"}').ok, false)
  end)

  t.test("malformed lines are refused with a reason, never raised", function()
    local cases = {
      { "", "not JSON" }, { "not json", "not JSON" }, { "[1,2]", "not a JSON object" },
      { '{"id":"x"}', "no event name" }, { '{"event":"nonsense"}', "unknown event" },
      { '{"event":"chosen"}', "needs id" }, { '{"event":"chosen","id":5}', "needs id" },
      { '{"event":"exited"}', "needs code" }, { '{"event":"probe"}', "needs ok" },
      { '"ready"', "not a JSON object" }, { '{"event":', "not JSON" },
      { string.rep("x", Protocol.MAX_LINE + 1), "longer than" },
    }
    for _, case in ipairs(cases) do
      local event, why = Protocol.decode(case[1])
      t.eq(event, nil, case[1]:sub(1, 30))
      t.contains(why, case[2])
    end
    t.eq(select(2, Protocol.decode(nil)), "not a string")
  end)
end
