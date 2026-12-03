# Node graphs: workflows and designs as data

`modules/nodegraph` shows a graph of boxes and wires on screen and lets a person or an agent
build and edit it: a workflow (fetch, parse, filter, notify), a pipeline, a dialogue tree, a
dependency map. It is optional and separate from `modules/core`. A program or tool that wants it
copies `modules/nodegraph` beside `core`; one that does not carries nothing.

It is an **editor and a data model**. It does not run graphs: there is no evaluator. What a
node *does* when a graph runs is a separate decision (which nodes, in what order, on which
thread, with what errors) and belongs in a separate module.
`Graph.topo_order` gives the order such a module would start from.

| piece | kind | what |
|---|---|---|
| `Types` | pure | node types and port kinds, loaded from data files |
| `Graph` | pure | the model, validation, queries, topological order, JSON, migration, diff |
| `Edits` | pure | every change as a validated command, undoable through `modules.core.history` |
| `Layout` | pure | layered auto layout |
| `Build` | pure | build a graph from a short description; describe one as text |
| `View` | ui | the editor widget, and its pan / zoom / fit / select API |

## The data

A graph is a plain table that encodes to JSON as it is:

```lua
{
  version = 1, next_id = 15,
  nodes = {
    { id = "fetch", type = "http_get", x = 240, y = 48, title = "Fetch prices",
      params = { url = "https://example.com/prices.json" } },
    ...
  },
  wires = {
    { id = "w2", from = { node = "fetch", port = "body" }, to = { node = "parse", port = "text" } },
    ...
  },
}
```

- `x, y` is the top-left of the node's card, in world units. `title` is optional (the type's
  title is shown). `params` holds values only; what they mean is in the type.
- Nodes and wires are arrays, so the order is stable and two saves of the same graph are the
  same bytes (`Graph.serialize` sorts keys).
- `version` is the format. `Graph.deserialize(text, { migrations = { [0] = fn } })` brings an
  old file up to date, one step per version; a file from a newer version is refused.
- `Graph.diff(a, b)` is a sorted, line-per-change text: `+ node`, `- wire`, `~ node x: title
  nil -> "Get"`, `~ node x: moved 0,0 -> 10,0`. Wires compare by their ends. Use it in a test,
  a review, or to tell the human what an agent changed.

## Node types are data files

No node type is named in code. A set of types is two folders:

```text
modules/program/content/node_types/   http_get.lua  parse_json.lua  notify.lua  ...
modules/program/content/port_kinds/   flow.lua  text.lua  number.lua  rows.lua
```

```lua
-- node_types/http_get.lua
return {
  title = "HTTP get", category = "Data", color = { 0.27, 0.42, 0.66 },
  inputs = { { name = "go", kind = "flow" } },
  outputs = { { name = "done", kind = "flow" }, { name = "body", kind = "text" } },
  params = { { name = "url", type = "string", default = "" } },
}

-- port_kinds/text.lua
return { label = "Text", color = { 0.49, 0.70, 0.94 }, accepts = { "number" } }
```

- A port is `{ name, kind, multi?, label? }`. An input takes one wire unless `multi = true`;
  an output feeds any number.
- A param is `{ name, type = "string"|"number"|"boolean"|"choice", default?, choices?, min?,
  max?, label? }`. A choice defaults to its first choice.
- `width` (world units) and `color` (the header) are optional. The card's height follows the
  ports and params: `types:size(id)`.
- A port kind's `accepts` lists the kinds that may also plug into it (text accepts number).
  The kind `any` is built in and plugs into everything.
- `Types.new({ acyclic = true })` refuses wires that would close a cycle, and `validate`
  reports one.

```lua
local Types = require("modules.nodegraph.types")
local fs = require("modules.core.fs").love()
local types = Types.new({ acyclic = true })
types:load_kinds("modules/program/content/port_kinds", fs)
local count, errors = types:load_dir("modules/program/content/node_types", fs)
```

A bad file (a typo in a field, a function, two ports with one name, a default of the wrong
type) is reported with its id and field, and the rest still load. `modules/nodegraph/examples/workflow`
is a working set of twelve types and four kinds.

## Editing: commands

Every change goes through a command on a `modules.core.commands` instance, so a person's drag,
a test and an agent's edit are one path, recorded and replayable. With a history, each is one
undo step.

```lua
local Commands = require("modules.core.commands")
local History = require("modules.core.history")
local NodeGraph = require("modules.nodegraph")

local commands = Commands.new({ state = program })
local history = History.new({ commands = commands })
NodeGraph.install({ commands = commands, history = history, types = types,
  graph = function(state) return state.graph end })     -- or graph = program.graph

local id = commands:dispatch("nodegraph.add_node", { type = "notify", x = 900, y = 40 })
commands:dispatch("nodegraph.connect", { from = { node = "count", port = "n" },
                                         to = { node = id, port = "message" } })
history:undo()
```

| command | payload | result |
|---|---|---|
| `add_node` | `type, x, y, id?, title?, params?` | the node's id |
| `remove_node` | `id` or `ids` (their wires go too) | true |
| `move_nodes` | `ids, dx, dy` or `positions = { {id, x, y} }`; `merge?` | true |
| `connect` | `from = {node, port}, to = {node, port}, id?, replace?` | the wire's id |
| `disconnect` | `id` or `ids` | true |
| `set_param` | `node, name, value` | true |
| `rename` | `node, title` (`""` returns to the type's title) | true |
| `tidy` | `ids?, origin?` (auto layout, as one move) | `{ crossings, layers }` |
| `patch` | `remove_wires, remove_nodes, add_nodes, add_wires, set` | true |

- `connect` refuses an unknown node or port, an input used as an output, a kind mismatch, a
  wire that already exists, a taken single input (unless `replace`, which swaps the old wire
  out in the same step) and, for acyclic types, a cycle. The reason is the second return.
- An id left out is made (`notify3`, `w4`) and written into the payload, so redo and replay
  make the same id. Ids are never reused: undo does not wind the counter back.
- `move_nodes` with the same `merge` key, within the history's merge window, is one step;
  `set_param` merges per node and param, so a slider drag is one step.
- A compound edit is a group: `history:begin_group("Insert a log") ... history:end_group()`.
- `patch` is what every other command is undone by. An agent may dispatch it for a bulk change,
  and it is undoable too.

## Auto layout

```lua
local result = NodeGraph.Layout.layered(graph, types)                 -- every node
local result = NodeGraph.Layout.layered(graph, types, { ids = { "new1", "new2" } })
commands:dispatch("nodegraph.tidy", {})                               -- the same, as an edit
```

Left to right, in layers (Sugiyama style): back edges are reversed so a cycle does not stop it;
each node is ranked by its longest path from a source; a wire that spans ranks gets a dummy
point in each; the order within a rank comes from barycentre sweeps that keep the order with
the fewest crossings; y follows the neighbours and is pushed apart so cards never overlap. The
same graph gives the same positions every time. With `ids`, only those nodes move, placed right
of their upstream nodes (other nodes are not avoided). `Layout.crossings` and `Layout.overlap`
measure a layout.

Wires are drawn as single curves, so a wire that spans several layers can pass behind cards
between them.

## The editor

```lua
program.view = program.view or NodeGraph.new_state()        -- program state: survives a reload

-- in the frame
NodeGraph.view(ui, { id = "ng", rect = r, graph = program.graph, types = types,
                     commands = commands, state = program.view })
```

| a person does | it becomes |
|---|---|
| drag a node | `move_nodes` of the selection, on release |
| click, shift-click a node | select it; add it to or take it from the selection |
| drag on empty canvas | a marquee: selects what it touches (shift adds) |
| drag a port onto a port | `connect` (either direction); a live wire follows, compatible ports light up, the rest dim |
| click a wire, Delete or Backspace | `disconnect` |
| Delete or Backspace | `remove_node` of the selection |
| right-click the canvas | a menu of node types, grouped by category; `add_node` where it was clicked |
| double-click a title | a field over it; Enter keeps (`rename`), Escape cancels |
| middle-drag, or one finger | pan |
| wheel | zoom at the cursor |
| F | frame every node |

Keys work while the canvas has focus (clicking anything in the editor gives it focus). Undo is
the program's: bind `mod+z` to `history:undo()` as for any other command.

**Zones.** Every node, port and wire in view registers a zone, so a test, the bot or an agent
reads and drives the editor by id, not by pixel:

| zone id | role | label | value |
|---|---|---|---|
| `ng:canvas` | canvas | "Node graph" | `12 nodes, 14 wires, 2 selected, zoom 0.66` |
| `ng:node:fetch` | node | the title | `http_get at 240,48, selected` |
| `ng:port:fetch:body` | port | `Fetch prices.body` | `output text, 1 wire` |
| `ng:wire:w2` | wire | `fetch.body -> parse.text` | `selected` or nil |

```lua
screen.bot:drag("#ng:port:p:rows", "#ng:port:f:rows")    -- connect, through the command
screen.bot:click("#ng:node:merge"); screen.bot:key("delete")
```

A wire's zone is a small target at its middle; a click near the curve on the canvas also
selects it. Port targets are at least 24 pixels wide and a row tall, for a finger. Nodes off
screen register nothing: read the whole graph with `describe`.

**State.** `program.view` is plain data: `view = { x, y, zoom }` (the world point at the centre),
`selection = { nodes = { [id] = true }, wire }`, and the gesture or rename in progress. Hover
and the marquee's press live in `ui:state`.

**Driving the view from anything.** The same calls the widget uses for the wheel and the
middle button are public, so a gesture module, a test or an agent can move the view:

```lua
NodeGraph.pan(program.view, dx, dy)                  -- screen pixels; content follows
NodeGraph.zoom_at(program.view, sx, sy, factor)      -- keep screen point sx, sy still; clamped
NodeGraph.fit(program.view, graph, types, rect)      -- frame every node (or ids)
NodeGraph.View.select(program.view, { "a", "b" })    -- and View.selected(program.view, graph)
NodeGraph.View.to_world(program.view, sx, sy)
```

A two-finger pinch is, per frame: `zoom_at(state, focal_x, focal_y, scale_this_frame)` then
`pan(state, focal_dx, focal_dy)`. The zoom range is `View.min_zoom` to `View.max_zoom`
(0.1 to 3), or `state.min_zoom` / `state.max_zoom`.

**Touch.** The canvas is a `pannable`, `zoomable` zone (`docs/TOUCH.md`): one finger dragged
on empty canvas pans the view and a quick lift lets it coast; two fingers pan by their centre
and pinch-zoom about it; a tap selects. A finger on a card moves it, and a finger dragged from
a port draws a wire, as the mouse does. The mouse keeps its marquee (left-drag on empty canvas)
and middle-drag pan.

## For an agent: build and describe

An agent writes what it wants; `build` makes it a validated, laid-out graph:

```lua
local graph, problems = NodeGraph.build({
  types = types,
  nodes = {
    { id = "hourly", type = "schedule", title = "Every hour", params = { every = 3600 } },
    { id = "fetch",  type = "http_get", params = { url = "https://example.com/prices.json" } },
    { id = "parse",  type = "parse_json" },
    { id = "notify", type = "notify", params = { channel = "chat" } },
  },
  wires = { "hourly -> fetch", "fetch.body -> parse.text", "fetch.done -> notify.go" },
})
```

- A wire is `"node.port -> node.port"`. A port may be left out (`"hourly -> fetch"`): the first
  output with a compatible free input on the other node is used, a same-kind input before one
  that merely accepts it.
- Nodes without `x, y` are placed by the layout; given positions are kept.
- `problems` is nil when the graph is sound. Otherwise it lists each problem (`unknown_type`,
  `bad_wire`, `kind_mismatch`, ...) and the graph holds everything that could be added.
- To put a built graph in a running editor, assign it (`program.graph = graph`), or add it as one
  undoable edit with `nodegraph.patch { add_nodes = graph.nodes, add_wires = graph.wires }`.

`describe` is the graph as text for the agent's context, one line per node in dependency order:

```text
12 nodes, 14 wires
1. hourly [schedule] "Every hour" | {every=3600} | out: tick->fetch.go
2. fetch [http_get] "Fetch prices" | {url="https://example.com/prices.json"} | in: go<-hourly.tick | out: body->parse.text, done->branch.go, done->save.go
...
12. notify [notify] "Tell me" | {channel="chat"} | in: go<-branch.yes, message<-count.n
```

Problems, if any, follow under `problems:`. `describe(graph, types, { positions = true })` adds
each node's position.

## Performance

Only cards and wires in view are drawn and registered, so the cost of a frame follows what is on
screen: a few milliseconds of CPU or less even for a graph of 1,000 nodes. Below zoom 0.4 cards
are drawn without text. The per-frame cost that grows with the whole graph is the geometry pass
over every node (arithmetic only). Laying out 1,000 nodes takes tens of milliseconds: run it on a
command, not every frame.

## Tests

`modules/nodegraph/tests/`: `graph_suite` (types, validation, queries, JSON, migration, diff),
`edits_suite` (refusals, undo/redo, groups, merges), `layout_suite` (determinism, overlaps,
crossings, cycles, subsets, 1,000 nodes), `build_suite` (build, describe, entry point),
`view_suite` (zones, drag-connect, marquee, delete, move, rename, add menu, pan/zoom/fit,
touch pan, culling, press-everything). All run on worker threads under `love . --test`.
