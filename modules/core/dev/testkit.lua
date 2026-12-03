-- A tiny test harness that runs in the program or in a worker thread.
--
-- It is deliberately the same shape as modules/core/spec/run.lua's `t`:
--   t.test(name, fn); t.eq(actual, expected, message); t.ok(value, message);
--   t.near(actual, expected, epsilon, message); t.contains(haystack, needle); t.skip(reason)
--
-- A suite is a module that returns function(t). It can require anything the program can
-- require; on a worker thread it must not touch graphics, audio, or the main-thread
-- LÖVE callbacks. That is what lets a logic suite run while the program keeps drawing.
--
-- A screen is testable the same way: `Testkit.screen(build)` draws it on the headless
-- backend and hands back a bot, so a suite clicks, types and asserts by id with no window.
local Testkit = {}

local SKIP = {}

local function show(value)
  if type(value) == "string" then return string.format("%q", value) end
  return tostring(value)
end

--- Run a suite function and return a report:
--- { ok, name, passed, failed, skipped, cases = { {name, ok, error, skipped}... }, ms }
--- opts.name, opts.clock, opts.each(case_name) (called before each case; its errors are ignored)
function Testkit.run(suite, opts)
  opts = opts or {}
  local start = opts.clock and opts.clock() or (love and love.timer and love.timer.getTime and love.timer.getTime()) or os.time()
  local report = { name = opts.name or "suite", passed = 0, failed = 0, skipped = 0, cases = {} }
  local pending_skip = nil
  local current = "?"

  local function settle_skip(name, error_message)
    report.skipped = report.skipped + 1
    report.cases[#report.cases + 1] = { name = name, ok = true, skipped = true, error = error_message }
  end

  local t = {}
  function t.skip(reason)
    if type(reason) ~= "string" or reason == "" then error("t.skip needs a reason", 2) end
    pending_skip = reason
    error(SKIP, 0)
  end
  function t.test(name, fn)
    current = tostring(name)
    if opts.each then pcall(opts.each, current) end
    local ok, err = xpcall(fn, function(e)
      if e == SKIP then return e end
      return tostring(e)
    end)
    if ok then
      if pending_skip then
        settle_skip(current, pending_skip)
      else
        report.passed = report.passed + 1
        report.cases[#report.cases + 1] = { name = current, ok = true }
      end
    elseif err == SKIP then
      settle_skip(current, pending_skip or "skipped")
    else
      report.failed = report.failed + 1
      report.cases[#report.cases + 1] = { name = current, ok = false, error = tostring(err) }
    end
    pending_skip = nil
  end
  function t.eq(actual, expected, message)
    if actual ~= expected then
      error((message and (message .. ": ") or "") .. "expected " .. show(expected) .. ", got " .. show(actual), 2)
    end
  end
  function t.near(actual, expected, epsilon, message)
    epsilon = epsilon or 1e-6
    if type(actual) ~= "number" or math.abs(actual - expected) > epsilon then
      error((message and (message .. ": ") or "") .. "expected " .. show(expected) .. " +/- " .. epsilon
        .. ", got " .. show(actual), 2)
    end
  end
  function t.ok(value, message)
    if not value then error(message or "expected a truthy value", 2) end
  end
  function t.contains(haystack, needle, message)
    if type(haystack) ~= "string" or not haystack:find(tostring(needle), 1, true) then
      error((message and (message .. ": ") or "") .. "expected " .. show(haystack) .. " to contain " .. show(needle), 2)
    end
  end

  local ok, err = xpcall(function() suite(t) end, function(e)
    if e == SKIP then return e end
    return tostring(e)
  end)
  if not ok and err ~= SKIP then
    report.failed = report.failed + 1
    report.cases[#report.cases + 1] = { name = current, ok = false, error = "suite: " .. tostring(err) }
  end
  local finish = opts.clock and opts.clock() or (love and love.timer and love.timer.getTime and love.timer.getTime()) or os.time()
  report.ms = math.max(0, (finish - start) * 1000)
  report.ok = report.failed == 0 and #report.cases > 0
  return report
end

--- A headless screen for interface suites: the stub backend, a `Ui` and an automation bot.
--- No window and no GPU, so it runs on a worker thread and under `love . --test`.
---
---   local screen = Testkit.screen(function(ui, program) View.draw(ui, ui:root(), program) end,
---     { program = { value = 3 } })
---   screen.bot:click("#dev:plus")
---   t.eq(screen.program.value, 4)
---   t.ok(screen.bot:check("#dev:name", { value = "commander" }))
---
--- `build(ui, program)` is called once per frame between begin_frame and end_frame, exactly as
--- the window does it. Input goes through the same queue a person's does. The stub measures
--- text in fixed character cells (`char_width`, `line_height`), so layout is deterministic;
--- what a frame *looks* like still needs a real screenshot.
---
--- opts: program, width, height, scale, palette, platform, clock, dt, char_width, line_height
--- Returns { ui, backend, bot, program, frame = function(count) }.
-- Deprecated names on a screen, read and written through to the new ones (`screen.app` is `screen.program`).
local SCREEN_OLD_NAMES = { app = "program" }  -- deprecated -> current
local SCREEN_ALIASES = {
  __index = function(screen, key)
    local name = SCREEN_OLD_NAMES[key]
    if name then return rawget(screen, name) end
  end,
  __newindex = function(screen, key, value) rawset(screen, SCREEN_OLD_NAMES[key] or key, value) end,
}

function Testkit.screen(build, opts)
  assert(type(build) == "function", "Testkit.screen needs a build(ui, program) function")
  opts = opts or {}
  local backend = require("modules.core.backend")
  local theme = require("modules.core.theme")
  local Ui = require("modules.core")
  local automation = require("modules.core.automation")
  local width, height = opts.width or 960, opts.height or 600
  local stub = backend.stub({
    width = width, height = height,
    char_width = opts.char_width or 8, line_height = opts.line_height or 16,
  })
  local ui = Ui.new({
    backend = stub,
    theme = theme.build({ backend = stub, font = false, scale = opts.scale or 1, palette = opts.palette }),
    width = width, height = height,
    platform = opts.platform or "linux",
    clock = opts.clock,
  })
  local program = opts.program
  if program == nil then program = opts.app end  -- opts.app: the deprecated name of opts.program
  local screen = setmetatable({ ui = ui, backend = stub, program = program or {} }, SCREEN_ALIASES)
  screen.bot = automation.new({
    ui = ui, dt = opts.dt,
    build = function() build(ui, screen.program) end,
  })
  function screen.frame(count)
    screen.bot:step(count or 1)
    return screen
  end
  return screen
end

-- The id of the open layer a control was drawn in, or nil when it is on the base surface.
local function layer_holding(ui, id)
  for index = #ui.layers, 1, -1 do
    for _, zone in ipairs(ui.layers[index].zones or {}) do
      if zone.id == id then return ui.layers[index].id end
    end
  end
  return nil
end

-- The ids a person can reach now: everything, or only what is in and above the topmost
-- capturing layer (an open dialog). nil means everything.
local function reachable(ui)
  local from = nil
  for index = #ui.layers, 1, -1 do
    local layer = ui.layers[index]
    if layer.capture and not layer.ambient then from = index break end
  end
  if not from then return nil end
  local ids = {}
  for index = from, #ui.layers do
    for _, zone in ipairs(ui.layers[index].zones or {}) do ids[zone.id] = true end
  end
  return ids
end

-- The topmost capturing layer, the one a person is in (an ambient layer, the on-screen
-- keyboard, is above it but is not where they are). nil on the base surface.
local function top_capture(ui)
  for index = #ui.layers, 1, -1 do
    local layer = ui.layers[index]
    if layer.capture and not layer.ambient then return layer end
  end
  return nil
end

-- Half a pixel either way is rounding, not a fault.
local SLACK = 0.5

local function inside_rect(inner, outer)
  return inner.x >= outer.x - SLACK and inner.y >= outer.y - SLACK
    and inner.x + inner.w <= outer.x + outer.w + SLACK and inner.y + inner.h <= outer.y + outer.h + SLACK
end

local function overlapping(a, b)
  return a.x < b.x + b.w - SLACK and b.x < a.x + a.w - SLACK
    and a.y < b.y + b.h - SLACK and b.y < a.y + a.h - SLACK
end

local function describe_node(node)
  return string.format("%s %q (#%s)", tostring(node.role), tostring(node.label or ""), tostring(node.id))
end

-- What on the screen now a person would trip over, as faults: { kind, id, label, other, message }.
-- Only controls count (something to press, set or focus), and only against controls of the same
-- layer: a dialog over a page is meant to cover it. One control drawn wholly inside another is
-- a part of it (a tab in its strip, a close button on a tab, a row in a list), not an overlap;
-- two that partly cover each other are, since a press near the shared edge reaches one of them
-- by accident.
local function layout_faults(ui, nodes)
  local holder = {}
  for _, layer in ipairs(ui.layers) do
    for _, zone in ipairs(layer.zones or {}) do holder[zone.id] = layer end
  end
  local window = ui:root()
  local minimum = ui.theme.min_target or 0
  local controls, seen = {}, {}
  for _, node in ipairs(nodes) do
    if node.id ~= nil and not seen[node.id] and (node.focusable or #node.actions > 0)
      and node.rect and node.rect.w > 0 and node.rect.h > 0 then
      seen[node.id] = true
      controls[#controls + 1] = node
    end
  end
  local faults = {}
  local function add(kind, node, message, other)
    faults[#faults + 1] = { kind = kind, id = node.id, label = node.label, other = other and other.id,
      rect = node.rect, message = message }
  end
  for _, node in ipairs(controls) do
    local r = node.rect
    local layer = holder[node.id]
    if not inside_rect(r, window) then
      add("outside", node, string.format("%s at %g,%g %gx%g is outside the %gx%g window", describe_node(node),
        r.x, r.y, r.w, r.h, window.w, window.h))
    elseif layer and layer.rect and not inside_rect(r, layer.rect) then
      add("outside", node, string.format("%s at %g,%g %gx%g is outside its layer %s", describe_node(node),
        r.x, r.y, r.w, r.h, tostring(layer.id)))
    end
    if math.min(r.w, r.h) < minimum - SLACK then
      add("small", node, string.format("%s is %gx%g, under the theme's minimum target of %g", describe_node(node),
        r.w, r.h, minimum))
    end
    if node.truncated then
      add("truncated", node, string.format("%s is drawn cut short", describe_node(node)))
    end
  end
  for i = 1, #controls do
    local a = controls[i]
    for j = i + 1, #controls do
      local b = controls[j]
      if holder[a.id] == holder[b.id] and overlapping(a.rect, b.rect)
        and not inside_rect(a.rect, b.rect) and not inside_rect(b.rect, a.rect) then
        add("overlap", a, describe_node(a) .. " overlaps " .. describe_node(b), b)
      end
    end
  end
  return faults
end

-- What a person could see changed: every node's id, role, label, value, disabled and selected state, in
-- order, then the open layers. Rects are left out, so an animation settling is not a change --
-- except for a drag, whose whole point may be to move or resize something.
local function screen_print(ui, nodes, geometry)
  local parts = {}
  for _, node in ipairs(nodes) do
    parts[#parts + 1] = table.concat({ tostring(node.id), tostring(node.role), tostring(node.label),
      tostring(node.value), tostring(node.disabled), tostring(node.selected) }, "\1")
    if geometry and node.rect then
      parts[#parts + 1] = node.rect.x .. "," .. node.rect.y .. "," .. node.rect.w .. "," .. node.rect.h
    end
  end
  parts[#parts + 1] = "layers"
  for _, layer in ipairs(ui.layers) do parts[#parts + 1] = tostring(layer.id) end
  return table.concat(parts, "\2")
end

-- The program's data, deeply and in a stable order. Functions are the same function as far as this
-- is concerned (a closure made each frame is not a change); cycles and depth are bounded.
local function data_print(value, depth, seen, out)
  local kind = type(value)
  if kind ~= "table" then
    if kind == "function" then out[#out + 1] = "fn"
    elseif kind == "string" then out[#out + 1] = string.format("%q", value)
    else out[#out + 1] = tostring(value) end
    return
  end
  if seen[value] or depth > 12 or #out > 20000 then out[#out + 1] = "^" return end
  seen[value] = true
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b)
    if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then return a < b end
    return type(a) < type(b)
  end)
  out[#out + 1] = "{"
  for _, key in ipairs(keys) do
    out[#out + 1] = tostring(key) .. "="
    data_print(value[key], depth + 1, seen, out)
  end
  out[#out + 1] = "}"
  seen[value] = nil
end

local function program_print(program)
  local out = {}
  data_print(program, 0, {}, out)
  return table.concat(out, ",")
end

--- Press everything. Walk a screen's controls and perform every action each one
--- advertises (press, set a value, step up and down, focus), re-reading the screen after
--- each one, and report the first thing that raises.
---
---   local screen = Testkit.screen(build, { program = program })
---   local result = Testkit.exercise(screen)
---   t.ok(result.ok, result.message)
---
--- This is the test that needs no knowledge of the screen: it finds the close button that
--- crashes when the last tab goes, the list that breaks when it is emptied, the handler
--- that assumes something was selected. Every screen should have one. It proves the screen
--- does not *fail*; what the screen should *do* still needs its own cases.
---
--- opts.rounds: passes over the screen (default 2; state changed by one pass is pressed
---   again by the next), opts.max_actions (default 500),
--- opts.skip(node) -> true: leave a control alone (Quit, Delete everything),
--- opts.text: what is typed into text boxes (default "Abc 12"),
--- opts.keys: keys pressed between passes (default tab, escape),
--- opts.check(screen) -> nil | false, reason: an invariant that must hold after every action.
--- Built in: a control marked `closes` (a dialog's Cancel) must close the layer it is in. When
---   an action opens such a layer, its Cancel is pressed at once, before anything is typed into it,
---   and the action that opened it is repeated so the rest of it is still pressed.
--- opts.touch = true: press with a finger tap instead of a mouse click (is every control
---   usable by touch alone?).
--- opts.dead = "fail": a dead control (below) is a failure, not only a report.
--- Beyond its role's actions, a zone that offers a context menu (`context_menu` in the semantic
---   tree) is right-clicked (long-pressed with opts.touch) as the action "context", and a
---   `draggable` one is dragged a short way (the theme's `space.xl` right and down) as "drag".
--- Every registered `ui:shortcut` is pressed once a pass, after the pass's keys, as the action
---   "press" on a node { id = "shortcut:<binding>", role = "shortcut", label = <binding> }:
---   opts.skip sees that node, and opts.skip_shortcut(binding) -> true leaves one alone (Quit).
--- Layout, built in: after the first frame and after every action, each control is checked
---   against the others of its layer. `layout` lists each fault once, as { kind, id, label,
---   other, rect, message }: "overlap" (two controls partly covering each other; one wholly
---   inside another is a part of it, a row in its list, and is fine), "outside" (past the
---   window, or past its layer's rect), "small" (under the theme's `min_target` either way),
---   "truncated" (its label drawn ellipsized: widgets mark the zone `truncated`).
---   opts.layout = "fail" fails on the first one.
--- Keyboard, built in: whenever an action opens a capturing layer, and once after the last pass,
---   Tab is pressed from no focus until focus comes round again (at most opts.tab_limit times,
---   default twice the focusable controls plus four). Focus landing outside an open capturing
---   layer fails; Escape must then close a layer an action opened (it fails unless every
---   control in it is skipped; a layer open from the first frame is the screen itself, which
---   its caller closes), and the action that opened it is repeated. Focusable controls Tab never reached
---   are listed in `unreachable`.
--- Returns { ok, actions, controls, message, error = { id, role, label, action, message },
---   unnamed = n, dead = { {id, label}... }, unreachable = { {id, label}... }, layout = { fault... },
---   shortcuts = n (bindings pressed) }: `unnamed` counts controls that have a role but no
---   id, which nothing can drive. `dead` lists controls whose every press (and set, step) changed
---   nothing a person or the program could tell: not a node's id, label, value or disabled state, not
---   the open layers, not the focus (beyond moving to the control itself), not `screen.program`. A
---   control meant to do nothing visible is left out with `skip`.
function Testkit.exercise(screen, opts)
  opts = opts or {}
  local bot = screen.bot
  local result = { ok = true, actions = 0, controls = 0, unnamed = 0, log = {}, dead = {}, unreachable = {},
    layout = {}, shortcuts = 0 }
  local layout_seen, layout_print = {}, nil
  -- Per control acted on: did any of its actions (other than focus) change anything?
  local effects, effect_order = {}, {}
  local seen_controls = {}
  local limit = opts.max_actions or 500
  local text = opts.text or "Abc 12"

  local function fail(node, action, message)
    result.ok = false
    result.error = { id = node and node.id, role = node and node.role, label = node and node.label,
      action = action, message = tostring(message) }
    result.message = string.format("%s on %s %q (#%s) failed: %s", tostring(action), tostring(node and node.role or "screen"),
      tostring(node and node.label or ""), tostring(node and node.id or "?"), tostring(message))
    return result
  end

  local function guarded(node, action, fn)
    local ok, err = xpcall(fn, function(e) return debug.traceback(tostring(e), 2) end)
    if not ok then return fail(node, action, err) end
    if opts.check then
      local fine, why = opts.check(screen)
      if fine == false then return fail(node, action, "check failed: " .. tostring(why)) end
    end
    return nil
  end

  -- The layout faults on the screen now that were not seen before; `node` and `action` are what
  -- was just done, for the failure message when opts.layout = "fail".
  local function check_layout(node, action)
    local nodes = bot:nodes()
    local parts = {}
    for _, item in ipairs(nodes) do
      local r = item.rect
      parts[#parts + 1] = string.format("%s:%s:%s:%s:%s:%s", tostring(item.id), r.x, r.y, r.w, r.h, tostring(item.truncated))
    end
    for _, layer in ipairs(screen.ui.layers) do parts[#parts + 1] = tostring(layer.id) end
    local print_ = table.concat(parts, ";")
    if print_ == layout_print then return nil end
    layout_print = print_
    for _, fault in ipairs(layout_faults(screen.ui, nodes)) do
      local key = fault.kind .. "\0" .. tostring(fault.id) .. "\0" .. tostring(fault.other)
      if not layout_seen[key] then
        layout_seen[key] = true
        fault.after = action and (action .. " #" .. tostring(node and node.id)) or "the first frame"
        result.layout[#result.layout + 1] = fault
        if opts.layout == "fail" then
          return fail(node, action or "first frame", "layout: " .. fault.message)
        end
      end
    end
    return nil
  end

  -- One action on one control, through the path a person uses, then the check that a control
  -- marked `closes` (Cancel, Close) really closed the layer it was in.
  local function perform(node, action)
    result.actions = result.actions + 1
    result.log[#result.log + 1] = action .. " #" .. tostring(node.id)
    local closing = action == "press" and node.closes and layer_holding(screen.ui, node.id) or nil
    local judged = action ~= "focus"
    local before_screen, before_program, before_focus
    if judged then
      before_screen = screen_print(screen.ui, bot:nodes(), action == "drag")
      before_program = program_print(screen.program)
      before_focus = screen.ui.focus
    end
    local failed = guarded(node, action, function()
      local selector = "#" .. tostring(node.id)
      if action == "press" and opts.touch then bot:tap(selector)      -- a finger, not a mouse
      elseif action == "press" then bot:click(selector)               -- the pointer path a person uses
      elseif action == "set_value" then bot:action(selector, "set_value", text)
      elseif action == "focus" then bot:focus(selector)
      elseif action == "context" and opts.touch then bot:long_press(selector)
      elseif action == "context" then bot:click(selector, { button = 2 })
      elseif action == "drag" then
        -- A short way, and still in the window: far enough to be a drag, not across the screen.
        local r, root = node.rect, screen.ui:root()
        local reach = screen.ui.theme.space.xl
        local to = { x = math.min(r.x + r.w / 2 + reach, root.x + root.w - 1),
          y = math.min(r.y + r.h / 2 + reach, root.y + root.h - 1) }
        if opts.touch then bot:touch_drag(selector, to) else bot:drag(selector, to) end
      else bot:action(selector, action) end
      bot:step(2)
    end)
    if failed then return failed end
    if judged then
      local focus_now = screen.ui.focus
      local changed = (focus_now ~= before_focus and focus_now ~= node.id)
        or screen_print(screen.ui, bot:nodes(), action == "drag") ~= before_screen or program_print(screen.program) ~= before_program
      local effect = effects[node.id]
      if not effect then
        effect = { node = node, changed = false }
        effects[node.id] = effect
        effect_order[#effect_order + 1] = node.id
      end
      effect.changed = effect.changed or changed
    end
    if closing and screen.ui:layer_open(closing) then
      return fail(node, action, "it closes its layer, but layer " .. tostring(closing) .. " is still open")
    end
    return check_layout(node, action)
  end

  -- What the exercise does to a node: its role's actions, then a right click and a drag when
  -- it offers them.
  local function actions_of(node)
    if not node.context_menu and not node.draggable then return node.actions end
    local list = {}
    for _, name in ipairs(node.actions) do list[#list + 1] = name end
    if node.context_menu then list[#list + 1] = "context" end
    if node.draggable then list[#list + 1] = "drag" end
    return list
  end

  -- Every registered accelerator, by the key chord a person presses.
  local input = require("modules.core.input")
  local function press_shortcuts()
    local ui = screen.ui
    for _, binding in ipairs(ui.shortcut_order or {}) do
      local node = { id = "shortcut:" .. tostring(binding), role = "shortcut", label = tostring(binding),
        actions = { "press" } }
      if ui.shortcuts[binding] and not (opts.skip_shortcut and opts.skip_shortcut(binding))
        and not (opts.skip and opts.skip(node)) then
        local parsed = input.binding(binding)
        local mods = {}
        for name in pairs(parsed.mods) do mods[name == "mod" and (ui.mod_key or "ctrl") or name] = true end
        result.actions = result.actions + 1
        result.shortcuts = result.shortcuts + 1
        result.log[#result.log + 1] = "press #" .. node.id
        local failed = guarded(node, "press", function() bot:key(parsed.key, mods); bot:step(2) end)
        if failed then return failed end
      end
    end
    return nil
  end

  local function usable(node)
    return node.id ~= nil and not node.disabled and not (opts.skip and opts.skip(node))
  end

  -- Tab from no focus through what the keyboard can reach now, then Escape out of the top
  -- capturing layer. Returns a failure, or nil and whether Escape closed a layer.
  local unreachable_seen = {}
  local function walk_keys(escape)
    local ui = screen.ui
    local top = top_capture(ui)
    local nodes
    local failed = guarded(nil, "reading the screen", function() nodes = bot:nodes() end)
    if failed then return failed end
    local by_id = {}
    for _, node in ipairs(nodes) do if node.id ~= nil then by_id[node.id] = by_id[node.id] or node end end
    -- Where focus may be while `top` is open: its zones and those of anything above it.
    local inside = reachable(ui)
    local keyed = top and top.keyboard and {} or nil
    if keyed then for _, zone in ipairs(top.zones) do keyed[zone.id] = true end end
    local wanted, listed = {}, {}
    for _, node in ipairs(nodes) do
      if node.id ~= nil and node.focusable and not node.disabled and not listed[node.id]
        and (keyed == nil or keyed[node.id]) then
        listed[node.id] = true
        wanted[#wanted + 1] = node
      end
    end
    failed = guarded(nil, "focus nothing", function() ui:focus_on(nil); bot:step(1) end)
    if failed then return failed end
    local reached, previous = {}, nil
    for _ = 1, opts.tab_limit or (#wanted * 2 + 4) do
      failed = guarded(nil, "key tab", function() bot:key("tab") end)
      if failed then return failed end
      local now = ui.focus
      if now == nil or now == previous or reached[now] then break end
      if inside and not inside[now] then
        return fail(by_id[now] or { id = now }, "key tab",
          "focus moved behind the open layer " .. tostring(top and top.id))
      end
      reached[now] = true
      previous = now
    end
    for _, node in ipairs(wanted) do
      if not reached[node.id] and not unreachable_seen[node.id] then
        unreachable_seen[node.id] = true
        result.unreachable[#result.unreachable + 1] = { id = node.id, label = node.label }
      end
    end
    if not top or not escape then return nil, false end
    -- Escape is the way out of a layer; one whose every control is skipped may be one nobody
    -- should leave by accident (the dev panel's own pause, a lock screen).
    local all_skipped = true
    for _, node in ipairs(nodes) do
      if usable(node) and #actions_of(node) > 0 and layer_holding(ui, node.id) == top.id then all_skipped = false break end
    end
    failed = guarded(nil, "key escape", function() bot:key("escape"); bot:step(2) end)
    if failed then return failed end
    if ui:layer_open(top.id) then
      if all_skipped then return nil, false end
      return fail({ id = top.id, role = "layer", label = top.id }, "key escape", "the layer is still open")
    end
    return nil, true
  end

  local failed = guarded(nil, "first frame", function() bot:step(2) end)
  if failed then return failed end
  failed = check_layout(nil, nil)
  if failed then return failed end
  local first_layers = {}
  for _, layer in ipairs(screen.ui.layers) do first_layers[layer.id] = true end

  -- Layers whose Cancel has been pressed the moment they opened, before anything was typed into
  -- them: a Cancel that validates the empty form is found there, not after the fields are filled.
  local cancelled_fresh = {}
  local walked = {}       -- layers Tab and Escape have been tried in
  local last = nil        -- the last action, and the layers it opened: { node, action, opened = { [id] = true } }
  local function layer_ids()
    local ids = {}
    for _, layer in ipairs(screen.ui.layers) do ids[layer.id] = true end
    return ids
  end

  for _ = 1, opts.rounds or 2 do
    local done = {}
    while result.actions < limit do
      -- Read the screen again every time: the last action may have added or removed controls.
      local nodes
      failed = guarded(nil, "reading the screen", function() nodes = bot:nodes() end)
      if failed then return failed end
      local fresh = nil
      -- Only a layer the last action opened, which repeating that action opens again.
      for _, node in ipairs(last and nodes or {}) do
        if node.closes and usable(node) and #node.actions > 0 then
          local layer = layer_holding(screen.ui, node.id)
          if layer and last.opened[layer] and not cancelled_fresh[layer] then
            fresh = node; cancelled_fresh[layer] = true break
          end
        end
      end
      -- A capturing layer the last action opened, not yet walked with the keyboard.
      local to_walk = nil
      if not fresh and last then
        local top = top_capture(screen.ui)
        if top and last.opened[top.id] and not walked[top.id] then to_walk = top end
      end
      if fresh then
        failed = perform(fresh, "press")
        if failed then return failed end
        -- Open it again the way it was opened, so its fields and buttons are pressed too.
        failed = perform(last.node, last.action)
        if failed then return failed end
        -- `last` stays: the layer is open again and may still need its keyboard walk.
      elseif to_walk then
        walked[to_walk.id] = true
        local closed
        failed, closed = walk_keys(true)
        if failed then return failed end
        if closed then
          failed = perform(last.node, last.action)
          if failed then return failed end
        end
        last = nil
      else
        local target, action = nil, nil
        -- Under an open dialog, only the dialog: a press beneath it reaches nothing, and would be
        -- counted as done when it was never tried.
        local open = reachable(screen.ui)
        result.unnamed = 0
        for _, node in ipairs(nodes) do
          if node.id == nil then
            if #actions_of(node) > 0 then result.unnamed = result.unnamed + 1 end
          elseif usable(node) and (open == nil or open[node.id]) then
            if not seen_controls[node.id] then
              seen_controls[node.id] = true
              result.controls = result.controls + 1
            end
            for _, name in ipairs(actions_of(node)) do
              if not done[tostring(node.id) .. "\0" .. name] then target, action = node, name break end
            end
          end
          if target then break end
        end
        if not target then break end
        done[tostring(target.id) .. "\0" .. action] = true
        local before = layer_ids()
        failed = perform(target, action)
        if failed then return failed end
        last = { node = target, action = action, opened = {} }
        for layer in pairs(layer_ids()) do
          if not before[layer] then last.opened[layer] = true end
        end
      end
    end
    for _, key in ipairs(opts.keys or { "tab", "escape" }) do
      result.actions = result.actions + 1
      failed = guarded(nil, "key " .. key, function() bot:key(key); bot:step(2) end)
      if failed then return failed end
    end
    failed = press_shortcuts()
    if failed then return failed end
  end
  -- A layer open since the first frame is the screen itself (a PIN pad, a dialog under test):
  -- closing it is its caller's business, so Escape is held only to layers an action opened.
  local top = top_capture(screen.ui)
  failed = walk_keys(top ~= nil and not first_layers[top.id])
  if failed then return failed end
  for _, id in ipairs(effect_order) do
    local effect = effects[id]
    if not effect.changed then result.dead[#result.dead + 1] = { id = id, label = effect.node.label } end
  end
  if opts.dead == "fail" and #result.dead > 0 then
    local node = effects[result.dead[1].id].node
    return fail(node, "press", "it changed nothing (" .. #result.dead .. " dead control"
      .. (#result.dead == 1 and "" or "s") .. ")")
  end
  return result
end

--- The same exercise in the conditions a person may meet the screen in: a small window, a
--- display at scale 2, and every built-in palette. A layout that only fits the size it was
--- written at, or a control that only works in the dark theme, shows up here.
---
---   local report = Testkit.variants(function(screen_opts)
---     return Testkit.screen(draw, { width = screen_opts.width, height = screen_opts.height,
---       scale = screen_opts.scale, palette = screen_opts.palette, program = fresh_program() })
---   end, { width = 960, height = 600, exercise = { rounds = 2 } })
---   t.ok(report.ok, report.message)
---
--- `make(variant)` builds a fresh screen for each variant (fresh program state too: one variant
--- must not inherit another's presses); `variant` is { name, width, height, scale, palette },
--- ready to pass to `Testkit.screen`, so the screen must lay itself out in that size.
--- opts.width, opts.height: the window the screen was designed for (default 960x600).
--- opts.small = { width, height }: the small window (default 640x400).
--- opts.scale: the high-density scale (default 2), in a window that many times larger.
--- opts.palettes: palette names (default every one in `theme.palettes`, sorted).
--- opts.exercise: the options for each `Testkit.exercise`.
--- Returns { ok, message, variants = { { name, width, height, scale, palette, result }... } };
--- `message` is the first failing variant's, prefixed with its name: "[small] press on ...".
function Testkit.variants(make, opts)
  assert(type(make) == "function", "Testkit.variants needs a make(variant) -> screen function")
  opts = opts or {}
  local theme = require("modules.core.theme")
  local width, height = opts.width or 960, opts.height or 600
  local small = opts.small or { width = 640, height = 400 }
  local scale = opts.scale or 2
  local list = {
    { name = "small", width = small.width, height = small.height, scale = 1 },
    { name = "scale " .. scale, width = math.floor(width * scale), height = math.floor(height * scale), scale = scale },
  }
  local palettes = opts.palettes
  if not palettes then
    palettes = {}
    for name in pairs(theme.palettes) do palettes[#palettes + 1] = name end
    table.sort(palettes)
  end
  for _, name in ipairs(palettes) do
    list[#list + 1] = { name = "palette " .. name, width = width, height = height, scale = 1, palette = name }
  end
  local report = { ok = true, variants = {} }
  for _, variant in ipairs(list) do
    local built, result
    local ok, err = pcall(function() built = make(variant) end)
    if ok then
      result = Testkit.exercise(built, opts.exercise)
    else
      result = { ok = false, message = "building the screen failed: " .. tostring(err) }
    end
    variant.result = result
    report.variants[#report.variants + 1] = variant
    if not result.ok and report.ok then
      report.ok = false
      report.message = "[" .. variant.name .. "] " .. tostring(result.message)
    end
  end
  return report
end

return Testkit
