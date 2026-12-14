# Show: switching between scenes

`modules/show` (optional) is for a program with several interchangeable scenes: screensavers,
dashboard pages, attract screens, visuals for a DJ set. Copy `modules/show` beside
`modules/core`. Its parts are independent; use only the ones you need.

## Registry: a scene is a file

```lua
-- modules/program/scenes/clock.lua
local Clock = {}
Clock.__index = Clock
function Clock:update(dt, heard) self.t = self.t + dt end
function Clock:draw(w, h) love.graphics.print(math.floor(self.t), w / 2, h / 2) end

return {
  id = "clock", label = "Clock", order = 10,
  settings = { { id = "clock.size", label = "Size", type = "number", min = 1, max = 4, step = 1, default = 2 } },
  traits = { calm = 1, groove = 0, wobble = 0, fast = 0, intense = 0 },
  new = function(ctx) return setmetatable({ t = 0, settings = ctx.settings }, Clock) end,
}
```

```lua
local Registry = require("modules.show.registry")
local entries, problems = Registry.list(require("modules.core.fs").love(), "modules/program/scenes")
for _, p in ipairs(problems) do print("scene left out: " .. p.module .. ": " .. p.why) end
local scene = Registry.new(entries[1], { rng = rng, settings = reader })
```

`modules/visuals/scenes` is such a folder. Those scenes draw to the whole target and expect a
`heard` with all its fields: make it with `modules.visuals.heard`, and give `rng` and a settings
reader that has their settings (profiles does). To draw one in a rectangle, use `Visuals.new`
(`VISUALS.md`) instead.

## Profiles: settings per scene

```lua
local Profiles = require("modules.show.profiles")
local Settings = require("modules.core.settings")

local BASE = { { id = "look.glow", label = "Glow", type = "number", min = 0, max = 2, default = 0.6, scope = "scene" },
               { id = "window.full", label = "Fullscreen", type = "boolean", default = false } }
local schema = Profiles.schema(BASE, entries)                 -- adds every scene's settings
local settings = Settings.new({ schema = schema })            -- no store here
local profiles = Profiles.new({ settings = settings, schema = schema, store = store })
profiles:load()
profiles:show(entries[1].id)
local reader = profiles:reader()                              -- give scenes this as ctx.settings
```

`scope = "scene"` keeps one value per scene. For the menu, hand `profiles:view()` to
`modules.core.settings_view`: it lists only what matters to the scene on screen. Change values
through `settings:set`, save with `profiles:save()`. `store` is `{ read(), write(table) }`, for
instance JSON in `love.filesystem`.

## Director: choose by the music

```lua
local director = require("modules.show.director").new({ rng = rng })
local id, cut = director:update(dt, heard, entries, current_id, { drop = 1 })   -- every frame
if id then switch_to(id, cut and 0.15 or 2.5) end
```

It picks by each scene's `traits` (0..1), holds a scene at least 12 s and at most 60 s, cuts on a
drop (`cut` is true: switch hard), and goes calm in a breakdown. `drop = 0` ignores drops. It
needs `level`, `energy`, `beat`, `bpm` and `wobble` from `beat.detector`.

## Drift: settings that wander

```lua
local Drift = require("modules.show.drift")
local drift = Drift.new({ rng = rng, rising = Drift.POST_RISING, skip = { "^input%." } })
profiles:override(drift:update(dt, specs, function(id) return settings:get(id) end,
  { intensity = director.features.intensity, amount = 0.7 }))
```

`specs` are the current scene's number settings. Values move around what was saved and are never
saved themselves; `profiles:override(nil)` stops it. Mark a setting `drift = false` to leave it.
Ids in `rising` only go up, and only while the music is intense. Without a director, pass any
0..1 intensity, or 0.5.

All but the registry are pure: suites in `modules/show/tests/`.
