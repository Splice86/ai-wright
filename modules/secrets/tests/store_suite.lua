-- The store over a real private file in a run-local temporary directory (never the player's
-- save directory), a memory backend and a fake one.
local json = require("modules.core.json")
local Store = require("modules.secrets.store")
local Private = require("modules.secrets.private")

local PASSWORD = "p@ss:w/rd%'\"$(echo no)`x`"

local function posix() return package.config:sub(1, 1) == "/" and io.popen ~= nil end

local function shell(command)
  local pipe = io.popen(command, "r")
  local text = pipe and pipe:read("*a") or ""
  if pipe then pipe:close() end
  return (text:gsub("%s+$", ""))
end

local function mode(path) return shell("ls -ld " .. Private.shell_quote(path) .. " 2>/dev/null"):sub(1, 10) end

local function read(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

local function temp_dir()
  local dir = shell('mktemp -d "${TMPDIR:-/tmp}/ai-wright-secrets-test.XXXXXXXXXX" 2>/dev/null')
  return dir ~= "" and dir or nil
end

return function(t)
  t.test("the file backend: 0700 directory, 0600 file, round trip, delete, list without values", function()
    if not posix() then return t.skip("POSIX only") end
    local root = assert(temp_dir())
    local dir = root .. "/save/secrets"
    local store = assert(Store.new({ dir = dir, backend = "file" }))
    t.eq(store.where, "file"); t.contains(store.warning, "plain file")
    t.eq(mode(dir), "drwx------", "only this user can enter the directory")
    t.eq(store:has("camera/front-door"), false)
    local ok, where = store:set("camera/front-door", PASSWORD)
    t.eq(ok, true, where); t.eq(where, "file")
    t.ok(store:set("mqtt/home", "broker-secret"))
    t.eq(mode(dir .. "/secrets.json"), "-rw-------", "only this user can read the file")
    t.eq(store:get("camera/front-door"), PASSWORD)
    t.eq(store:get("secret:camera/front-door"), PASSWORD, "a reference works as well as a name")
    t.eq(store:has({ secret = "mqtt/home" }), true)
    local fresh = assert(Store.new({ dir = dir, backend = "file" }))
    t.eq(fresh:get("camera/front-door"), PASSWORD, "it is on disk, not in memory")

    local names = store:list()
    t.eq(table.concat(names, ","), "camera/front-door,mqtt/home")
    t.eq(json.encode(names):find(PASSWORD, 1, true), nil)
    t.eq(json.encode(names):find("broker-secret", 1, true), nil)

    t.ok(store:delete("camera/front-door"))
    t.eq(store:get("camera/front-door"), nil)
    t.eq(table.concat(store:list(), ","), "mqtt/home")
    t.eq((read(dir .. "/secrets.json") or ""):find(PASSWORD, 1, true), nil, "the value is gone from the file")
    t.ok(store:delete("camera/front-door"), "deleting what is not there is fine")
    t.eq(shell("ls -a " .. Private.shell_quote(dir)):find("tmp", 1, true), nil, "no temporary file left behind")
    shell("rm -rf " .. Private.shell_quote(root))
  end)

  t.test("a file with wider permissions is replaced, and an existing directory is made private", function()
    if not posix() then return t.skip("POSIX only") end
    local root = assert(temp_dir())
    local dir = root .. "/open"
    shell("mkdir -m 755 " .. Private.shell_quote(dir) .. " && printf '{}' > " .. Private.shell_quote(dir .. "/secrets.json")
      .. " && chmod 644 " .. Private.shell_quote(dir .. "/secrets.json"))
    t.eq(mode(dir .. "/secrets.json"), "-rw-r--r--")
    local store = assert(Store.new({ dir = dir, backend = "file" }))
    t.eq(mode(dir), "drwx------")
    t.ok(store:set("a", "value-one"))
    t.eq(mode(dir .. "/secrets.json"), "-rw-------", "rewriting a file does not keep its old mode")
    shell("rm -rf " .. Private.shell_quote(root))
  end)

  t.test("a damaged file is never overwritten, and says so", function()
    local disk = { ["/s/secrets.json"] = "{not json" }
    local backend = require("modules.secrets.backends").file({ path = "/s/secrets.json",
      read = function(path) return disk[path] end, write = function(path, text) disk[path] = text return true end })
    local store = assert(Store.new({ backend = backend }))
    local value, why = store:get("a")
    t.eq(value, nil); t.contains(why, "damaged")
    local ok
    ok, why = store:set("a", "value-one")
    t.eq(ok, false); t.contains(why, "damaged")
    t.eq(disk["/s/secrets.json"], "{not json")
  end)

  t.test("set refuses what is not a name or not a value, and checks the backend kept it", function()
    local store = assert(Store.new({ backend = "memory" }))
    t.eq((store:set("secret:a", "x1234")), false, "set takes a name")
    t.eq((store:set("bad name", "x1234")), false)
    t.eq((store:set("a", "")), false)
    t.eq((store:set("a", "two\nlines")), false)
    t.eq((store:get("not a name")), nil)
    local forgetful = { name = "fake", get = function() return nil end, set = function() return true end, delete = function() return true end }
    local ok, why = assert(Store.new({ backend = forgetful })):set("a", "value-one")
    t.eq(ok, false); t.contains(why, "did not keep")
    local leaky = { name = "fake", get = function() return nil end, delete = function() return true end,
      set = function(_, value) return false, "refused " .. value end }
    ok, why = assert(Store.new({ backend = leaky })):set("a", "value-one")
    t.eq(ok, false); t.eq(why:find("value-one", 1, true), nil, "an error never repeats the value"); t.contains(why, "[redacted]")
  end)

  t.test("redact and the Value form keep a secret out of text", function()
    local store = assert(Store.new({ backend = "memory" }))
    store:set("web/token", "tok-123456")
    t.eq(store:redact("401 Bearer tok-123456"), "401 Bearer [redacted]")
    local value = store:secret("web/token")
    t.eq(tostring(value), "<secret>"); t.eq(value:reveal(), "tok-123456")
    t.eq((store:secret("web/none")), nil)
  end)

  t.test("asking for a keychain where there is none says so; the default falls back to the file", function()
    local none = function() return { read = function() return "" end, close = function() return true end } end
    local store, why = Store.new({ backend = "keychain", popen = none, os = "Linux" })
    t.eq(store, nil); t.contains(why, "no system keychain")
    if not posix() then return t.skip("POSIX only for the file fallback") end
    local root = assert(temp_dir())
    store = assert(Store.new({ dir = root .. "/s", popen = none, os = "Linux" }))
    t.eq(store.where, "file")
    shell("rm -rf " .. Private.shell_quote(root))
  end)
end
