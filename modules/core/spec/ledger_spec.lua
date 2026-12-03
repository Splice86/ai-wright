-- Tests for the dev ledger: redaction of secrets, file rotation and reading the tail.
local helpers = require("modules.core.spec.helpers")
local Ledger = require("modules.core.dev.ledger")

local function fresh_dir(name)
  local dir = helpers.tmp_path(name)
  for _, file in ipairs({ "/ledger.jsonl", "/ledger.1.jsonl", "/ledger.2.jsonl", "/ledger.3.jsonl" }) do
    os.remove(dir .. file)
  end
  return dir
end

local function read(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

return function(t)
  t.test("secret keys are recognised by word, not by substring", function()
    for _, key in ipairs({ "password", "api_key", "apiKey", "access_token", "Authorization",
      "client_secret", "cookie", "credentials", "private_key", "refreshToken" }) do
      t.ok(Ledger.secret_key(key), key)
    end
    for _, key in ipairs({ "budget_tokens", "input_tokens", "name", "key", "author", "secretary_count" }) do
      t.eq(Ledger.secret_key(key), false, key)
    end
  end)

  t.test("emit redacts secrets in data, nested tables and context before writing", function()
    local dir = fresh_dir("ledger-redact")
    local ledger = Ledger.new({ dir = dir })
    ledger:context({ session_token = "ctx-secret" })
    local record = ledger:emit("command", "login", {
      user = "ada", password = "hunter2",
      headers = { Authorization = "Bearer abc.def", accept = "json" },
      note = "sent Bearer xyz-123 upstream",
      budget_tokens = 2000,
    })
    t.eq(record.data.user, "ada")
    t.eq(record.data.password, "<redacted>")
    t.eq(record.data.headers.Authorization, "<redacted>")
    t.eq(record.data.headers.accept, "json")
    t.eq(record.data.note, "sent Bearer <redacted> upstream")
    t.eq(record.data.budget_tokens, 2000)
    t.eq(record.session_token, "<redacted>")
    local text = read(dir .. "/ledger.jsonl")
    t.ok(not text:find("hunter2", 1, true))
    t.ok(not text:find("abc.def", 1, true))
    t.ok(not text:find("xyz-123", 1, true))
    t.ok(not text:find("ctx-secret", 1, true))
  end)

  t.test("error redacts its data, message and traceback", function()
    local dir = fresh_dir("ledger-redact-error")
    local ledger = Ledger.new({ dir = dir })
    local record = ledger:error("http", "401 for Bearer sk-live-1", "at Bearer sk-live-1", { api_key = "sk-live-1" })
    t.eq(record.data.api_key, "<redacted>")
    t.eq(record.data.error, "401 for Bearer <redacted>")
    t.eq(record.data.traceback, "at Bearer <redacted>")
    t.ok(not read(dir .. "/ledger.jsonl"):find("sk-live-1", 1, true))
  end)

  t.test("a custom redactor replaces the rule, and false turns it off", function()
    local custom = Ledger.new({ dir = fresh_dir("ledger-redact-custom"), redact = function(key, value)
      if key == "pin" then return "****" end
    end })
    local record = custom:emit("event", "x", { pin = "1234", password = "kept" })
    t.eq(record.data.pin, "****")
    t.eq(record.data.password, "kept")
    local plain = Ledger.new({ dir = fresh_dir("ledger-redact-off"), redact = false })
    t.eq(plain:emit("event", "x", { password = "kept" }).data.password, "kept")
  end)

  t.test("the file rotates past max_bytes and keeps only `keep` old files", function()
    local dir = fresh_dir("ledger-rotate")
    local ledger = Ledger.new({ dir = dir, max_bytes = 600, keep = 2 })
    for i = 1, 40 do ledger:emit("event", "tick", { i = i, pad = string.rep("x", 40) }) end
    local current = read(dir .. "/ledger.jsonl")
    t.ok(#current <= 600, "current file is under the cap")
    t.ok(read(dir .. "/ledger.1.jsonl") ~= nil)
    t.ok(read(dir .. "/ledger.2.jsonl") ~= nil)
    t.eq(read(dir .. "/ledger.3.jsonl"), nil)
    local tail = Ledger.tail(dir .. "/ledger.jsonl", 1)
    t.contains(tail[1], '"i":40')
  end)

  t.test("a new ledger counts the existing file toward the cap", function()
    local dir = fresh_dir("ledger-rotate-reopen")
    local first = Ledger.new({ dir = dir, max_bytes = 400 })
    for i = 1, 3 do first:emit("event", "tick", { i = i, pad = string.rep("x", 60) }) end
    local second = Ledger.new({ dir = dir, max_bytes = 400 })
    t.ok(second.size > 0)
    for i = 4, 6 do second:emit("event", "tick", { i = i, pad = string.rep("x", 60) }) end
    t.ok(read(dir .. "/ledger.1.jsonl") ~= nil)
  end)

  t.test("tail reads the last lines of a file larger than one block", function()
    local dir = fresh_dir("ledger-tail")
    require("modules.core.fileio").ensure_dir(dir)
    local handle = assert(io.open(dir .. "/ledger.jsonl", "wb"))
    for i = 1, 3000 do handle:write('{"i":', i, ',"pad":"', string.rep("y", 20), '"}\n') end
    handle:close()
    local tail = Ledger.tail(dir .. "/ledger.jsonl", 3)
    t.eq(#tail, 3)
    t.contains(tail[1], '"i":2998')
    t.contains(tail[3], '"i":3000')
    t.eq(#Ledger.tail(dir .. "/ledger.jsonl", 5000), 3000)
    t.eq(#Ledger.tail(dir .. "/missing.jsonl", 3), 0)
  end)
end
