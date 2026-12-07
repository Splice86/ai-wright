-- modules.tray with the real Linux helper (modules/tray/helpers/linux) and the desktop's tray
-- host. It puts an icon in the person's panel for a moment, so it runs only when asked:
-- AI_WRIGHT_TRAY_LIVE=1 love . --test modules.tray.tests.live_suite. With `busctl`, it also reads
-- the menu back over D-Bus and clicks the icon and an item the way the panel would.
local Tray = require("modules.tray")

local function shell(command)
  local pipe = io.popen(command .. " 2>&1", "r")
  local text = pipe and pipe:read("*a") or ""
  if pipe then pipe:close() end
  return text
end

local function pump(tray, want, timeout)
  local got = {}
  local deadline = love.timer.getTime() + (timeout or 8)
  while true do
    for _, event in ipairs(tray:update()) do got[#got + 1] = event end
    if want(got) or love.timer.getTime() > deadline then return got end
    love.timer.sleep(0.01)
  end
end

local function find(events, kind, field, value)
  for _, event in ipairs(events) do
    if event.type == kind and (field == nil or event[field] == value) then return event end
  end
end

return function(t)
  if os.getenv("AI_WRIGHT_TRAY_LIVE") ~= "1" then
    t.test("the real tray helper", function() t.skip("set AI_WRIGHT_TRAY_LIVE=1: it shows an icon in the panel") end)
    return
  end

  t.test("the real helper: probe, ready, menu over D-Bus, clicks back as events, clean quit", function()
    local tray = Tray.new({ id = "ai-wright_tray_live", title = "ai-wright tray check", tooltip = "a test icon",
      icon = "dialog-information",
      menu = { { id = "open", label = "Open" }, { separator = true }, { id = "mute", label = "Mute", checked = true },
        { id = "off", label = "Off", enabled = false } } })
    tray:available()
    pump(tray, function() return tray:available() ~= nil end)
    if not tray:available() then t.skip("no tray here: " .. tostring(tray:status().reason)) end
    tray:start()
    local events = pump(tray, function(got) return find(got, "ready") or find(got, "exited") end)
    local ready = find(events, "ready")
    t.ok(ready, "ready: " .. tostring(tray:status().error))
    pump(tray, function() return (tray:status().applied.menu or 0) >= 1 end)
    t.eq(tray:status().applied.menu, 1)

    if ready.backend == "sni" and shell("command -v busctl") ~= "" then
      local name = "org.kde.StatusNotifierItem-" .. ready.pid .. "-1"
      local layout = shell("busctl --user call -- " .. name .. " /MenuBar com.canonical.dbusmenu GetLayout iias 0 -1 0")
      t.contains(layout, '"Open"'); t.contains(layout, '"separator"'); t.contains(layout, '"checkmark"')
      t.contains(shell("busctl --user get-property " .. name .. " /StatusNotifierItem org.kde.StatusNotifierItem Title"),
        "ai-wright tray check")
      shell("busctl --user call " .. name .. " /StatusNotifierItem org.kde.StatusNotifierItem Activate ii 0 0")
      shell("busctl --user call " .. name .. " /MenuBar com.canonical.dbusmenu Event isvu 1 clicked s '' 0")
      shell("busctl --user call " .. name .. " /MenuBar com.canonical.dbusmenu Event isvu 4 clicked s '' 0")
      events = pump(tray, function(got) return find(got, "chosen") and find(got, "activated") end)
      t.ok(find(events, "activated"), "the icon's Activate came back")
      t.eq(find(events, "chosen").id, "open")
      t.eq(#events, 2, "the disabled item chose nothing")
      tray:set_menu({ { id = "only", label = "Only item" } })
      pump(tray, function() return (tray:status().applied.menu or 0) >= 2 end)
      t.contains(shell("busctl --user call -- " .. name .. " /MenuBar com.canonical.dbusmenu GetLayout iias 0 -1 0"),
        '"Only item"')
    end

    local done, ended = tray:shutdown()
    t.ok(ended, "the thread ended")
    t.eq(find(done, "exited").code, 0)
    t.ok(not io.open("/proc/" .. ready.pid .. "/stat", "rb"), "the helper is gone")
  end)
end
