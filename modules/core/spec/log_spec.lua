local fileio = require("modules.core.fileio")
local helpers = require("modules.core.spec.helpers")
local json = require("modules.core.json")
local log = require("modules.core.log")

return function(t)
  local function collect(opts)
    local lines = {}
    opts = opts or {}
    opts.write = function(line) lines[#lines + 1] = line end
    opts.stderr = false
    opts.clock = opts.clock or function() return 0 end
    log.configure(opts)
    return lines
  end

  t.test("a line is one JSON object with the time, the event and its fields", function()
    local lines = collect({ name = "notes" })
    log.info("step", { index = 2, ok = true, error = 'bad "thing"\n', nested = { a = 1 } })
    log.configure({})
    local record = json.decode(lines[1])
    t.eq(record.event, "step")
    t.eq(record.level, "info")
    t.eq(record.name, "notes")
    t.eq(record.index, 2)
    t.eq(record.ok, true)
    t.eq(record.error, 'bad "thing"\n')
    t.eq(record.nested.a, 1)
    t.ok(record.t:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$"), "an ISO UTC time")
    t.eq(record.ms, 0)
  end)

  t.test("the elapsed milliseconds come from the clock", function()
    local now = 10
    local lines = collect({ clock = function() return now end })
    now = 10.25
    log.info("x")
    log.configure({})
    t.eq(json.decode(lines[1]).ms, 250)
  end)

  t.test("the level filters: debug is off by default, error is never lost", function()
    local lines = collect()
    log.debug("quiet")
    log.info("normal")
    log.warn("careful")
    log.error("bad")
    t.eq(#lines, 3, "debug was dropped")
    log.configure({})
    local debug_lines = collect({ level = "debug" })
    log.debug("loud")
    t.eq(#debug_lines, 1)
    log.configure({})
    local errors_only = collect({ level = "error" })
    log.warn("careful")
    log.error("bad")
    t.eq(#errors_only, 1)
    log.configure({})
    local unknown = collect({ level = "shouting" })
    log.info("x")
    t.eq(#unknown, 1, "an unknown level means info, not silence")
    log.configure({})
  end)

  t.test("the file is chosen by flag, then environment, and every line is on disk at once", function()
    local path = helpers.tmp_path("log-test.jsonl")
    os.remove(path)
    local none = function() return nil end
    t.eq(log.configure({ argv = {}, getenv = none, stderr = false }), nil)
    t.eq(log.configure({ argv = { "--log-file", path }, getenv = none, stderr = false }), path)
    log.info("first")
    log.warn("second", { n = 2 })
    local text = fileio.read_all(path)
    t.ok(text, "written without a flush or a close: a crash cannot lose it")
    local count = 0
    for line in text:gmatch("[^\n]+") do
      count = count + 1
      t.ok(json.decode(line).event, "each line parses")
    end
    t.eq(count, 2)
    t.eq(log.configure({ argv = {}, getenv = function() return "/env/log" end, stderr = false }), "/env/log")
    t.eq(log.configure({ argv = { "--log-file", path }, getenv = function() return "/env/log" end,
      stderr = false }), path, "the flag beats the environment")
    log.configure({})
    os.remove(path)
  end)

  t.test("a log call never raises, whatever it is given", function()
    collect()
    local cyclic = {}
    cyclic.self = cyclic
    t.ok(pcall(log.info, "cyclic", { value = cyclic }))
    t.ok(pcall(log.info, "function", { value = function() end }))
    t.ok(pcall(log.info, "nan", { value = 0 / 0, inf = math.huge }))
    log.configure({ write = function() error("the disk is gone") end, stderr = false })
    t.ok(pcall(log.info, "broken sink"))
    t.eq(log.info("broken sink"), false, "and it says it did not write")
    log.configure({ path = "/no/such/dir/x.log", stderr = false })
    t.ok(pcall(log.error, "bad path"))
    log.configure({})
  end)

  t.test("an error is also echoed to stderr, so a failure is never silent", function()
    local echoed = {}
    log.configure({ write = nil, path = nil, stderr = { write = function(_, text) echoed[#echoed + 1] = text end } })
    log.error("crash", { error = "boom" })
    log.info("fine")
    log.configure({})
    t.eq(#echoed, 1)
    t.contains(echoed[1], "crash: boom")
  end)

  t.test("tail returns the last lines of a log, and nothing for a missing file", function()
    local path = helpers.tmp_path("log-tail.jsonl")
    os.remove(path)
    for index = 1, 30 do fileio.append_line(path, "line " .. index) end
    local tail = log.tail(path, 3)
    t.eq(#tail, 3)
    t.eq(tail[1], "line 28")
    t.eq(tail[3], "line 30")
    t.eq(#log.tail(path, 100), 30)
    t.eq(#log.tail(helpers.tmp_path("no-such-log"), 5), 0)
    t.eq(#log.tail(nil, 5), 0)
    os.remove(path)
  end)
end
