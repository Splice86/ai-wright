local Notify = require("modules.core.notify")
local Jobs = require("modules.core.jobs")

local RUNNER = "modules.core.spec.fixtures.notify_runner"
local NASTY = "It's $HOME `id` $(id); \"quoted\" \\ back\nsecond line"

local function has_threads()
  return love and love.thread and love.thread.newThread and love.timer and love.timer.sleep
end

local function posix_shell()
  return package.config:sub(1, 1) == "/" and io.popen ~= nil
end

-- Run `command` with its tool replaced by printf, and return the words the tool would get.
local function words_of(command, tool)
  local pipe = io.popen("printf '[%s]' " .. command:sub(#tool + 2))
  local text = pipe:read("*a")
  pipe:close()
  local words = {}
  for word in text:gmatch("%[(.-)%]") do words[#words + 1] = word end
  return words
end

local function from_base64(text)
  local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local bits = text:gsub("=", ""):gsub(".", function(c)
    local n, out = alphabet:find(c, 1, true) - 1, ""
    for i = 5, 0, -1 do out = out .. (math.floor(n / 2 ^ i) % 2) end
    return out
  end)
  return (bits:gsub("%d%d%d%d%d%d%d%d", function(byte) return string.char(tonumber(byte, 2)) end))
end

-- UTF-16LE of ASCII text back to a string (enough for the script's own words).
local function ascii_of_utf16(bytes)
  return (bytes:gsub("(.)%z", "%1"))
end

local function notifier(fn, opts)
  opts = opts or {}
  opts.platform = opts.platform or "linux"
  opts.runner = { module = RUNNER, fn = fn }
  opts.jobs = opts.jobs or Jobs.new({ threads = false })
  return Notify.new(opts)
end

return function(t)
  t.test("linux: notify-send gets the title and body as two words, whatever they hold", function()
    local command = Notify.command("linux", { title = "-5 degrees", body = NASTY, urgency = "critical", icon = "dialog information" })
    t.eq(command:sub(1, 26), "notify-send -u critical -i")
    t.contains(command, " -- '-5 degrees' ")
    if not posix_shell() then t.skip("needs a POSIX shell to read the words back") end
    local words = words_of(command, "notify-send")
    t.eq(#words, 7)
    t.eq(words[4], "dialog information")
    t.eq(words[5], "--")
    t.eq(words[6], "-5 degrees")
    t.eq(words[7], NASTY, "no quote, $, backtick or newline escaped the quoting")
  end)

  t.test("linux: no body, no icon and the default urgency make a short command", function()
    t.eq(Notify.command("linux", { title = "Done" }), "notify-send -u normal -- 'Done'")
  end)

  t.test("macos: osascript gets the text as arguments of a run handler, never as AppleScript", function()
    local command = Notify.command("macos", { title = "Saved", body = NASTY })
    t.eq(command:sub(1, 10), "osascript ")
    t.contains(command, "display notification (item 3 of argv) with title (item 2 of argv)")
    if not posix_shell() then t.skip("needs a POSIX shell to read the words back") end
    local words = words_of(command, "osascript")
    t.eq(#words, 9)
    t.eq(words[7], "notify", "a plain word first, so a title starting with - is not an option")
    t.eq(words[8], "Saved")
    t.eq(words[9], NASTY)
  end)

  t.test("windows: the script is encoded, so the command line holds no text of the message", function()
    t.eq(Notify.encode_powershell("A"), "QQA=")
    t.eq(Notify.encode_powershell("\226\130\172"), "rCA=", "the euro sign is one UTF-16 unit")
    t.eq(Notify.encode_powershell("\240\159\152\128"), "PdgA3g==", "an emoji is a surrogate pair")
    local command = Notify.command("windows", { title = "It's done", body = "a ’quote’ $x `y`", urgency = "critical" })
    t.eq(command:match("^powershell %-NoProfile %-NonInteractive %-WindowStyle Hidden %-EncodedCommand [%w%+/=]+$") ~= nil, true,
      "only base64 after the flags: nothing for cmd.exe to read")
    local script = from_base64(command:match("(%S+)$"))
    local ascii = ascii_of_utf16(script)
    t.contains(ascii, "$n.BalloonTipTitle = 'It''s done'")
    t.contains(ascii, "SystemIcons]::Warning")
    t.contains(script, "\025\032\025\032q\0u\0o\0t\0e\0\025\032\025\032", "a typographic quote is doubled too")
  end)

  t.test("text is cut at a character boundary and NUL bytes are dropped", function()
    local long = string.rep("é", Notify.MAX_BODY)        -- two bytes each
    local command = Notify.command("linux", { title = "a\0b", body = long })
    t.contains(command, "-- 'ab' ")
    local body = command:match("'([^']+)'$")
    t.eq(#body, Notify.MAX_BODY, "a thousand bytes: five hundred whole characters")
    t.eq(body, string.rep("é", Notify.MAX_BODY / 2))
    local odd = Notify.command("linux", { title = "x", body = "a" .. long }):match("'([^']+)'$")
    t.eq(#odd, Notify.MAX_BODY - 1, "a character that would not fit is left out, not split")
  end)

  t.test("a missing title or an unknown urgency is a programmer's mistake", function()
    t.eq(pcall(Notify.command, "linux", { body = "x" }), false)
    t.eq(pcall(Notify.command, "linux", { title = "x", urgency = "loud" }), false)
    t.eq(pcall(Notify.new, { platform = "amiga" }), false)
  end)

  t.test("the platform comes from jit.os", function()
    t.eq(Notify.platform("Linux"), "linux")
    t.eq(Notify.platform("BSD"), "linux")
    t.eq(Notify.platform("OSX"), "macos")
    t.eq(Notify.platform("Windows"), "windows")
    t.eq(Notify.probe("linux"), "command -v notify-send >/dev/null 2>&1")
    t.eq(Notify.probe("windows"), "where powershell >NUL 2>&1")
  end)

  t.test("a send is reported ok, and teaches that the tool is there", function()
    local notify = notifier("shown")
    local sent = notify:send({ title = "Export finished", body = "map.png" })
    t.eq(sent.done, true); t.eq(sent.ok, true); t.eq(sent.error, nil)
    t.eq(notify:available(), true)
  end)

  t.test("a failing tool reports why", function()
    local sent = notifier("failed"):send({ title = "x" })
    t.eq(sent.done, true); t.eq(sent.ok, false)
    t.contains(sent.error, "no daemon")
  end)

  t.test("no tool: available is false, and a later send fails at once without a job", function()
    local jobs = Jobs.new({ threads = false })
    local notify = notifier("missing", { jobs = jobs })
    t.eq(notify:available(), false)
    local started = jobs:stats().started
    local sent = notify:send({ title = "x" })
    t.eq(sent.done, true); t.eq(sent.ok, false)
    t.contains(sent.error, "notify-send was not found")
    t.eq(jobs:stats().started, started, "no job was started for a tool known to be missing")
  end)

  t.test("send returns at once while the tool runs on a worker, and a hung tool times out", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local notify = Notify.new({ platform = "linux", runner = { module = RUNNER, fn = "hangs" }, timeout = 0.2 })
    local before = love.timer.getTime()
    local sent = notify:send({ title = "x" })
    t.ok(love.timer.getTime() - before < 0.05, "send did not wait for the tool")
    t.eq(sent.done, false)
    local deadline = before + 5
    while not sent.done and love.timer.getTime() < deadline do notify:update(); love.timer.sleep(0.01) end
    t.eq(sent.done, true); t.eq(sent.ok, false)
    t.contains(sent.error, "did not finish")
    notify:shutdown()
  end)

  t.test("available is nil until the probe on the worker answers", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local notify = Notify.new({ platform = "linux", runner = { module = RUNNER, fn = "shown" } })
    t.eq(notify:available(), nil)
    local deadline = love.timer.getTime() + 5
    while notify:available() == nil and love.timer.getTime() < deadline do notify:update(); love.timer.sleep(0.005) end
    t.eq(notify:available(), true)
    notify:shutdown()
  end)

  t.test("exec: the probe, the exit status and stderr reach the result", function()
    if not posix_shell() then t.skip("needs a POSIX shell") end
    local absent = Notify.exec({ platform = "linux", probe = "false", command = "true" })
    t.eq(absent.ok, false); t.eq(absent.available, false)
    t.eq(Notify.exec({ platform = "linux", probe = "true", probe_only = true }).available, true)
    t.eq(Notify.exec({ platform = "linux", probe = "true", command = "true" }).ok, true)
    local failed = Notify.exec({ platform = "linux", probe = "true", command = "echo 'no daemon' >&2; exit 3" })
    t.eq(failed.ok, false); t.eq(failed.available, true)
    t.contains(failed.error, "exit 3")
    t.contains(failed.error, "no daemon")
  end)
end
