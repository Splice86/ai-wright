# Current LÖVE API guide

The current, complete function index is [`LOVE_API_INDEX.md`](LOVE_API_INDEX.md).

It is generated from [`love2d-community/love-api`](https://github.com/love2d-community/love-api),
the maintained Lua-table copy of the LÖVE wiki API. It reports **LÖVE 11.5** and contains
**1,205 documented function signatures** across the global functions, modules, object
types, constructors, enums and callbacks.

## What is in the index

For every function variant:

```text
love.graphics.rectangle(DrawMode mode, number x, number y, number width, number height, number rx, number ry=rx, number segments=nil)
```

It includes:

- global `love.*` functions
- module functions (`love.graphics.*`, `love.audio.*`, ...)
- type methods (`Image:getWidth()`, `Body:applyForce(...)`)
- arguments, types, defaults and return values
- enum constants
- callback signatures

It intentionally omits long prose descriptions. Those remain in the upstream quick
reference and wiki.

## Look up a function

```sh
rg -n "love\.graphics\.newMesh" docs/LOVE_API_INDEX.md
rg -n "Body:applyForce|World:update" docs/LOVE_API_INDEX.md
rg -n "Scancode|KeyConstant" docs/LOVE_API_INDEX.md
```

## Refresh it

```sh
tools/fetch-love-api.sh
```

The script downloads the `love-api` repository tarball (about 150 KB) from GitHub, then
regenerates `docs/LOVE_API_INDEX.md` with `tools/love-api-index/`. It does not contact
`love2d.org`.

Requirements: `curl`, `tar`, `love`.

## Current online sources

- [LÖVE-API quick reference](http://love2d-community.github.io/love-api/)
- [LÖVE-API repository](https://github.com/love2d-community/love-api)
- [Official LÖVE wiki](https://love2d.org/wiki/Main_Page) (Cloudflare-protected)
- [Official LÖVE API reference](https://love2d.org/wiki/love) (same)

## Older offline prose

`tools/fetch-love-wiki.sh` writes a 2022 text snapshot of the full wiki (tutorials, guides,
libraries and API pages) to `docs/love2d-wiki/pages/`. It needs `curl`, `7z`, `lynx` and
`git` and downloads about 83 MB. The wiki's text is under the GFDL. Use it for prose/tutorial context, not as the current signature
source. `docs/LOVE_API_INDEX.md` is the current signature source.

## License note

The generated index contains API names, signatures, types and enum constants. The upstream
`love-api` repository has no explicit license file; this project therefore does not vendor
its descriptions or long prose.
