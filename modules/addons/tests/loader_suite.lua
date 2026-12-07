-- The loader: finding add-ons in folders (first root wins), their manifests, the host check, listing by label,
-- and that every load compiles what is on disk now. Files are a table, passed in.
local Loader = require("modules.addons.loader")

local function files(tree)
  local fs = { tree = tree }
  function fs.read(path) return tree[path] end
  function fs.list(root)
    local names, seen = {}, {}
    for path in pairs(tree) do
      local name = path:match("^" .. root:gsub("%p", "%%%0") .. "/([^/]+)/")
      if name and not seen[name] then seen[name] = true; names[#names + 1] = name end
    end
    return names
  end
  return fs
end

local PROGRAM = 'return { title = "T", new = function(ctx) return { v = %d } end }'

local function manifest(name, extra)
  return '{"name": "' .. name .. '", "version": "1.0.0", "description": "d"' .. (extra or "") .. '}'
end

return function(t)
  t.test("load compiles the entry; the chunk returns the add-on", function()
    local fs = files({ ["programs/hello/manifest.json"] = manifest("hello"), ["programs/hello/program.lua"] = PROGRAM:format(1) })
    local loader = Loader.new({ roots = { "programs" }, read = fs.read })
    local source = assert(loader:load("hello"))
    t.eq(source.version, "1.0.0"); t.eq(source.path, "programs/hello/program.lua"); t.eq(source.module_name, "programs.hello.program")
    t.eq(source.chunk().new({}).v, 1)
  end)

  t.test("every load reads the file again: the new version is what runs", function()
    local fs = files({ ["programs/hello/program.lua"] = PROGRAM:format(1) })
    local loader = Loader.new({ roots = { "programs" }, read = fs.read })
    t.eq(loader:load("hello").chunk().new({}).v, 1)
    fs.tree["programs/hello/program.lua"] = PROGRAM:format(2)
    t.eq(loader:load("hello").chunk().new({}).v, 2)
  end)

  t.test("the entry the manifest names; the first root that has the add-on wins", function()
    local fs = files({
      ["programs/k/manifest.json"] = manifest("k", ', "entry": "src/main.lua"'), ["programs/k/src/main.lua"] = PROGRAM:format(7),
      ["examples/k/program.lua"] = PROGRAM:format(8),
    })
    local loader = Loader.new({ roots = { "programs", "examples" }, read = fs.read })
    t.eq(loader:load("k").chunk().new({}).v, 7)
    t.eq(Loader.new({ roots = { "examples", "programs" }, read = fs.read }):load("k").chunk().new({}).v, 8)
  end)

  t.test("without a manifest: version 0.0.0, unless one is required", function()
    local fs = files({ ["programs/bare/program.lua"] = PROGRAM:format(1) })
    t.eq(Loader.new({ roots = { "programs" }, read = fs.read }):load("bare").version, "0.0.0")
    local source, err = Loader.new({ roots = { "programs" }, read = fs.read, manifest = "required" }):load("bare")
    t.eq(source, nil); t.contains(err, "has no manifest.json")
  end)

  t.test("refusals say why: a bad name, nothing there, a bad manifest, a syntax error, the host", function()
    local fs = files({
      ["programs/bad/manifest.json"] = '{"name": "bad"}', ["programs/bad/program.lua"] = PROGRAM:format(1),
      ["programs/odd/manifest.json"] = manifest("other"), ["programs/odd/program.lua"] = PROGRAM:format(1),
      ["programs/junk/manifest.json"] = "{not json", ["programs/junk/program.lua"] = PROGRAM:format(1),
      ["programs/syntax/program.lua"] = "return {",
      ["programs/new/manifest.json"] = manifest("new", ', "requires": {"ai_wright": ">=2.0"}'), ["programs/new/program.lua"] = PROGRAM:format(1),
      ["programs/nofile/manifest.json"] = manifest("nofile"),
    })
    local loader = Loader.new({ roots = { "programs" }, read = fs.read, host = { version = "1.0.0" } })
    local function why(name) return select(2, loader:load(name)) end
    t.contains(why("../x"), "not an add-on name")
    t.contains(why("missing"), "there is no add-on called missing")
    t.contains(why("bad"), "version is missing")
    t.contains(why("odd"), "is not the folder's")
    t.contains(why("junk"), "is not JSON")
    t.contains(why("syntax"), "programs/syntax/program.lua")
    t.contains(why("new"), "needs ai-wright add-on API >=2.0, this is 1.0.0")
    t.contains(why("nofile"), "programs/nofile/program.lua is missing")
  end)

  t.test("list: sorted, filtered by label and kind, the broken ones shown when unfiltered", function()
    local fs = files({
      ["programs/b/manifest.json"] = manifest("b", ', "labels": ["room1", "lights"], "kind": "launcher"'),
      ["programs/b/program.lua"] = PROGRAM:format(1),
      ["programs/a/manifest.json"] = manifest("a", ', "labels": ["camera"], "kind": "launcher"'),
      ["programs/a/program.lua"] = PROGRAM:format(1),
      ["programs/z/manifest.json"] = '{"name": "z"}', ["programs/z/program.lua"] = PROGRAM:format(1),
      ["examples/a/program.lua"] = PROGRAM:format(1), ["examples/hello/program.lua"] = PROGRAM:format(1),
    })
    local loader = Loader.new({ roots = { "programs", "examples" }, read = fs.read, list = fs.list })
    local all = loader:list()
    t.eq(#all, 4); t.eq(all[1].name, "a"); t.eq(all[1].root, "programs", "the first root wins in the list too")
    t.eq(all[4].name, "z"); t.eq(all[4].ok, false); t.contains(all[4].problems[1], "version is missing")
    local room1 = loader:list({ labels = { "room1" } })
    t.eq(#room1, 1); t.eq(room1[1].name, "b"); t.eq(room1[1].labels[2], "lights")
    t.eq(#loader:list({ kind = "launcher" }), 2)
  end)

  t.test("list marks what this host cannot run", function()
    local fs = files({ ["programs/n/manifest.json"] = manifest("n", ', "kind": "process"'), ["programs/n/program.lua"] = PROGRAM:format(1) })
    local rows = Loader.new({ roots = { "programs" }, read = fs.read, list = fs.list,
                              host = { kinds = { "launcher" } } }):list()
    t.eq(rows[1].ok, false); t.contains(rows[1].problems[1], "does not run kind")
  end)

  t.test("has_module: whether require succeeds", function()
    t.eq(Loader.has_module("modules.addons.format"), true)
    t.eq(Loader.has_module("modules.addons.nothing_here"), false)
  end)
end
