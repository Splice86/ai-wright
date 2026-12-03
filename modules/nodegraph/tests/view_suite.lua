-- The editor on the headless backend: zones for every node, port and wire; connecting by
-- dragging port to port through the bot; marquee select; delete; move; rename; the add menu;
-- pan, zoom and fit; culling; and the press-everything pass. Runs on a worker thread.
local Testkit = require("modules.core.dev.testkit")
local rect = require("modules.core.rect")
local Graph = require("modules.nodegraph.graph")
local View = require("modules.nodegraph.view")
local Fixture = require("modules.nodegraph.tests.fixture")

local R = rect.new(20, 20, 900, 540)

local function find(screen, id)
  for _, node in ipairs(screen.bot:nodes()) do
    if node.id == id then return node end
  end
  return nil
end

local function count_role(screen, role)
  local n = 0
  for _, node in ipairs(screen.bot:nodes()) do if node.role == role then n = n + 1 end end
  return n
end

-- A screen over `graph` with the edit commands and a view state; `fit` frames it first.
local function editor(graph, types, opts)
  opts = opts or {}
  local program, commands, history = Fixture.editing(graph, types)
  program.types, program.commands, program.history = types, commands, history
  program.view = View.new_state()
  if opts.fit then View.fit(program.view, graph, types, R) end
  if opts.view then for k, v in pairs(opts.view) do program.view.view[k] = v end end
  local screen = Testkit.screen(function(ui, a)
    View.draw(ui, { id = "ng", rect = R, graph = a.graph, types = a.types, commands = a.commands, state = a.view })
  end, { program = program })
  screen.frame(2)
  return screen, program
end

-- Three loose nodes at zoom 1: a parser, a filter and a notifier.
local function loose(types)
  return Graph.new({ next_id = 10, nodes = {
    { id = "p", type = "parse_json", x = 0, y = 0, params = {} },
    { id = "f", type = "filter", x = 300, y = 0, params = { where = "x" } },
    { id = "n", type = "notify", x = 300, y = 200, params = { channel = "chat" } },
  }, wires = {} })
end

local function centre(node) return { x = node.rect.x + node.rect.w / 2, y = node.rect.y + node.rect.h / 2 } end

return function(t)
  t.test("press everything: every node, port, wire and the canvas survive every action", function()
    local types = Fixture.types()
    local screen = editor(Fixture.workflow(types), types, { fit = true })
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.ok(result.controls > 40, "controls: " .. result.controls)
    t.eq(result.unnamed, 0)
  end)

  t.test("every node, port and wire has a zone with role, label and value", function()
    local types = Fixture.types()
    local graph = Fixture.workflow(types)
    local screen = editor(graph, types, { fit = true })
    t.eq(count_role(screen, "node"), #graph.nodes)
    t.eq(count_role(screen, "wire"), #graph.wires)
    local fetch = find(screen, "ng:node:fetch")
    t.eq(fetch.label, "Fetch prices")
    t.contains(fetch.value, "http_get at")
    local port = find(screen, "ng:port:fetch:body")
    t.eq(port.label, "Fetch prices.body")
    t.eq(port.value, "output text, 1 wire")
    local wire = find(screen, "ng:wire:" .. graph.wires[1].id)
    t.eq(wire.label, "hourly.tick -> fetch.go")
    t.contains(find(screen, "ng:canvas").value, "12 nodes, 14 wires")
  end)

  t.test("dragging an output port onto an input connects them through the command", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 1 } })
    screen.bot:drag("#ng:port:p:rows", "#ng:port:f:rows")
    t.eq(#program.graph.wires, 1)
    t.eq(Graph.wire_text(program.graph.wires[1]), "p.rows -> f.rows")
    t.eq(program.commands:last().name, "nodegraph.connect")
    t.ok(find(screen, "ng:wire:" .. program.graph.wires[1].id), "the new wire has a zone")
    -- A mismatch is refused: rows cannot feed a text input.
    screen.bot:drag("#ng:port:f:kept", "#ng:port:n:message")
    t.eq(#program.graph.wires, 1)
    -- Backwards, from an input to an output, works too; and it is undoable.
    screen.bot:drag("#ng:port:n:go", "#ng:port:p:rows")
    t.eq(#program.graph.wires, 1, "rows into flow is refused either way")
    program.history:undo()
    t.eq(#program.graph.wires, 0)
  end)

  t.test("a marquee selects what it touches; shift adds; a click on the canvas clears", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 1 } })
    local p, f = find(screen, "ng:node:p"), find(screen, "ng:node:f")
    local from = { x = p.rect.x - 10, y = p.rect.y - 10 }
    local to = { x = f.rect.x + 20, y = f.rect.y + 20 }
    screen.bot:drag(from, to)
    t.eq(table.concat(View.selected(program.view, program.graph), ","), "p,f")
    local n = find(screen, "ng:node:n")
    screen.bot:drag({ x = n.rect.x - 5, y = n.rect.y + n.rect.h + 5 }, { x = n.rect.x + 10, y = n.rect.y + 10 },
      { mods = { shift = true } })
    t.eq(#View.selected(program.view), 3)
    screen.bot:click_at(R.x + R.w - 10, R.y + R.h - 10, { mods = {} })
    t.eq(#View.selected(program.view), 0)
  end)

  t.test("click selects, shift-click adds, Delete removes the selection; undo brings it back", function()
    local types = Fixture.types()
    local graph = Fixture.workflow(types)
    local screen, program = editor(graph, types, { view = { x = 600, y = 120, zoom = 1 } })
    screen.bot:click("#ng:node:merge")
    t.eq(table.concat(View.selected(program.view), ","), "merge")
    screen.bot:click("#ng:node:cheap", { mods = { shift = true } })
    t.eq(table.concat(View.selected(program.view), ","), "cheap,merge")
    screen.bot:key("delete")
    t.ok(not Graph.node(program.graph, "merge") and not Graph.node(program.graph, "cheap"))
    t.eq(#View.selected(program.view), 0)
    t.eq(find(screen, "ng:node:merge"), nil)
    program.history:undo()
    t.ok(Graph.node(program.graph, "merge"))
  end)

  t.test("click a wire, then Delete removes it", function()
    local types = Fixture.types()
    local graph = Fixture.workflow(types)
    local screen, program = editor(graph, types, { fit = true })
    local id = graph.wires[5].id
    screen.bot:click("#ng:wire:" .. id)
    t.eq(program.view.selection.wire, id)
    t.eq(find(screen, "ng:wire:" .. id).value, "selected")
    screen.bot:key("backspace")
    t.eq(Graph.wire(program.graph, id), nil)
    t.eq(program.commands:last().name, "nodegraph.disconnect")
  end)

  t.test("dragging a node moves the selection on release, as one undo step", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 2 } })
    local node = find(screen, "ng:node:p")
    local at = centre(node)
    screen.bot:drag("#ng:node:p", { x = at.x + 100, y = at.y + 40 })
    local p = Graph.node(program.graph, "p")
    t.eq(p.x, 50)
    t.eq(p.y, 20)
    t.eq(program.history:summary().undo, 1)
    t.eq(program.commands:last().name, "nodegraph.move_nodes")
    program.history:undo()
    t.eq(p.x, 0)
  end)

  t.test("double-click a title to rename it; Enter keeps it, Escape cancels", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 1 } })
    local node = find(screen, "ng:node:f")
    local x, y = node.rect.x + 30, node.rect.y + 8
    screen.bot:click_at(x, y)
    screen.bot:click_at(x, y)
    t.ok(find(screen, "ng:rename"), "a rename field opened")
    screen.bot:action("#ng:rename", "set_value", "Only cheap")
    screen.bot:key("enter")
    t.eq(Graph.node(program.graph, "f").title, "Only cheap")
    t.eq(find(screen, "ng:rename"), nil)
    t.eq(find(screen, "ng:node:f").label, "Only cheap")
    -- Escape cancels.
    screen.bot:click_at(x, y)
    screen.bot:click_at(x, y)
    screen.bot:action("#ng:rename", "set_value", "Never mind")
    screen.bot:key("esc")
    t.eq(find(screen, "ng:rename"), nil)
    t.eq(Graph.node(program.graph, "f").title, "Only cheap")
  end)

  t.test("right-click the canvas: a menu of the types adds one there", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 1 } })
    screen.bot:click_at(R.x + 800, R.y + 480, { button = 2 })
    t.ok(find(screen, "context:ng:canvas:1"), "the menu opened")
    screen.bot:click("label=Log")
    t.eq(#program.graph.nodes, 4)
    local added = program.graph.nodes[4]
    t.eq(added.type, "log")
    local wx, wy = View.to_world(program.view, R.x + 800, R.y + 480)
    t.near(added.x, math.floor(wx), 1)
    t.near(added.y, math.floor(wy), 1)
    t.eq(table.concat(View.selected(program.view), ","), added.id)
  end)

  t.test("pan by middle-drag and by API; the wheel zooms at the cursor; F fits", function()
    local types = Fixture.types()
    local screen, program = editor(Fixture.workflow(types), types, { view = { x = 0, y = 0, zoom = 1 } })
    local v = program.view.view
    screen.bot:drag({ x = 500, y = 300 }, { x = 400, y = 250 }, { button = 3 })
    t.eq(v.x, 100)
    t.eq(v.y, 50)
    View.pan(program.view, 10, 0)
    t.eq(v.x, 90)
    local wx, wy = View.to_world(program.view, 300, 200)
    screen.bot:move(300, 200)
    screen.bot:scroll(2)
    t.ok(v.zoom > 1.3, "zoomed in: " .. v.zoom)
    local ax, ay = View.to_world(program.view, 300, 200)
    t.near(ax, wx, 1e-6)
    t.near(ay, wy, 1e-6)
    View.zoom_at(program.view, 300, 200, 1000)
    t.eq(v.zoom, View.max_zoom, "the zoom is clamped")
    screen.bot:click("#ng:canvas")
    screen.bot:key("f")
    t.ok(v.zoom < 1, "fit zooms out to show all 12 nodes")
    t.eq(count_role(screen, "node"), 12)
  end)

  t.test("a finger dragged on the canvas pans", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 1 } })
    local x, y = R.x + 700, R.y + 450
    screen.ui:queue_event({ type = "touch_down", id = 1, x = x, y = y, touch = true })
    screen.frame(1)
    for step = 1, 4 do
      screen.ui:queue_event({ type = "touch_move", id = 1, x = x - step * 20, y = y, touch = true })
      screen.frame(1)
    end
    t.eq(program.view.view.x, 380, "the view follows the finger's 80 px")
    screen.ui:queue_event({ type = "touch_up", id = 1, x = x - 80, y = y, touch = true })
    screen.frame(2)
    t.ok(program.view.view.x > 380, "a quick lift flings: the view coasts on the same way")
  end)

  t.test("a finger moves a card and draws a wire, as the mouse does", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 300, y = 150, zoom = 1 } })
    local view_x = program.view.view.x
    screen.bot:touch_drag("#ng:port:p:rows", centre(find(screen, "ng:port:f:rows")))
    screen.frame(2)
    t.eq(#program.graph.wires, 1, "a finger from a port to a port connects them")
    t.eq(Graph.wire_text(program.graph.wires[1]), "p.rows -> f.rows")
    local p = Graph.node(program.graph, "p")
    local x0 = p.x
    local at = centre(find(screen, "ng:node:p"))
    screen.bot:touch_drag("#ng:node:p", { x = at.x + 60, y = at.y })
    screen.frame(2)
    t.eq(p.x, x0 + 60, "a finger on a card moves the card")
    t.eq(program.view.view.x, view_x, "and does not pan the view")
  end)

  t.test("two fingers pinch-zoom the canvas about their centre", function()
    local types = Fixture.types()
    local screen, program = editor(loose(types), types, { view = { x = 0, y = 0, zoom = 1 } })
    local cx, cy = R.x + 600, R.y + 400
    local wx, wy = View.to_world(program.view, cx, cy)
    screen.bot:pinch({ x = cx, y = cy }, 100, 200)
    screen.frame(2)
    t.ok(program.view.view.zoom > 1.5, "spreading the fingers zooms in")
    local sx, sy = View.to_screen(program.view, wx, wy)
    t.near(sx, cx, 2, "the point under the fingers stays put")
    t.near(sy, cy, 2)
  end)

  t.test("only what is on screen is drawn and registered: 1,000 nodes", function()
    local types = Fixture.types()
    local nodes, wires = {}, {}
    for i = 1, 1000 do
      nodes[i] = { id = "n" .. i, type = "filter", x = ((i - 1) % 40) * 240, y = math.floor((i - 1) / 40) * 140, params = {} }
      if i > 1 then
        wires[#wires + 1] = { id = "w" .. i, from = { node = "n" .. (i - 1), port = "kept" }, to = { node = "n" .. i, port = "rows" } }
      end
    end
    local graph = Graph.new({ nodes = nodes, wires = wires, next_id = 2000 })
    local screen = editor(graph, types, { view = { x = 450, y = 270, zoom = 1 } })
    local shown = count_role(screen, "node")
    t.ok(shown > 0 and shown < 60, "nodes registered: " .. shown)
    screen.frame(1)
    screen.backend.clear_log()
    screen.frame(1)
    t.ok(#screen.backend.log < 3000, "draw operations: " .. #screen.backend.log)
  end)
end
