-- Shared test fixtures: the example workflow types, a sample workflow, and an edit setup.
local Fs = require("modules.core.fs")
local Commands = require("modules.core.commands")
local History = require("modules.core.history")
local Types = require("modules.nodegraph.types")
local Build = require("modules.nodegraph.build")
local Edits = require("modules.nodegraph.edits")

local Fixture = {}

Fixture.dir = "modules/nodegraph/examples/workflow"

--- The filesystem the example types are read from: LÖVE's, or plain io outside LÖVE.
function Fixture.fs()
  if love and love.filesystem and love.filesystem.getInfo then return Fs.love() end
  local names = {
    "kinds/flow", "kinds/text", "kinds/number", "kinds/rows",
    "types/schedule", "types/webhook", "types/http_get", "types/parse_json", "types/filter",
    "types/count", "types/merge", "types/branch", "types/wait_all", "types/save_table",
    "types/notify", "types/log",
  }
  local files = {}
  for _, name in ipairs(names) do
    local path = Fixture.dir .. "/" .. name .. ".lua"
    local handle = assert(io.open(path, "rb"))
    files[path] = handle:read("*a")
    handle:close()
  end
  return Fs.memory(files)
end

--- The example workflow types, loaded from their data files. Acyclic.
function Fixture.types(opts)
  local types = Types.new({ acyclic = not (opts and opts.cyclic) })
  local fs = Fixture.fs()
  local _, kind_errors = types:load_kinds(Fixture.dir .. "/kinds", fs)
  local _, type_errors = types:load_dir(Fixture.dir .. "/types", fs)
  assert(#kind_errors == 0 and #type_errors == 0, "example types failed to load")
  return types
end

--- A price-watch workflow of eleven nodes, as an agent would describe it.
function Fixture.workflow_spec(types)
  return {
    types = types,
    nodes = {
      { id = "hourly", type = "schedule", title = "Every hour", params = { every = 3600 } },
      { id = "fetch", type = "http_get", title = "Fetch prices", params = { url = "https://example.com/prices.json" } },
      { id = "parse", type = "parse_json" },
      { id = "hook", type = "webhook", title = "Manual run" },
      { id = "fetch2", type = "http_get", title = "Fetch stock", params = { url = "https://example.com/stock.json" } },
      { id = "parse2", type = "parse_json", title = "Parse stock" },
      { id = "merge", type = "merge" },
      { id = "cheap", type = "filter", title = "Cheap items", params = { where = "price < 5" } },
      { id = "count", type = "count" },
      { id = "branch", type = "branch", title = "Enough deals?", params = { above = 3 } },
      { id = "save", type = "save_table", params = { table = "deals" } },
      { id = "notify", type = "notify", title = "Tell me", params = { channel = "chat" } },
    },
    wires = {
      "hourly -> fetch", "fetch.body -> parse.text", "hook -> fetch2", "fetch2.body -> parse2.text",
      "parse.rows -> merge.a", "parse2.rows -> merge.b", "merge -> cheap", "cheap.kept -> count",
      "count.n -> branch.value", "fetch.done -> branch.go", "branch.yes -> notify.go",
      "cheap.kept -> save.rows", "fetch.done -> save.go", "count.n -> notify.message",
    },
  }
end

--- The sample workflow, built and laid out.
function Fixture.workflow(types)
  local graph, problems = Build.build(Fixture.workflow_spec(types or Fixture.types()))
  assert(not problems, problems and problems[1].message)
  return graph
end

--- commands + history + the graph commands over program.graph. Returns program, commands, history.
function Fixture.editing(graph, types)
  local program = { graph = graph }
  local tick = 0
  local commands = Commands.new({ state = program, clock = function() return tick end })
  local history = History.new({ commands = commands, clock = function() return tick end })
  Edits.install({ commands = commands, history = history, types = types,
    graph = function(state) return state.graph end })
  program.advance = function(seconds) tick = tick + seconds end
  return program, commands, history
end

return Fixture
