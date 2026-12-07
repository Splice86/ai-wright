-- The gallery: every widget in the library, in one window, driven by the same input path a
-- person uses. It is also the cross-backend check: if this frame is right on two
-- backends, the toolkit agrees with itself.
--
--   love .                 the gallery
--   love . --spec          the headless specs (no window needed)
--   love . --test          worker-thread suites of sibling modules (no window needed)
--   love . --shot out.png  one frame, written to a file, then exit
--
-- `--shot` is how visual review happens without a human at the keyboard; `--spec` is how it
-- happens without a GPU.

local spec_mode = false
for _, value in ipairs(arg or {}) do
  if value == "--spec" then spec_mode = true end
end

-- `love . --test`: suites under modules/<name>/tests, each on a worker thread, no window.
if not spec_mode then
  local TestRun = require("modules.core.dev.testrun")
  if TestRun.requested() then return TestRun.main() end
end

if spec_mode then
  local ok, err = pcall(function()
    require("modules.core.spec.run")()
  end)
  if not ok then
    print("spec runner failed: " .. tostring(err))
    love.event.quit(2)
  end
  return
end

local Ui = require("modules.core")
local lovebackend = require("modules.core.backend.love")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local menu = require("modules.core.menu")
local dialog = require("modules.core.dialog")
local select = require("modules.core.select")
local spinner = require("modules.core.spinner")
local tree = require("modules.core.tree")
local icons = require("modules.core.icons")
local image = require("modules.core.image")
local tooltip = require("modules.core.tooltip")
local themelib = require("modules.core.theme")
local host = require("modules.core.host")
local view = require("modules.core.view")
local filedialog = require("modules.core.filedialog")
local dock = require("modules.core.dock")
local utf8x = require("modules.core.utf8x")

local ui
local program
-- Log, crash handler, flags, exit funnel and deadline (`modules/core/host.lua`); see `programs/starter/main.lua`.
local run = host.start({ argv = arg })
local flags = run.flags

local function start_page()
  return tonumber(view.option(arg, "--page")) or 1
end

local PAGES = {
  { label = "Controls", hint = "buttons, checks, sliders, tabs" },
  { label = "Text", hint = "fields, editors, selection" },
  { label = "Lists", hint = "rows, tables, scrolling" },
  { label = "Files", hint = "tree, images, icons" },
  { label = "Overlays", hint = "dialogs, menus, toasts" },
  { label = "Layout", hint = "split, stack, empty" },
  { label = "Pickers", hint = "dates, colour, tabs, rich text" },
  { label = "Windows", hint = "floating, drag, resize, z-order" },
  { label = "3D", hint = "a small first-person demo" },
}

-- The gallery's model is built by the pages module, so a headless spec can build the very
-- same pages the window shows (`modules/core/spec/gallery_spec.lua`).
local function new_program()
  return require("demo_pages").model(start_page())
end

-- -- chrome --------------------------------------------------------------

local function apply_theme(name)
  program.theme = name
  ui.theme = themelib.build({ backend = lovebackend, palette = name, scale = 1 })
  program.message = "Theme: " .. ((themelib.info(name) or {}).name or name)
end

function about()
  dialog.alert(ui, "about", {
    title = "ai-wright",
    body = "A portable immediate-mode widget library for LÖVE. Rects are explicit, ids are "
      .. "identity, input resolves against the frame you just saw, and every drawing call "
      .. "goes through a backend table you can replace.",
    on_result = function() program.message = "About closed." end,
  })
end

function open_new_project()
  require("demo_pages").open_new_project(ui)
end

local function content_zone(ui, area)
  ui:zone({ id = "canvas", rect = area, role = "canvas" })
  if ui:right_clicked("canvas") then
    local point = ui.right_click_point or { x = 0, y = 0 }
    menu.open_context(ui, "canvas", point.x, point.y, {
      { label = "Copy value", key = "mod+c", action = function() ui:clipboard_set(program.name) program.message = "Copied." end },
      { label = "Paste value", key = "mod+v", action = function() program.name = ui:clipboard_get() end },
      { separator = true },
      { label = "Clear", enabled = function() return program.name ~= "" end, action = function() program.name = "" end },
      { label = "About", action = function() about() end },
    })
  end
end

-- -- pages ---------------------------------------------------------------

local pages = require("demo_pages")

-- -- the frame -----------------------------------------------------------

-- -- the 3D demo, given the whole window -----------------------------------

local play = { on = false, menu = false }

local function start_play()
  play.on, play.menu = true, false
  program.page = 9
end

local function stop_play()
  play.on, play.menu = false, false
  local game = pages.demo_game()
  if game then game:release_keys() end
end

--- The mouse belongs to the game: someone is playing, no menu is up, nothing has paused it.
local function captured()
  -- never in an automated run (--shot, --drive): those must not take the person's mouse
  return play.on and not play.menu and not program.paused and love.window.hasFocus() and not flags.shot and not flags.drive
end

local function draw_frame(ui)
  local t = ui.theme
  ui.backend.clear(t.color.bg)
  local root = ui:root()
  if play.on then
    local choice = pages.play(ui, root, play.menu or program.paused == true)
    if choice == "resume" or choice == "restart" then play.menu = false
    elseif choice == "back" then stop_play() end
    return
  end
  local bar = rect.split_y(root, 30, 0)
  local rest = rect.new(root.x, 30, root.w, root.h - 30)
  local status_h = 26
  local body = rect.new(rest.x, rest.y, rest.w, rest.h - status_h)
  local status = rect.new(rest.x, rest.y + body.h, rest.w, status_h)

  -- Menubar and title line.
  ui.backend.set_color(t.color.panel)
  ui.backend.rect("fill", bar.x, bar.y, bar.w, bar.h)
  ui.backend.set_color(t.color.line)
  ui.backend.rect("fill", bar.x, bar.y + bar.h - t.hairline, bar.w, t.hairline)
  text.draw(ui.backend, "ai-wright", bar.x + t.space.md, bar.y + (bar.h - text.line_height(t.font.ui)) / 2,
    { font = t.font.ui, color = t.color.accent })
  local menubar_rect = rect.new(bar.x + 78, bar.y, math.min(420, bar.w - 200), bar.h)
  menu.bar(ui, { id = "main", rect = menubar_rect, items = pages.menus() })

  content_zone(ui, body)

  local sidebar, content = rect.split_x(body, program.ratio, t.space.lg)
  sidebar = rect.inset(sidebar, t.space.md, t.space.md, 0, t.space.md)
  content = rect.inset(content, 0, t.space.md, t.space.md, t.space.md)

  -- Sidebar.
  ui.backend.set_color(t.color.panel)
  ui.backend.rect("fill", sidebar.x, sidebar.y, sidebar.w, sidebar.h, t.radius)
  local nav = rect.inset(sidebar, t.space.sm)
  local pick, activated = list.widget(ui, {
    id = "pages", rect = nav, items = PAGES, selected = program.page, row_height = 34,
    render = function(item, row, index, on)
      text.draw(ui.backend, item.label, row.x + t.space.sm, row.y + 4,
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
      text.draw(ui.backend, item.hint, row.x + t.space.sm, row.y + 20,
        { font = t.font.tiny, color = t.color.faint })
    end,
  })
  program.page = pick or program.page
  if activated then program.message = "Opened " .. PAGES[activated].label end

  -- Content page.
  local page = pages[({"controls", "text", "lists", "files", "overlays", "layout", "pickers", "windows", "three_d"})[program.page] or "controls"]
  if page then page(ui, content) end

  -- Status bar.
  ui.backend.set_color(t.color.panel)
  ui.backend.rect("fill", status.x, status.y, status.w, status.h)
  ui.backend.set_color(t.color.line)
  ui.backend.rect("fill", status.x, status.y, status.w, t.hairline)
  local label = program.message
  text.draw(ui.backend, label, status.x + t.space.md, status.y + 5,
    { font = t.font.small, color = t.color.mute })
  local right = string.format("focus %s   hover %s   %s",
    tostring(ui.focus or "—"), tostring(ui.hover_id or "—"), ui.mod_key)
  text.draw(ui.backend, right, status.x, status.y + 5,
    { font = t.font.small, color = t.color.faint, align = "right", width = status.w - t.space.md })

  -- Overlays last: dialogs, toasts, context menus. Each is a layer.
  for _, id in ipairs({ "about", "alert", "confirm", "prompt", "new-project" }) do
    local result = dialog.draw(ui, id)
    if result then
      if id == "confirm" and result.value then program.message = "Confirmed." end
    end
  end
  menu.context(ui, "canvas")
  filedialog.draw(ui, "open")
  dialog.toast(ui, { id = "hello" })
end

-- -- host ---------------------------------------------------------------

local frame_count = 0
local driver
local dev                      -- the development layer, installed at the end of this file

-- Hitches and stuck movement, written to the dev log so they can be read afterwards
-- (the ` panel, or program_logs): a record for every frame over 30 ms saying where that
-- frame's time went, and a record with a saved game when the player pushes and goes nowhere.
local Profile = require("modules.core.profile")
local perf = { traces = 0, aborts = 0, flushes = 0, logged = 0, second = 0, stuck = 0 }
if jit and jit.attach then
  jit.attach(function(what) if what == "start" then perf.traces = perf.traces + 1 elseif what == "abort" then perf.aborts = perf.aborts + 1 elseif what == "flush" then perf.flushes = perf.flushes + 1 end end, "trace")
end
local profile = Profile.new({ clock = love.timer.getTime, slow = 0.030, on_slow = function(record)
  local now = math.floor(love.timer.getTime())
  if now ~= perf.second then perf.second, perf.logged = now, 0 end
  perf.logged = perf.logged + 1
  -- only while someone is playing: a window in the background is slowed by the desktop,
  -- and that is not a hitch
  if dev and perf.logged <= 4 and perf.playing then dev:log("perf", "hitch", record, { level = "warn" }) end
end })

-- While a plan runs, real input is ignored: the plan is the only thing allowed to move the pointer.
local function driving()
  return driver ~= nil and driver:active()
end
local demo = view.option(arg, "--demo")
local demo_done = false

-- Demos that open an overlay need a few more frames of state before a picture is worth taking.
local SLOW_DEMOS = { submenu = true, select = true, filedialog = true, datepicker = true, colorpicker = true }
local shooter = host.shooter({
  path = flags.shot,
  frames = (SLOW_DEMOS[demo] and 9 or 3) + 1,
  capture = lovebackend.capture,
  quit = run.quit,
})

function love.load()
  love.graphics.setBackgroundColor(0.06, 0.08, 0.1)
  ui = Ui.new({ backend = lovebackend })
  if dev then dev:attach_ui(ui) end         -- program_ui, program_act, program_text and the human's steps read this Ui
  program = new_program()
  if demo == "ime" or demo == "bidi" then program.page = 2 end
  if demo == "windows" then program.page = 8 end
  if demo == "pickers" or demo == "datepicker" or demo == "colorpicker" then program.page = 7 end
  pages.attach(program, { open_new = open_new_project, about = about, play = start_play, theme = apply_theme,
    quit = function() run.quit(0, "window closed") end })
  for _, value in ipairs(arg or {}) do
    if value == "--play3d" then start_play() end          -- `love . --play3d`: straight into the demo
    if value == "--batch" then lovebackend.batching(true) end   -- draw batching on (docs/PERFORMANCE.md)
  end

  if flags.drive then
    local why
    driver, why = host.driver({
      ui = ui, build = function(candidate) draw_frame(candidate) end, path = flags.drive, shots = run.shots,
      quit = run.quit,
    })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
      return
    end
  end
  love.window.setTitle("ai-wright — " .. PAGES[program.page].label)
  ui:shortcut("mod+q", function() run.quit(0, "window closed") end)
  ui:shortcut("mod+n", function() open_new_project() end)
  ui:shortcut("f1", function() program.message = "tab moves focus; enter activates; esc closes." end)
end

function love.update(dt)
  run.watchdog:tick()
  if driver and driver:active() then return end
  profile:count("steps", pages.demo_steps())
  profile:count("memory_kb", math.floor(collectgarbage("count")))
  profile:count("jit_traces", perf.traces); profile:count("jit_aborts", perf.aborts); profile:count("jit_flushes", perf.flushes)
  perf.traces, perf.aborts = 0, 0
  profile:frame(dt)                       -- the frame that just ended
  perf.playing = captured()
  dt = math.min(dt, 0.1)
  profile:begin("update")
  if program.page == 9 or play.on then pages.demo_update(dt, captured()) end
  if love.mouse.getRelativeMode() ~= captured() then love.mouse.setRelativeMode(captured()) end
  ui:begin_frame(dt)
  profile:finish("update")
end

function love.draw()
  if driver and driver:step() then return end

  profile:begin("draw")
  draw_frame(ui)
  ui:end_frame()
  profile:finish("draw")
  frame_count = frame_count + 1

  if demo and not demo_done and frame_count > 2 then
    demo_done = true
    if demo == "about" then
      about()
    elseif demo == "new" then
      open_new_project()
    elseif demo == "menu" then
      ui:state("menubar:main").open = 1
    elseif demo == "context" then
      menu.open_context(ui, "canvas", 640, 300, {
        { label = "Copy value", key = "mod+c", action = function() end },
        { label = "Paste value", key = "mod+v", action = function() end },
        { separator = true },
        { label = "Clear", action = function() end },
      })
    elseif themelib.palettes[demo] then   -- `--demo <theme id>`: the gallery in that theme
      apply_theme(demo)
    elseif demo == "datepicker" then
      ui:state("due").open = true
    elseif demo == "colorpicker" then
      ui:state("accent").open = true
    elseif demo == "filedialog" then
      filedialog.open(ui, "open", {
        mode = "open",
        path = os.getenv("HOME") or "/",
        title = "Open a file",
        on_result = function() end,
      })
    elseif demo == "ime" then
      ui:focus_on("note")
      ui:queue_event({
        type = "ime_preedit",
        text = utf8x.char(0x306B) .. utf8x.char(0x307B) .. utf8x.char(0x3093),
        start = 0,
        length = 0,
      })
    end
  end

  -- Two demos need a frame or two of state to be worth a picture.
  if demo == "submenu" and frame_count > 2 then
    local state = ui:state("menubar:main")
    state.open = 1
    state.hot = 4          -- Theme (separators are items too)
    state.hot_level = 0
    state.path = { 4 }
  elseif demo == "select" and frame_count > 2 then
    ui:state("layout").open = true
  end
  shooter:tick()
end

function love.resize(width, height)
  ui:queue_event({ type = "resize", width = width, height = height })
end

function love.mousemoved(x, y, dx, dy)
  if driving() or ui:mouse_blocked() then return end
  if captured() then
    local game = pages.demo_game()
    if game then game:mousemoved(dx, dy) end
    return
  end
  ui:queue_event(lovebackend.pointer_event("pointer_move", x, y))
end

function love.mousepressed(x, y, button)
  if driving() or ui:mouse_blocked() then return end
  if captured() then
    local game = pages.demo_game()
    if game then game:mousepressed(button) end
    return
  end
  ui:queue_event(lovebackend.pointer_event("pointer_down", x, y, button))
end

function love.mousereleased(x, y, button)
  if driving() or ui:mouse_blocked() then return end
  if play.on then
    local game = pages.demo_game()
    if game then game:mousereleased(button) end
    if captured() then return end
  end
  ui:queue_event(lovebackend.pointer_event("pointer_up", x, y, button))
end

-- The cursor left the window, or the window lost focus. Hover is a function of the last pointer position, so
-- without this a window that lost focus keeps hovering whatever was under the cursor when it went away -- and a
-- menu submenu would show for, or act on, a row the cursor is no longer on. `router` parks the pointer off-screen
-- on `pointer_leave`, so nothing is hovered until a real move arrives.
function love.mousefocus(focused)
  if driving() then return end
  if focused then
    -- Re-entry: the pointer was parked on the way out, and the host need not send a move for a cursor that is already
    -- where it is. Ask where it is and seed it, or the window hovers nothing until the pointer crosses a zone.
    local x, y = love.mouse.getPosition()
    ui:queue_event(lovebackend.pointer_event("pointer_move", x, y))
  else
    ui:queue_event({ type = "pointer_leave" })
  end
end

function love.focus(focused)
  if driving() then return end
  if focused then
    local x, y = love.mouse.getPosition()
    ui:queue_event(lovebackend.pointer_event("pointer_move", x, y))
  else
    ui:queue_event({ type = "focus_lost" })
    -- Alt-Tab out of the demo: let go of the mouse and the keys, and wait at the menu.
    if play.on then
      play.menu = true
      local game = pages.demo_game()
      if game then game:release_keys() end
    end
  end
end

function love.wheelmoved(dx, dy)
  if driving() then return end
  local x, y = love.mouse.getPosition()
  ui:queue_event(lovebackend.wheel_event(x, y, dx, dy))
end

function love.touchpressed(id, x, y)
  if driving() then return end
  ui:queue_event(lovebackend.touch_event("touch_down", id, x, y))
end

function love.touchmoved(id, x, y)
  if driving() then return end
  ui:queue_event(lovebackend.touch_event("touch_move", id, x, y))
end

function love.touchreleased(id, x, y)
  if driving() then return end
  ui:queue_event(lovebackend.touch_event("touch_up", id, x, y))
end

function love.keypressed(key, scancode, isrepeat)
  if driving() then return end
  if play.on then
    local game = pages.demo_game()
    if key == "escape" then
      play.menu = not play.menu
      if game then game:release_keys() end
      return
    end
    if captured() then
      if game and not isrepeat then game:keypressed(key) end
      return
    end
  end
  ui:queue_event(lovebackend.key_event(key, isrepeat))
end

function love.keyreleased(key)
  if driving() then return end
  if play.on then
    local game = pages.demo_game()
    if game then game:keyreleased(key) end
  end
end

function love.textinput(content)
  if driving() then return end
  ui:queue_event(lovebackend.text_event(content))
end

-- The development layer: the ` panel (pause, pin, log) and the agent's tools. It is here in
-- every development run and gone from a packaged build (`host.dev` returns nil).
-- The 3D demo and the modules under it reload in place: save a file and the game carries on
-- from the same moment on the new code.
pages.demo_watch(profile, function(report, snapshot)
  -- the whole game at that moment goes to a file, so the moment can be loaded and stepped again
  perf.stuck = perf.stuck + 1
  local path = ".ai-wright/run/artifacts/stuck-" .. perf.stuck .. ".json"
  local file = io.open(path, "wb")
  if file then
    file:write(require("modules.core.json").encode(snapshot))
    file:close()
    report.snapshot = path
  end
  if dev then dev:log("demo", "stuck", report, { level = "warn" }) end
end)

dev = host.dev({ backend = lovebackend, title = "ai-wright gallery",
  state = function()
    return { page = program and program.page, theme = program and program.theme, message = program and program.message,
      playing = play.on, demo3d = (program and (program.page == 9 or play.on)) and pages.demo_state() or nil }
  end,
  pause = function(on) if program then program.paused = on end end,
  reload = {
    all = true,
    watch = { "modules/demo3d/", "modules/3d/", "modules/core/sheet.lua" },
    rebuild = function() pages.demo_reload() end,
  } })
