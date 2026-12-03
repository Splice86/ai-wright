-- modules/core/view.lua -- what every view installs before it draws anything.
--
-- LÖVE's default error handler opens a window with the traceback and **waits for a keypress**. That is a
-- reasonable thing for a program and a disaster for an agent: a view that failed looks exactly like a view that
-- is thinking, and the loop that launched it blocks forever. A hang is worse than a crash, because a crash
-- reports.
--
-- So a view reports and exits. It never waits, and it never opens an error window. The report goes to stderr,
-- which the process that launched it already has, and the exit code (70, EX_SOFTWARE) says "I failed", not
-- "I finished".
local crash = require("modules.core.crash")

local view = {}

view.version = "1"

-- Pure, so it can be proved: the sentence an agent reads when a view dies.
function view.report(message)
  local text = tostring(message or "unknown failure")
  return "view failed: " .. text .. "\n" ..
         "remedy: fix the view, or the snapshot the program returns; " ..
         "a view that waits for a keypress hangs whoever launched it"
end

-- Install the handler. Returns it, so a caller can prove it installed something rather than assert it.
-- The work is `crash.lua`'s, which `conf.lua` has usually already installed; installing again here covers an
-- program that has no such `conf.lua`, and gives the error this view's own wording.
function view.install(opts)
  opts = opts or {}
  return crash.install({ report = view.report, argv = opts.argv, getenv = opts.getenv, configure = opts.configure,
    reports = opts.reports })
end

-- An explicit failure: same report, same exit, for a check the view does itself (a missing socket, a
-- snapshot version it does not know).
function view.fail(message)
  return view.install()(message)
end

--- The LÖVE callbacks, wired into one `Ui`.
---
--- Every view needs these and none of them is interesting, so they live here rather than being copied into
--- each `main.lua` (two views in this repository carried the same sixty lines). `get_ui` is a function
--- because the `Ui` is created in `love.load` and the callbacks exist before it.
---
--- Without this wiring a window draws and does not respond, and **automation cannot catch that**: a plan calls
--- `ui:queue_event` directly and never touches this layer, so the plan is green while the window is inert.
---
---     view.bind_input(function() return program.ui end, backend, { on_resize = ..., escape_quits = false })
---
--- Escape is the *toolkit's*: it closes the top dialog or menu before any widget sees it (`router.lua`). So
--- the view does not quit on Escape unless it says `escape_quits = true`; quitting first would make every
--- dialog unclosable by keyboard.
function view.bind_input(get_ui, backend, opts)
  opts = opts or {}

  local function current()
    return get_ui ~= nil and get_ui() or nil
  end

  local function key_event(key, repeatp)
    if backend.key_event then
      return backend.key_event(key, repeatp)
    end
    return { type = "key", key = key, repeatp = repeatp, mods = backend.mods and backend.mods() or {} }
  end

  local function text_event(content)
    if backend.text_event then
      return backend.text_event(content)
    end
    return { type = "text", text = content }
  end

  function love.mousemoved(x, y)
    local ui = current()
    if ui ~= nil and not ui:mouse_blocked() then
      ui:queue_event(backend.pointer_event("pointer_move", x, y))
    end
  end

  function love.mousepressed(x, y, button)
    local ui = current()
    if ui ~= nil and not ui:mouse_blocked() then
      ui:queue_event(backend.pointer_event("pointer_down", x, y, button))
    end
  end

  function love.mousereleased(x, y, button)
    local ui = current()
    if ui ~= nil and not ui:mouse_blocked() then
      ui:queue_event(backend.pointer_event("pointer_up", x, y, button))
    end
  end

  function love.wheelmoved(dx, dy)
    local ui = current()
    if ui == nil then
      return
    end
    local x, y = ui.pointer.x, ui.pointer.y
    if backend.mouse_position then
      x, y = backend.mouse_position()
    end
    ui:queue_event({ type = "wheel", x = x, y = y, dx = dx or 0, dy = dy or 0,
                     mods = backend.mods and backend.mods() or {} })
  end

  -- The cursor left the window, or the window lost focus. Hover is recomputed every frame from the last pointer
  -- position, so without this a window that lost focus keeps hovering whatever was under the cursor when it went
  -- away -- and a menu submenu would show for, or act on, a row the cursor is no longer on. (`router.dispatch`
  -- parks the pointer off-screen on this event; see `pointer_leave`.)
  --
  -- **The way back matters as much as the way out.** Parking the pointer is right, and nothing else puts it back:
  -- a host is not obliged to send a move for a cursor that is already where it is, so re-entry that only parked
  -- left the window hoverless until the pointer happened to cross a zone -- which read as "the menu works once and
  -- then stops". On `focused == true` ask the host where the pointer is and seed it, exactly as a move would.
  function love.mousefocus(focused)
    local ui = current()
    if ui == nil then
      return
    end
    if focused then
      if backend.mouse_position then
        local x, y = backend.mouse_position()
        if x ~= nil then
          ui:queue_event(backend.pointer_event("pointer_move", x, y))
        end
      end
    else
      ui:queue_event({ type = "pointer_leave" })
    end
  end

  function love.focus(focused)
    local ui = current()
    if ui == nil then
      return
    end
    if focused then
      if backend.mouse_position then
        local x, y = backend.mouse_position()
        if x ~= nil then
          ui:queue_event(backend.pointer_event("pointer_move", x, y))
        end
      end
    else
      ui:queue_event({ type = "focus_lost" })
    end
  end

  function love.keypressed(key, scancode, isrepeat)
    local ui = current()
    if ui == nil then
      return
    end
    if key == "escape" and not isrepeat and opts.escape_quits == true then
      love.event.quit()
      return
    end
    ui:queue_event(key_event(key, isrepeat))
  end

  function love.textinput(content)
    local ui = current()
    if ui ~= nil then
      ui:queue_event(text_event(content))
    end
  end

  -- A file or directory dropped from outside: the Ui sees the OS path as a string, at the pointer.
  local function dropped(value, directory)
    local ui = current()
    if ui == nil then
      return
    end
    if backend.drop_event then
      ui:queue_event(backend.drop_event(value, directory))
      return
    end
    local x, y = ui.pointer.x, ui.pointer.y
    if backend.mouse_position then
      x, y = backend.mouse_position()
    end
    local path = type(value) == "string" and value or value:getFilename()
    ui:queue_event({ type = "file_drop", path = path, directory = directory, x = x, y = y })
  end

  function love.filedropped(file)
    dropped(file, false)
  end

  function love.directorydropped(path)
    dropped(path, true)
  end

  -- A window that resizes must reflow or refuse to resize; telling the UI is half of it, and the other half is
  -- the caller's, because only the view knows how it lays out.
  function love.resize(width, height)
    local ui = current()
    if ui ~= nil then
      ui:queue_event({ type = "resize", width = width, height = height })
    end
    if opts.on_resize ~= nil then
      opts.on_resize(width, height)
    end
  end
end

--- The value after `name` in `argv` (the last one, if it repeats), or nil. One reader for every flag, so
--- a program does not write its own `for index, value in ipairs(arg)` loop for each one.
function view.option(argv, name)
  local found = nil
  for index, argument in ipairs(argv or {}) do
    if argument == name and argv[index + 1] ~= nil then
      found = argv[index + 1]
    end
  end
  return found
end

--- The flags every view answers, so that a view does not reimplement them:
--- `--snapshot FILE`, `--size WxH`, `--shot FILE`, `--drive PLAN`, `--connect SOCKET`.
--- Program-specific flags (`--page`, `--file`, ...) are read with `view.option`.
function view.args(argv, defaults)
  local size = nil
  local width, height = (view.option(argv, "--size") or ""):match("^(%d+)x(%d+)$")
  if width ~= nil then
    size = { tonumber(width), tonumber(height) }
  end
  return {
    snapshot = view.option(argv, "--snapshot") or (defaults and defaults.snapshot) or "snapshot.json",
    shot = view.option(argv, "--shot"),
    drive = view.option(argv, "--drive"),
    size = size,
    socket = view.option(argv, "--connect"), -- talk to a session instead of rendering one file
  }
end

return view
