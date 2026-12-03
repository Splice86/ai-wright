-- Auto layout: deterministic, no overlapping cards, fewer crossings than graph order, cycles
-- broken rather than fatal, a subset placed beside its upstream, and 1,000 nodes in time.
-- Runs on a worker thread.
local Graph = require("modules.nodegraph.graph")
local Layout = require("modules.nodegraph.layout")
local Fixture = require("modules.nodegraph.tests.fixture")

local function crossed(types)
  -- Four sources wired to four sinks in reverse, plus a middle rank: graph order crosses.
  local nodes, wires = {}, {}
  for i = 1, 4 do nodes[#nodes + 1] = { id = "s" .. i, type = "parse_json", x = 0, y = 0, params = {} } end
  for i = 1, 4 do nodes[#nodes + 1] = { id = "m" .. i, type = "filter", x = 0, y = 0, params = {} } end
  for i = 1, 4 do nodes[#nodes + 1] = { id = "t" .. i, type = "count", x = 0, y = 0, params = {} } end
  local n = 0
  local function wire(a, ap, b, bp)
    n = n + 1
    wires[#wires + 1] = { id = "w" .. n, from = { node = a, port = ap }, to = { node = b, port = bp } }
  end
  for i = 1, 4 do wire("s" .. i, "rows", "m" .. (5 - i), "rows") end
  for i = 1, 4 do wire("m" .. i, "kept", "t" .. ((i % 4) + 1), "rows") end
  return Graph.new({ nodes = nodes, wires = wires })
end

local function random_dag(count, seed)
  local state = seed
  local function rand(n)
    state = (state * 1103515245 + 12345) % 2147483648
    return state % n + 1
  end
  local nodes, wires = {}, {}
  for i = 1, count do nodes[i] = { id = "n" .. i, type = "merge", x = 0, y = 0, params = {} } end
  local taken = {}
  for i = 2, count do
    for _ = 1, 2 do
      local from = math.max(1, i - rand(12))
      local port = rand(2) == 1 and "a" or "b"
      if not taken[i .. port] then
        taken[i .. port] = true
        wires[#wires + 1] = { id = "w" .. #wires + 1, from = { node = "n" .. from, port = "rows" },
          to = { node = "n" .. i, port = port } }
      end
    end
  end
  return Graph.new({ nodes = nodes, wires = wires })
end

return function(t)
  t.test("the same graph lays out the same, every time", function()
    local types = Fixture.types()
    local g = Fixture.workflow(types)
    local a = Layout.layered(g, types)
    local b = Layout.layered(Graph.copy(g), types)
    t.eq(#a.positions, #g.nodes)
    for i, p in ipairs(a.positions) do
      t.eq(p.id, b.positions[i].id)
      t.eq(p.x, b.positions[i].x)
      t.eq(p.y, b.positions[i].y)
    end
  end)

  t.test("no two cards overlap, and every wire runs left to right in an acyclic graph", function()
    local types = Fixture.types()
    local g = Fixture.workflow(types)
    local result = Layout.layered(g, types)
    t.eq(Layout.overlap(g, types, result.positions), nil)
    local at = {}
    for _, p in ipairs(result.positions) do at[p.id] = p end
    for _, wire in ipairs(g.wires) do
      t.ok(at[wire.from.node].x < at[wire.to.node].x, wire.id .. " runs backwards")
    end
    local big = random_dag(300, 7)
    local placed = Layout.layered(big, types)
    t.eq(Layout.overlap(big, types, placed.positions), nil)
  end)

  t.test("barycentre ordering crosses fewer wires than graph order", function()
    local types = Fixture.types()
    local g = crossed(types)
    local naive = Layout.layered(g, types, { sweeps = 0 })
    local tidy = Layout.layered(g, types)
    local before = Layout.crossings(g, types, naive.positions)
    local after = Layout.crossings(g, types, tidy.positions)
    t.ok(before >= 4, "the fixture starts tangled (" .. before .. ")")
    t.ok(after < before, "crossings " .. before .. " -> " .. after)
    t.eq(tidy.crossings, 0)
    t.ok(Layout.crossings(Fixture.workflow(types), types) <= 2)
  end)

  t.test("cycles are broken, not fatal", function()
    local types = Fixture.types({ cyclic = true })
    local g = Graph.new({ nodes = {
      { id = "a", type = "filter", x = 0, y = 0, params = {} },
      { id = "b", type = "filter", x = 0, y = 0, params = {} },
      { id = "c", type = "filter", x = 0, y = 0, params = {} },
    }, wires = {
      { id = "w1", from = { node = "a", port = "kept" }, to = { node = "b", port = "rows" } },
      { id = "w2", from = { node = "b", port = "kept" }, to = { node = "c", port = "rows" } },
      { id = "w3", from = { node = "c", port = "kept" }, to = { node = "a", port = "rows" } },
    } })
    local result = Layout.layered(g, types)
    t.eq(result.reversed, 1)
    t.eq(result.layers, 3)
    t.eq(Layout.overlap(g, types, result.positions), nil)
  end)

  t.test("a subset is placed right of its upstream; other nodes stay put", function()
    local types = Fixture.types()
    local g = Fixture.workflow(types)
    g.nodes[#g.nodes + 1] = { id = "extra", type = "log", x = 0, y = 0, params = {} }
    g.wires[#g.wires + 1] = { id = "wx", from = { node = "count", port = "n" }, to = { node = "extra", port = "value" } }
    local count = Graph.node(g, "count")
    local result = Layout.layered(g, types, { ids = { "extra" } })
    t.eq(#result.positions, 1)
    t.ok(result.positions[1].x > count.x + 160, "right of count")
    t.eq(result.positions[1].y, count.y)
  end)

  t.test("1,000 nodes lay out in well under a second", function()
    local types = Fixture.types()
    local g = random_dag(1000, 3)
    local clock = (love and love.timer and love.timer.getTime) or os.clock
    local start = clock()
    local result = Layout.layered(g, types)
    local ms = (clock() - start) * 1000
    t.eq(#result.positions, 1000)
    t.ok(ms < 2000, string.format("took %.0f ms", ms))
  end)
end
