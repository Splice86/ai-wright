-- Where a key lives and everywhere it must not appear. Each claim in
-- modules/llm/credentials.lua is a case here.
local json = require("modules.core.json")
local Client = require("modules.llm.client")
local Credentials = require("modules.llm.credentials")
local Message = require("modules.llm.message")
local Providers = require("modules.llm.providers")
local Transport = require("modules.llm.transport")

local KEY = "sk-test-SECRET-0123456789"

--- An `io.popen` that runs nothing: it records each command and what was written to it.
local function fake_popen(answers)
  local calls = {}
  local function popen(command, mode)
    local call = { command = command, mode = mode or "r", written = {} }
    calls[#calls + 1] = call
    local pipe = {}
    function pipe:write(text) call.written[#call.written + 1] = text return true end
    function pipe:read()
      for pattern, answer in pairs(answers or {}) do
        if command:find(pattern, 1, true) then return answer end
      end
      return ""
    end
    function pipe:close() return true end
    return pipe
  end
  return popen, calls
end

return function(t)
  t.test("a reference is not a key: env refs read the environment and store nothing", function()
    local credentials = Credentials.new({ backends = { Credentials.env(function(name) return name == "MY_KEY" and KEY or nil end), Credentials.memory() } })
    local key, where = credentials:get("env:MY_KEY")
    t.eq(key, KEY); t.eq(where, "env")
    t.eq(credentials:get("env:OTHER"), nil)
    local ok, why = credentials:set("env:MY_KEY", "x")
    t.eq(ok, false); t.contains(why, "outside the program")
    ok, why = credentials:get(KEY)
    t.eq(ok, nil); t.contains(why, "not a credential reference")
  end)

  t.test("describe says where a key is and never what it is", function()
    local credentials = Credentials.new({ backends = { Credentials.memory() } })
    t.eq(credentials:describe("key:lan").present, false)
    local ok, where = credentials:set("key:lan", KEY)
    t.eq(ok, true); t.eq(where, "memory")
    local described = credentials:describe("key:lan")
    t.eq(described.present, true); t.eq(described.where, "memory")
    t.eq(json.encode(described):find(KEY, 1, true), nil)
    credentials:delete("key:lan")
    t.eq(credentials:get("key:lan"), nil)
    ok, where = credentials:set("key:lan", "")
    t.eq(ok, false)
    ok, where = credentials:set("key:lan", "two\nlines")
    t.eq(ok, false)
  end)

  t.test("redact removes every key the store has seen, wherever it appears", function()
    local credentials = Credentials.new({ backends = { Credentials.memory() } })
    credentials:set("key:a", KEY)
    local text = credentials:redact("401 for Authorization: Bearer " .. KEY .. " (again " .. KEY .. ")")
    t.eq(text:find(KEY, 1, true), nil)
    t.contains(text, "Bearer [redacted] (again [redacted])")
    t.eq(credentials:redact("nothing secret here"), "nothing secret here")
  end)

  t.test("the keychain tools get the key on standard input, never on the command line", function()
    for _, case in ipairs({ { kind = "secret-tool" }, { kind = "security" }, { kind = "dpapi", dir = "C:\\Users\\me" } }) do
      local popen, calls = fake_popen()
      local backend = Credentials.keychain({ kind = case.kind, popen = popen, dir = case.dir })
      t.eq(backend.set("key:openai", KEY), true, case.kind)
      backend.get("key:openai"); backend.delete("key:openai")
      t.eq(#calls, 3)
      for _, call in ipairs(calls) do
        t.eq(call.command:find(KEY, 1, true), nil, case.kind .. ": the key is in a command line: " .. call.command)
      end
      t.contains(table.concat(calls[1].written), KEY, case.kind .. ": the key goes in on stdin")
      t.eq(calls[1].mode, "w")
    end
  end)

  t.test("a keychain is detected per platform, and a machine without one has none", function()
    local popen = fake_popen({ ["secret-tool"] = "/usr/bin/secret-tool\n" })
    t.eq(Credentials.keychain_kind({ os = "Linux", popen = popen }), "secret-tool")
    t.eq(Credentials.keychain_kind({ os = "Linux", popen = (fake_popen()) }), nil)
    t.eq(Credentials.keychain_kind({ os = "OSX", popen = (fake_popen({ ["security"] = "/usr/bin/security\n" })) }), "security")
    t.eq(Credentials.keychain({ os = "Linux", popen = (fake_popen()) }), nil)
    local read = fake_popen({ ["secret-tool lookup"] = KEY .. "\n" })
    t.eq(Credentials.keychain({ kind = "secret-tool", popen = read }).get("key:x"), KEY, "the trailing newline is not part of the key")
  end)

  t.test("the file fallback works, is flagged with a warning, and holds only what it was given", function()
    local disk = {}
    local backend = Credentials.file({ path = "/save/llm/credentials.json",
      read = function(path) return disk[path] end, write = function(path, text) disk[path] = text return true end })
    local credentials = Credentials.new({ backends = { backend } })
    local ok, where = credentials:set("key:lan", KEY)
    t.eq(ok, true); t.eq(where, "file")
    t.eq(credentials:get("key:lan"), KEY)
    t.contains(credentials:describe("key:lan").warning, "plain file")
    local name, warning = credentials:storage()
    t.eq(name, "file"); t.ok(warning)
    credentials:delete("key:lan")
    t.eq(disk["/save/llm/credentials.json"], "{}")
  end)

  t.test("a provider config refuses anything that looks like a key", function()
    local providers = Providers.new()
    for _, bad in ipairs({
      { id = "a", dialect = "openai", base_url = "http://h/v1", api_key = KEY },
      { id = "b", dialect = "openai", base_url = "http://h/v1", key_ref = KEY },
      { id = "c", dialect = "openai", base_url = "http://h/v1", headers = { Authorization = "Bearer " .. KEY } },
    }) do
      local config, errors = providers:add(bad)
      t.eq(config, nil, bad.id)
      t.ok(#errors > 0)
    end
    providers:add({ id = "ok", dialect = "openai", base_url = "http://h/v1", key_ref = "key:ok" })
    t.eq(json.encode(providers:to_table()):find(KEY, 1, true), nil)
  end)

  t.test("a request carries the key in one header and nowhere else; errors and events are redacted", function()
    local credentials = Credentials.new({ backends = { Credentials.memory({ ["key:remote"] = KEY }) } })
    local provider = { id = "remote", dialect = "openai", base_url = "https://example.invalid/v1", model = "m", key_ref = "key:remote" }
    local fake = Transport.fake({ { status = 401, body = '{"error":{"message":"Incorrect API key provided: ' .. KEY .. '"}}' } })
    local events = {}
    local client = Client.new({ provider = provider, credentials = credentials, transport = fake, retries = 0,
      on_event = function(name, fields) events[#events + 1] = json.encode({ name = name, fields = fields }) end })
    local handle = client:chat({ messages = { Message.user("hi") } })
    client:update()
    t.eq(handle.ok, false)
    t.eq(handle.error.message:find(KEY, 1, true), nil, "the provider echoed the key; the error must not")
    t.contains(handle.error.message, "[redacted]")
    local request = fake.requests[1]
    t.eq(request.headers.Authorization, "Bearer " .. KEY)
    t.eq(request.url:find(KEY, 1, true), nil)
    t.eq(request.body:find(KEY, 1, true), nil)
    t.eq(table.concat(events, "\n"):find(KEY, 1, true), nil, "log events carry no key")
    local curl = Transport.curl_command("/tmp/a.cfg", "/tmp/a.err")
    t.eq(curl:find(KEY, 1, true), nil)
    t.contains(Transport.curl_config(request, "/tmp/a.body"), KEY, "the key is in the private config file, which is where it belongs")
  end)

  t.test("curl's temporary files live in a fresh private directory with an unguessable name", function()
    if package.config:sub(1, 1) == "\\" or not io.popen then t.skip("POSIX only") end
    local path_a, cleanup_a = Transport.temp_files()
    local path_b, cleanup_b = Transport.temp_files()
    t.ok(path_a, cleanup_a)
    local cfg = path_a("request.cfg")
    local dir = cfg:match("^(.*)/request%.cfg$")
    t.ok(dir and dir:match("ai%-wright%-llm%.%w+$"), "the directory has a random suffix: " .. tostring(dir))
    t.ok(dir ~= path_b("request.cfg"):match("^(.*)/"), "two requests never share a directory")
    local pipe = io.popen("ls -ld '" .. dir .. "'")
    local listing = pipe:read("*l") or ""
    pipe:close()
    t.eq(listing:sub(1, 10), "drwx------", "only this user can enter it")
    t.ok(Transport.write_private(cfg, "header = \"Authorization: Bearer x\"\n"))
    cleanup_a()
    cleanup_b()
    t.eq(io.open(cfg, "rb"), nil, "the file is gone")
    pipe = io.popen("ls -d '" .. dir .. "' 2>/dev/null")
    t.eq(pipe:read("*l"), nil, "and so is the directory")
    pipe:close()
  end)
end
