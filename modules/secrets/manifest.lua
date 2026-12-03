-- Machine-readable index of modules.secrets, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.secrets.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (files, processes)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "secrets"

Manifest.modules = {
  {
    name = "secrets", path = "modules/secrets/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the pieces, resolve() for a config field that holds a reference, url() for credentials in a URL.",
    entry = "Secrets.Store / Backends / Private / Ref / Value / Url; Secrets.resolve(store, value_or_ref) -> value | nil, why; Secrets.url(url, user, password, store) -> url | nil, why",
    dependencies = { "secrets.ref", "secrets.value", "secrets.url" }, tests = "modules/secrets/tests/refs_suite.lua",
  },
  {
    name = "secrets.ref", path = "modules/secrets/ref.lua", kind = "pure", deterministic = true,
    summary = "The reference a config holds instead of a secret: \"secret:camera/front-door\" or { secret = \"camera/front-door\" }; name validation.",
    entry = "Ref.name(value) -> name | nil; Ref.is(value); Ref.make(name); Ref.valid_name(name); Ref.PREFIX",
    dependencies = { "none" }, tests = "modules/secrets/tests/refs_suite.lua",
  },
  {
    name = "secrets.value", path = "modules/secrets/value.lua", kind = "pure", deterministic = true,
    summary = "A secret wrapped in a table that prints and concatenates as \"<secret>\" and has no fields to serialise.",
    entry = "Value.new(string); value:reveal(); Value.is(x); Value.reveal(x)",
    dependencies = { "none" }, tests = "modules/secrets/tests/refs_suite.lua",
  },
  {
    name = "secrets.url", path = "modules/secrets/url.lua", kind = "pure", deterministic = true,
    summary = "Percent-encode a user name and password (RFC 3986 userinfo) into a URL for an RTSP camera or any URL-only consumer.",
    entry = "Url.with_credentials(url, user, password) -> url | nil, why; Url.encode(text)",
    dependencies = { "none" }, tests = "modules/secrets/tests/refs_suite.lua",
  },
  {
    name = "secrets.store", path = "modules/secrets/store.lua", kind = "adapter", deterministic = false,
    summary = "The shared store: the system keychain when there is one, else a 0600 file in a 0700 directory; get/set/delete/has/list (names only), read-back on set, redact.",
    entry = "Store.new{dir=, service=, backend=nil|\"keychain\"|\"file\"|\"memory\"|table, popen=, os=} -> store | nil, why; get(ref); secret(ref); set(name, value); delete(ref); has(ref); list(); redact(text)",
    dependencies = { "core.json", "secrets.backends", "secrets.private", "secrets.ref", "secrets.value" }, tests = "modules/secrets/tests/store_suite.lua",
  },
  {
    name = "secrets.backends", path = "modules/secrets/backends.lua", kind = "adapter", deterministic = false,
    summary = "Where values live: secret-tool / security / DPAPI with the value on standard input only, a private JSON file that is never overwritten when damaged, memory.",
    entry = "Backends.keychain{kind=, service=, popen=, os=, dir=} -> backend | nil; keychain_kind{os=, popen=}; file{path=, read=, write=}; memory(initial); FILE_WARNING",
    dependencies = { "core.json", "secrets.private", "secret-tool / security / powershell (optional)" }, tests = "modules/secrets/tests/keychain_suite.lua",
  },
  {
    name = "secrets.private", path = "modules/secrets/private.lua", kind = "adapter", deterministic = false,
    summary = "Directories only this user can enter (0700) and files only this user can read (0600), written atomically through standard input and read back.",
    entry = "Private.ensure_dir(dir); Private.write(path, text) -> true | false, why; Private.shell_quote(text); Private.dirname(path)",
    dependencies = { "mkdir, chmod, cat, mv (POSIX)" }, tests = "modules/secrets/tests/store_suite.lua",
  },
}

return Manifest
