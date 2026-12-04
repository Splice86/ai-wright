# LÖVE built-ins, FFI and C: what to reach for, in order

When something is slow, or needs a capability Lua does not have, there is an order to try
things in. Each step down costs more: portability, testability, the ability to live-reload,
and an agent's ability to see what went wrong.

1. **A module in `modules/core`** (`MODULES.md`).
2. **A LÖVE built-in.** It is already compiled C++, on every platform, with no build.
3. **Plain Lua, laid out for LuaJIT.** Flat arrays, numbers instead of small tables.
4. **A worker thread** (`modules.core.jobs`), when the work does not have to finish this frame.
5. **FFI data**: typed arrays and structs, when a measurement says so and the JIT is on.
6. **FFI calls** into the operating system or an existing shared library, at an adapter.
7. **A C module of your own.** Last; the toolkit has none.

Measure before moving down a step (`PERFORMANCE.md`), and keep the number.

## 2. LÖVE built-ins first

The table of what LÖVE provides is in `MODULES.md` ("What LÖVE already provides") and as
data in `Manifest.builtins`; signatures are in `LOVE_API_INDEX.md`. The ones that replace
whole categories of hand-written code:

- **Per-pixel and per-vertex work belongs on the GPU**: a `Shader` or a `Canvas`, not a Lua
  loop over pixels.
- **Many sprites**: one `SpriteBatch` over one sheet, not a draw call each.
- **Physics with rotation or joints**: `love.physics`. Do not write a rigid-body solver.
- **Noise, triangulation, Bezier curves**: `love.math`.
- **Compression, hashing, binary packing**: `love.data`.

`love.math.noise`, `love.data.compress` and `love.data.hash` handle hundreds of thousands of
calls or hundreds of kilobytes in milliseconds. None of these is worth reimplementing.

## 3. Plain Lua, laid out well

LuaJIT compiles ordinary Lua to machine code. Most "Lua is slow" is layout:

- **One flat array, not a table of rows**: `cells[(y - 1) * width + x]`. `modules.core.grid`
  does this.
- **Parallel arrays for hot data**: `xs[i], ys[i]` instead of `things[i].x`. In a hot loop over
  tens of thousands of items this is about three times faster than an array of tables, and about
  as fast as an FFI struct array, with no FFI.
- **Vectors as two numbers**, as `modules.core.mathx` does, so nothing is allocated.
- **No table, closure or string built per entity per frame.**

## 5. FFI data: typed arrays and structs

`ffi.new("uint8_t[?]", n)` is a C array that LuaJIT indexes directly.

For a large dense grid, FFI data is about three times faster than a Lua table of numbers and a
byte array takes an eighth of the memory **when the JIT is compiling the loop**, and is about
five times *slower* than a plain table when it is not. The JIT is off on iOS, on some consoles,
and wherever a build disables it; a web build has no LuaJIT and no FFI at all.

The rule that follows:

- Use FFI arrays for **large, dense, numeric** data (a big tile map, a fluid field, a
  flow field) when memory or a measured hot loop calls for it.
- **Always keep the plain-table path**, chosen at run time: `jit and jit.status()`.
- Do not use FFI structs for ordinary entities. Parallel arrays match them.

`modules.core.grid` is the worked example: `Grid.new(w, h, { storage = "u8" })` uses an FFI
array where the JIT is on and a table elsewhere, with one API, and `grid.storage` says which
you got. Copy that shape rather than calling `ffi.new` from program code.

**Sharing memory between threads.** A Lua table sent through a `love.thread` channel is
copied. A `love.data` ByteData is not: both threads see the same bytes. Wrap its pointer
(`ffi.cast("float*", data:getFFIPointer())`) for typed access. This is the right tool for a
large field computed on a worker and read by the main thread. One writer at a time.

## 6. FFI calls

`ffi.cdef` plus `ffi.C.something(...)` calls C directly. Appropriate only when all hold:

- LÖVE has no API for it (check `LOVE_API_INDEX.md` first);
- it is at a host adapter, never in rules, content or screens;
- a failure to load or call is caught and there is a fallback or a clear error;
- it is declared per platform, and the platform it has not been run on says so.

In `modules/core` they are `fileio.lua` (`MoveFileExW` on Windows so a save replaces a file
atomically), `session.lua` (UNIX sockets on Linux), and the dev layer's `dev/protocol.lua`
(process id and liveness) and `dev/watchdog.lua` (`_exit`); `modules/web/transport.lua` and
`modules/video/process.lua` call `read` on a pipe. Each is guarded or optional.

**`modules/proc`** (`PROC.md`) runs other programs through the C library: `posix_spawn`, `poll`,
`waitpid` and `kill`, all in one adapter (`modules/proc/posix.lua`). Every declaration has a
prefixed name bound to the real symbol with `__asm__`, so it cannot clash with another module's;
the C library's opaque types get buffers larger than any Linux C library's and are only touched
through its own functions; the constants are checked for x86-64, x86, arm64 and 32-bit ARM, and
on any other architecture the module refuses to load rather than guess. Calls the C library may
lack (the `cwd` and descriptor-closing ones) are looked up under `pcall`.

A wrong `cdef` does not raise a Lua error. It corrupts memory or crashes the process with
no traceback, which is the one failure the rest of this toolkit is built to avoid. Keep
declarations minimal, copy them from the platform's headers, and cover the binding with a
test that runs it.

**Binding an existing shared library** (HarfBuzz for text shaping, a platform SDK) is the
same mechanism and the preferred way to use native code that already exists: no C of your
own to write or compile. The library still has to ship for every platform.

**`modules/db` is the exception that binds one** (libsqlite3, `DB.md`): LÖVE has no
database, and SQL with indexes, transactions and crash-safe files is not something to rewrite in
Lua. The binding sits in one adapter on the database's own thread, a library that does not load
fails the open with a message naming what was tried, and the work runs off the main thread.
Windows ships no SQLite, so `sqlite3.dll` ships beside the program.

**In the toolkit**: `modules.3d.mesh3d` packs vertices through an FFI struct into a
`ByteData`, many times faster than Lua tables for large meshes, and falls back to tables when the
JIT is off, where the FFI path is far slower. The 3D maths deliberately does not use FFI: under
the JIT an FFI matrix multiply gains little over a Lua table, and without it is many times slower
(see [`3D.md`](3D.md)).

**Callbacks from C.** `modules/core/gio.lua` binds GLib/GIO for the two helper processes (the tray
and the AT-SPI adapter), where C calls back into Lua. It shows what that takes: the JIT off for the
whole process (a callback that arrives through a compiled call aborts LuaJIT), one anchored
`ffi.cast` closure per C signature, no Lua error allowed out of one, and a thread that is always the
caller's own. That is a reason to keep such a binding in a separate process, not in a program's frame.

## 7. A C module of your own

Nothing in this toolkit needs one, and a program should need a measured reason to be the
first. Write C only when:

- a profile shows a hot loop that steps 2 to 5 cannot fix (it is not GPU work, cannot move
  to a worker, and is still too slow as flat arrays with the JIT on); or
- the code must run fast where the JIT is off; or
- there is an algorithm in C you need and no library to bind.

What it costs:

- **A build per platform and architecture**, and a toolchain for each.
- **Shipping.** A native library cannot be loaded from inside a `.love` archive: it must be
  extracted to the save directory or shipped beside a fused executable. macOS needs it
  signed and notarised. iOS does not allow loading one at all.
- **No live reload.** A native module is loaded once per process.
- **No visibility.** A crash is a segfault, not a traceback with exit code 70. An agent
  cannot read the state, and a test cannot isolate it.
- **Determinism.** Floating-point results can differ between compilers.

If one is ever written, the shape is fixed: a tiny C library with a flat, data-only API
(arrays in, arrays out, no callbacks into Lua); an FFI binding in one adapter module; a
pure-Lua implementation of the same function behind the same API, used as the fallback and
as the oracle the C version is tested against; and a note in the manifest of which
platforms carry the binary.

## Checklist

- [ ] There is a before-and-after measurement, on the target hardware.
- [ ] A module or a LÖVE built-in was ruled out, by name.
- [ ] The simulation's state is still plain data that saves and snapshots.
- [ ] The pure-Lua path still exists and is still tested.
- [ ] The code is at an adapter, behind an option, with a fallback.
- [ ] `jit.status()` is checked before choosing FFI data.
