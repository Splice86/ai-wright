local crash = require("modules.core.crash")
local fileio = require("modules.core.fileio")
local helpers = require("modules.core.spec.helpers")
local json = require("modules.core.json")

return function(t)
  t.test("the error document is real JSON, whatever the message holds", function()
    local message = 'main.lua:3: bad "thing"\n\tstack\\trace\1'
    local document = json.decode(crash.document(message, "TRACE\n" .. message))
    t.eq(document.ok, false)
    t.eq(document.exit, 70)
    t.eq(document.error, message)
    t.eq(document.traceback, "TRACE\n" .. message)
  end)

  t.test("the error file is named by a flag (last wins) or the environment", function()
    local none = function() return nil end
    t.eq(crash.error_file({}, none), nil)
    t.eq(crash.error_file({ "--error-file", "/a" }, none), "/a")
    t.eq(crash.error_file({ "--error-file", "/a", "--error-file", "/b" }, none), "/b")
    t.eq(crash.error_file({}, function() return "/env" end), "/env")
    t.eq(crash.error_file({ "--error-file", "/flag" }, function() return "/env" end), "/flag")
    t.eq(crash.error_file({}, function() return "" end), nil, "an empty variable is not a path")
  end)

  t.test("the handler reports, writes the file, and exits 70 instead of waiting", function()
    local path = helpers.tmp_path("crash.json")
    os.remove(path)
    local written, exited = {}, nil
    local saved = love.errorhandler
    local handler = crash.install({
      argv = { "--error-file", path },
      stderr = { write = function(_, text) written[#written + 1] = text end, flush = function() end },
      exit = function(code) exited = code end,
      reports = false,
    })
    t.eq(love.errorhandler, handler, "it is what LÖVE will call")
    handler("main.lua:9: boom")
    love.errorhandler = saved
    t.eq(exited, 70)
    t.contains(written[1], "ai-wright crashed: main.lua:9: boom")
    t.contains(written[1], "stack traceback", "the stack is part of the report")
    t.contains(written[1], "rather than wait for a click")
    local document = json.decode(fileio.read_all(path))
    t.eq(document.ok, false)
    t.contains(document.error, "boom")
    os.remove(path)
  end)

  t.test("a handler that cannot write still exits: a failing handler would fall back to LÖVE's", function()
    local exited
    local saved = love.errorhandler
    local handler = crash.install({
      argv = { "--error-file", helpers.tmp_path("no-such-dir") .. "/x/y.json" },
      stderr = { write = function() error("stderr is closed") end, flush = function() end },
      exit = function(code) exited = code end,
      reports = false,
    })
    handler("boom")
    love.errorhandler = saved
    t.eq(exited, 70)
  end)

  -- A save directory in memory: { mkdir, write, read, remove, list }, as `crash.file_report` takes it.
  local function memory_fs()
    local files = {}
    local fs = { files = files }
    function fs.mkdir() return true end
    function fs.write(path, text) files[path] = text; return true end
    function fs.read(path) return files[path] end
    function fs.remove(path) local had = files[path] ~= nil; files[path] = nil; return had end
    function fs.list(dir)
      local out = {}
      for path in pairs(files) do
        local name = path:match("^" .. dir:gsub("%-", "%%-") .. "/(.+)$")
        if name then out[#out + 1] = name end
      end
      return out
    end
    return fs
  end

  local function quiet_handler(reports, sink)
    return crash.install({
      argv = { "--level", "3", "--token=abc123", "--password", "hunter2" },
      getenv = function() return nil end,
      stderr = { write = function(_, text) sink[#sink + 1] = text end, flush = function() end },
      exit = function(code) sink.exit = code end,
      configure = false,
      reports = reports,
    })
  end

  t.test("a crash files a report in the save directory, secrets redacted", function()
    local fs, out, saved = memory_fs(), {}, love.errorhandler
    quiet_handler({ fs = fs, clock = function() return 1796225400 end, program_version = "1.2" }, out)("main.lua:4: boom")
    love.errorhandler = saved
    t.eq(out.exit, 70)
    local list = crash.reports({ fs = fs })
    t.eq(#list, 1)
    t.eq(list[1].time, 1796225400)
    t.contains(list[1].error, "boom")
    local report = crash.read(list[1].id, { fs = fs })
    t.eq(report.version, 1)
    t.eq(report.program.version, "1.2")
    t.contains(report.traceback, "stack traceback")
    t.ok(report.platform.lua)
    t.eq(table.concat(report.args, " "), "--level 3 --token=<redacted> --password <redacted>")
  end)

  t.test("secret-looking arguments are redacted, the rest kept", function()
    local function redacted(argv) return table.concat(crash.redact_args(argv), " ") end
    t.eq(redacted({ "token=x", "--api-key=y", "--secret", "z", "https://h/p?a=1&access_token=q", "--key=" }),
      "token=<redacted> --api-key=<redacted> --secret <redacted> https://h/p?a=1&access_token=<redacted> --key=")
    t.eq(redacted({ "--level=3", "--window", "main" }), "--level=3 --window main")
  end)

  t.test("only the newest are kept: the cap evicts the oldest", function()
    local fs, now = memory_fs(), 1000
    local opts = { fs = fs, keep = 3, clock = function() return now end }
    for index = 1, 5 do
      now = 1000 + index * 60
      t.ok(crash.file_report("error " .. index, "trace", opts))
    end
    local list = crash.reports({ fs = fs })
    t.eq(#list, 3)
    t.eq(list[1].error, "error 5", "newest first")
    t.eq(list[3].error, "error 3")
  end)

  t.test("two crashes in the same second get different ids", function()
    local fs = memory_fs()
    local opts = { fs = fs, clock = function() return 5000 end }
    local a, b = crash.file_report("a", "t", opts), crash.file_report("b", "t", opts)
    t.ok(a ~= b)
    t.eq(crash.reports({ fs = fs })[1].error, "b")
  end)

  t.test("a broken filesystem changes neither the printed error nor the exit code", function()
    local broken = {
      mkdir = function() error("disk gone") end, write = function() error("disk gone") end,
      read = function() error("disk gone") end, remove = function() error("disk gone") end,
      list = function() error("disk gone") end,
    }
    local out, saved = {}, love.errorhandler
    quiet_handler({ fs = broken }, out)("main.lua:5: real error")
    love.errorhandler = saved
    t.eq(out.exit, 70)
    t.contains(out[1], "main.lua:5: real error")
    t.contains(table.concat(out), "crash report was not kept")
    local id, reason = crash.file_report("x", "y", { fs = { write = function() return false, "full" end } })
    t.eq(id, nil); t.contains(reason, "full")
  end)

  t.test("reports = false or AI_WRIGHT_CRASH_REPORTS=0 files nothing", function()
    t.eq(crash.reports_enabled(false), false)
    t.eq(crash.reports_enabled(nil, function() return "0" end), false)
    t.eq(crash.reports_enabled(nil, function() return nil end), true)
    local fs, out, saved = memory_fs(), {}, love.errorhandler
    crash.install({ argv = {}, getenv = function(name) return name == "AI_WRIGHT_CRASH_REPORTS" and "off" or nil end,
      stderr = { write = function() end, flush = function() end }, exit = function(code) out.exit = code end,
      configure = false, reports = { fs = fs } })("boom")
    love.errorhandler = saved
    t.eq(out.exit, 70)
    t.eq(#crash.reports({ fs = fs }), 0)
  end)

  t.test("list, read and clear", function()
    local fs = memory_fs()
    local opts = { fs = fs, clock = function() return 7000 end }
    local first = crash.file_report("one", "t", opts)
    local second = crash.file_report("two", "t", opts)
    fs.files["crash-reports/19990101-000000.json"] = "not json"
    t.eq(#crash.reports({ fs = fs }), 2, "an unreadable file is skipped")
    t.eq(crash.read("../etc/passwd", { fs = fs }), nil, "an id is not a path")
    t.eq(crash.read("nope", { fs = fs }), nil)
    t.eq(crash.clear(first, { fs = fs }), true)
    t.eq(crash.clear(first, { fs = fs }), false, "already gone")
    t.eq(crash.reports({ fs = fs })[1].id, second)
    t.eq(crash.clear_all({ fs = fs }), 2)
    t.eq(#crash.reports({ fs = fs }), 0)
  end)

  t.test("view.install uses it, with the view's own wording", function()
    local saved = love.errorhandler
    local written = {}
    local view = require("modules.core.view")
    local handler = view.install()
    t.eq(love.errorhandler, handler)
    love.errorhandler = saved
    t.contains(view.report("x"), "view failed: x")
  end)
end
