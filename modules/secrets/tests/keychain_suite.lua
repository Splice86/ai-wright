-- The keychain backend through a fake command runner: the value goes in on standard input
-- and never on a command line, the platform is detected, and the store lists names from its
-- own index because a keychain cannot be listed without printing values.
local Backends = require("modules.secrets.backends")
local Store = require("modules.secrets.store")
local Private = require("modules.secrets.private")

local SECRET = "p@ss:w/rd%'\"$(touch /tmp/x)`id`\\"

--- An `io.popen` that runs nothing. It records each command and what was written to it and,
--- for secret-tool, keeps what was stored so lookups answer like the real tool.
local function fake_popen(opts)
  opts = opts or {}
  local calls, vault = {}, {}
  local function popen(command, mode)
    local call = { command = command, mode = mode or "r", written = {} }
    calls[#calls + 1] = call
    local account = command:match("account '([^']*)'")
    local pipe = {}
    function pipe:write(text) call.written[#call.written + 1] = text return true end
    function pipe:read()
      if opts.which and command:find("command -v", 1, true) then return opts.which end
      if command:find("secret-tool lookup", 1, true) then return vault[account] and (vault[account] .. "\n") or "" end
      return ""
    end
    function pipe:close()
      if command:find("secret-tool store", 1, true) and not opts.forgetful then vault[account] = table.concat(call.written) end
      if command:find("secret-tool clear", 1, true) then vault[account] = nil end
      return true
    end
    return pipe
  end
  return popen, calls, vault
end

local function posix() return package.config:sub(1, 1) == "/" and io.popen ~= nil end

return function(t)
  t.test("every keychain tool gets the value on standard input, never on the command line", function()
    for _, case in ipairs({ { kind = "secret-tool" }, { kind = "security" }, { kind = "dpapi", dir = "C:\\Users\\me" } }) do
      local popen, calls = fake_popen()
      local backend = Backends.keychain({ kind = case.kind, popen = popen, dir = case.dir, service = "my program" })
      t.eq(backend.set("camera/front-door", SECRET), true, case.kind)
      backend.get("camera/front-door"); backend.delete("camera/front-door")
      t.eq(#calls, 3)
      for _, call in ipairs(calls) do
        t.eq(call.command:find(SECRET, 1, true), nil, case.kind .. ": the value is in a command line")
        t.eq(call.command:find("p@ss", 1, true), nil, case.kind .. ": part of the value is in a command line")
      end
      t.eq(calls[1].mode, "w")
      t.contains(table.concat(calls[1].written), case.kind == "security" and "p@ss:w/rd%'\\\"$(touch" or SECRET, case.kind)
    end
  end)

  t.test("security's standard input escapes quotes and backslashes in every word", function()
    local popen, calls = fake_popen()
    Backends.keychain({ kind = "security", popen = popen, service = 'a"b' }).set("n", 'x"y\\z')
    t.eq(calls[1].written[1], 'add-generic-password -U -s "a\\"b" -a "n" -w "x\\"y\\\\z"\n')
  end)

  t.test("the keychain is detected per platform, and a machine without one has none", function()
    t.eq(Backends.keychain_kind({ os = "Linux", popen = (fake_popen({ which = "/usr/bin/secret-tool\n" })) }), "secret-tool")
    t.eq(Backends.keychain_kind({ os = "Linux", popen = (fake_popen()) }), nil)
    t.eq(Backends.keychain_kind({ os = "OSX", popen = (fake_popen({ which = "/usr/bin/security\n" })) }), "security")
    t.eq(Backends.keychain({ os = "Linux", popen = (fake_popen()) }), nil)
  end)

  t.test("a store on the keychain: round trip, read-back check, list from an index of names", function()
    local popen, calls, vault = fake_popen({ which = "/usr/bin/secret-tool\n" })
    local root
    if posix() then
      local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/ai-wright-secrets-test.XXXXXXXXXX"')
      root = pipe:read("*l"); pipe:close()
    end
    local store = assert(Store.new({ popen = popen, os = "Linux", dir = root }))
    t.eq(store.where, "keychain"); t.eq(store.warning, nil)
    t.ok(store:set("camera/front-door", SECRET))
    t.ok(store:set("mqtt/home", "broker-secret"))
    t.eq(vault["camera/front-door"], SECRET, "filed under the service with the name as account")
    t.eq(store:get("secret:camera/front-door"), SECRET, "the trailing newline is not part of the value")
    t.eq(table.concat(store:list(), ","), "camera/front-door,mqtt/home")
    t.ok(store:delete("mqtt/home"))
    t.eq(store:has("mqtt/home"), false)
    t.eq(table.concat(store:list(), ","), "camera/front-door")
    for _, call in ipairs(calls) do t.eq(call.command:find(SECRET, 1, true), nil) end
    if root then
      local index = io.open(root .. "/secrets-index.json", "rb")
      local text = index:read("*a"); index:close()
      t.eq(text, '["camera/front-door"]', "the index holds names only")
      local again = assert(Store.new({ popen = popen, os = "Linux", dir = root }))
      t.eq(table.concat(again:list(), ","), "camera/front-door", "the list survives a restart")
      os.execute("rm -rf " .. Private.shell_quote(root))
    end
    local forgetful = assert(Store.new({ popen = (fake_popen({ which = "x", forgetful = true })), os = "Linux" }))
    local ok, why = forgetful:set("a", "value-one")
    t.eq(ok, false); t.contains(why, "did not keep", "a keychain that silently refuses is caught by reading back")
  end)
end
