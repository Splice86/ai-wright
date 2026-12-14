# Maps: fly down to a place

`modules/maps` draws web map tiles and moves a camera from far out down to a point without ever stretching a
picture: as the view gets closer it loads finer tiles. It is optional; a program that wants it copies `modules/maps`
(and `modules/proc`, for downloading) beside `core`. It needs `curl`.

## The quickest start

```lua
local Maps = require("modules.maps")

local flight = Maps.Flight.new({ lat = 48.8584, lon = 2.2945, duration = 9, to_zoom = 14,
  from = { lat = 45, lon = 10 } })                      -- `from` is where the camera starts

local tiles = Maps.Tiles.new({ dir = "assets/maps" })
assert(tiles:fetch(flight:needed(30, 1920, 1080)))      -- once; files are kept

-- at time t, into a 1920x1080 canvas
local zoom, cx, cy = flight:view(t)
local missing = tiles:draw(flight.imagery, zoom, cx, cy, 1920, 1080)
-- show flight:credits() on screen, always
```

`fetch` waits. Call it before the window is in use, or on a worker (`THREADING.md`).

## The pieces

| piece | what it does | needs |
|---|---|---|
| `mercator` | `project`, `unproject`, `screen`, `tiles(level, zoom, cx, cy, w, h)`, `width_km`, `format` | nothing |
| `sources` | where tiles come from, their credit and coverage; `layers(names, zoom)` picks what to draw | nothing |
| `flight` | the camera move: `view(t)`, `step(t)`, `target(t, w, h)`, `needed(fps, w, h)`, `credits()` | nothing |
| `tiles` | download once, keep as files, draw | LÖVE, curl, `modules/proc` or your own `run` |

A flight glides to `to_zoom - punch`, waits (`lock_at` to `punch_at`, time for a targeting effect), jumps the last
`punch` levels in `steps` hard steps and holds from `done_at`. `punch = 0` gives a plain glide. The same `t` always
gives the same view. `needed` samples at the `fps` you give: draw only at whole frames of that rate and nothing is
missing.

## Imagery and its terms

| source | covers | finest level | terms |
|---|---|---|---|
| `sentinel` | the world | 14 (towns and roads) | Sentinel-2 cloudless 2016 by EOX, CC BY 4.0: show the credit |
| `usgs` | lower 48 US states | 16 (buildings) | USGS The National Map; show the credit and check the service's terms for your use |

Zoom is held to the finest level the chosen imagery has. Add a source by copying `Sources.all` and passing your own
as `sources`. Read the provider's terms first: many forbid downloading tiles in bulk or keeping them, Google's maps
among them. Never put personal details in the `agent` (User-Agent) you send.
