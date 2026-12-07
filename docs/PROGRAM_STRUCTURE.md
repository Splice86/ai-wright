# How a program is structured

One idea runs through the whole layout: **a thing lives with its own kind, apart from
code that is not specific to it.** A grunt is a data file among the entities. A level is a
data file among the maps. A sound is a file among the sounds. The code that moves units,
draws maps and plays sounds is written once, for all of them, and names none of them.

That is what keeps a program changeable. Adding a unit is adding a file. Changing how units
move is changing one system. Neither touches the other, and an agent asked for one cannot
break the other by accident.

## The layout

```text
my-program/
  main.lua                      bootstrap only: a few lines
  conf.lua                      window settings; reads --test
  PROGRAM_SPEC.md                  the agreed feature set
  assets/                       media only: no Lua, no logic
    images/  sounds/  music/  fonts/  shaders/
  modules/
    core/                       the vendored toolkit: never edited for a program
    program/
      init.lua                  the host adapter: wires the layers, owns no decisions
      content.lua               declares the kinds of content and loads the folders
      content/                  DATA: one definition per file, one folder per kind
        entities/   grunt.lua  archer.lua
        items/      sword.lua
        maps/       level01.lua  (or a Tiled export, level01.json)
        waves/      wave01.lua
        behaviors/  guard.lua   AI as behaviour-tree data
        text/       en.lua  de.lua     every string the player reads
        reactions.lua           fact -> sound, shake, particles
        tuning.lua              global numbers: gravity, tick rate, prices
      rules/                    MECHANICS: pure functions of data (or one rules.lua)
        combat.lua  economy.lua  movement.lua
      systems/                  MECHANICS: what runs each step, in order
        movement.lua  combat.lua  spawning.lua
      commands.lua              the intents the program accepts
      scenes/                   title.lua  play.lua  pause.lua
      ui/                       SCREENS: hud.lua  shop.lua  (ai-wright widgets)
      render/                   DRAWING THE WORLD: map.lua  entities.lua
      tests/                    *_suite.lua, run by `love . --test`
  tools/  .pi/  .agents/  docs/  AGENTS.md  START_HERE.md
```

A small program does not need every folder: `rules.lua`, `ui.lua` and `content/` are enough
to start. Create a folder when the second file of its kind appears, not before. What does
not change with size is the separation.

## Where things go

| The thing | Lives in | Never in |
|---|---|---|
| what a unit, item, enemy or ability *is* (stats, names, which clips, which sounds) | `content/<kind>/<id>.lua` | rules, systems, screens |
| a level, a wave, a dialogue, a loot table | `content/<kind>/<id>.lua` | code |
| a number someone will tune | `content/tuning.lua` or the definition it belongs to | a literal in a rule |
| how a creature decides what to do | `content/behaviors/<id>.lua` (`behavior`) | an `if` chain per creature |
| a word the player reads | `content/text/<language>.lua` (`i18n`) | a string literal in a screen |
| which sound, shake or particle answers an event | `content/reactions.lua` (`reactions`) | subscriptions scattered through screens |
| an option the player can change | a `settings` schema | a constant, or the save file |
| a formula or a decision ("can this unit attack that one?") | `rules/` | UI, render, content |
| what happens each simulation step | `systems/` | scenes, UI |
| an action the player, a test or the agent can take | `commands.lua` | a button's `if clicked` body |
| buttons, panels, text the player reads | `ui/` | rules |
| drawing units, tiles and effects | `render/`, by filling a `drawlist` | rules, systems |
| which screen the program is on | `scenes/` | a global flag |
| an image, a sound, a font | `assets/<kind>/` | next to the code that uses it |
| LÖVE callbacks, threads, files | `init.lua` (the adapter) | anywhere else |
| a suite | `tests/` | — |

If a file would need two rows of this table to describe it, it is two files.

## Content is data

A content file returns one plain table. Its id is its file name.

```lua
-- modules/program/content/entities/grunt.lua
return {
  name = "Grunt",
  faction = "enemy",
  hp = 20,
  speed = 60,
  ai = "chase",                 -- names a behaviour; a system interprets it
  drops = { "potion" },         -- ids of items
  sprite = "grunt",             -- an asset id, not a path
  clips = { idle = { frames = { 1, 2 }, fps = 2 }, walk = { frames = { 3, 4, 5, 6 }, fps = 10 } },
  sounds = { hit = "grunt_hit" },
}
```

`modules.core.content` runs the file with no globals, so it cannot `require`, call LÖVE or
contain a function; checks it against the kind's schema; and reports a typo, a missing
field or a reference to an item that does not exist, with the file and the field, when
the program loads. One loader module declares the kinds:

```lua
-- modules/program/content.lua
local Content = require("modules.core.content")
local ProgramContent = {}

function ProgramContent.load(fs)
  local content = Content.new()
  content:kind("item", { fields = { name = "string", price = { type = "number", min = 0 } } })
  content:kind("entity", { fields = {
    name = "string", faction = { type = "string", one_of = { "player", "enemy" } },
    hp = { type = "integer", min = 1 }, speed = { type = "number", default = 60 },
    ai = { type = "string", default = "none" }, drops = { type = "list", of = "string", ref = "item", default = {} },
    sprite = { type = "string", optional = true }, clips = { type = "table", optional = true },
    sounds = { type = "table", default = {} },
  } })
  content:load_dir("item", "modules/program/content/items", fs)
  content:load_dir("entity", "modules/program/content/entities", fs)
  return content, content:validate()
end

return ProgramContent
```

And one suite keeps every data file honest, with no window:

```lua
-- modules/program/tests/content_suite.lua
local content, ok = ProgramContent.load(Fs.love())
t.ok(ok, Content.format(content:errors()))
```

## Logic is generic

No rule, system or screen names a particular entity, item or map.

```lua
-- wrong: the code knows the content
if unit.kind == "grunt" then damage = 5 elseif unit.kind == "archer" then damage = 3 end

-- right: the content knows itself, the rule is the same for everything
local damage = content:get("entity", unit.kind).damage
```

When two kinds really behave differently, the data names the behaviour (`ai = "chase"`) and
a system holds a table of behaviours keyed by that name. A new behaviour is one entry; a
new unit that reuses a behaviour is one data file and no code.

The test for the structure: **could the human ask for a new unit, level or sound, and the
change be only new files?** If it needs an edit to a rule, a loader or a list, fix the
structure before adding the thing.

## Media are found by id

```text
assets/images/grunt.png   ->  image "grunt"
assets/sounds/grunt_hit.wav  ->  sound "grunt_hit"
assets/music/theme.ogg    ->  music "theme"
```

`modules.core.assets` scans `assets/` and hands back handles by id. Content names ids
(`sprite = "grunt"`). Rules never see either. A path to a media file appears nowhere except
inside `assets`. Renaming, replacing or repacking art then changes nothing in the code.

## The four layers

| Layer | Lives in | May use | Must not |
|---|---|---|---|
| Mechanics | `rules/`, `systems/`, `commands.lua` | plain Lua, pure modules, an injected clock and RNG | `love.*`, drawing, input devices, assets |
| Content | `content/` | plain tables | functions, `require`, anything that runs |
| Presentation | `ui/`, `render/`, `scenes/` | ai-wright widgets, the camera, assets by id | owning rules or simulation state |
| Host adapter | `init.lua`, `main.lua` | `love.*`, threads, files, the dev platform | program decisions |

Mechanics and content run with no window: that is what makes them testable on a worker
thread. A mechanic that needs a pixel is a sign the decision belongs in mechanics and the
effect in presentation. The rules for modules are in `AGENTS.md`; the reasoning is in
[`ARCHITECTURE.md`](ARCHITECTURE.md).

## How the layers meet

They meet through data, never by requiring each other's internals.

```text
input ──> command ──> rules/systems ──> state ──> ui/render reads it
                           │
                           └──> fact (event) ──> audio, particles, HUD react
```

- **Down**: presentation and input send a command (`commands:dispatch("move", ...)`).
- **Up**: presentation reads state, and subscribes to facts for one-off effects.
- **Sideways**: two systems do not call each other. One writes state or emits a fact; the
  other reads it on its turn.
- **Shared services** (the store, the bus, content, assets) are created once in `init.lua`
  and handed to whoever needs them in a context table. Nothing is a global.

## main.lua is a bootstrap

```lua
package.path = package.path .. ";./?/init.lua"

local TestRun = require("modules.core.dev.testrun")
if TestRun.requested() then return TestRun.main() end      -- `love . --test`: no window

local Program = require("modules.program")
function love.load() Program.install() end
```

`Program.install()` builds the services, loads content and assets, creates the UI, installs
the dev platform and defines the LÖVE callbacks. Keeping `main.lua` this small is what
makes the program layer reloadable. The host adapter (`modules/program/init.lua`) is the one
file under `modules/program` that does not reload: it owns the callbacks and the watch list.
Watch the folder and leave the adapter out, so every other module — including one added
later — reloads on save and the bootstrap never needs editing for a feature:

```lua
reload = {
  watch = { "modules/program/" },
  ignore = { "modules/program/init.lua" },
  all = true,
  rebuild = rebuild,
}
```

The program module's own surface stays small too:

```lua
Program.install()       -- wire host, services, UI, dev platform, callbacks
Program.state()         -- a data-only snapshot for the agent and the console
```

`programs/dev_console` in the toolkit repository is the reference: it is what
`tools/new-project.sh` copies.

## Related

- Tests: [`TESTING.md`](TESTING.md). Live reload: [`DEV_PLATFORM.md`](DEV_PLATFORM.md).
- Modules to pull in: [`MODULES.md`](MODULES.md). Screens: [`UI_REFERENCE.md`](UI_REFERENCE.md).
- Movement keys and gamepads: [`GAME_INPUT.md`](GAME_INPUT.md).
- Recording what the human did: [`AUDIT_AND_CONTROL.md`](AUDIT_AND_CONTROL.md).
- Parallel work on branches: [`BRANCH_WORKFLOW.md`](BRANCH_WORKFLOW.md).
- Shipping: [`PACKAGING.md`](PACKAGING.md). `tools/package.sh` leaves `docs/`, `.pi/`,
  `.agents/`, `.ai-wright/`, the specs and the bridge out of a release.
