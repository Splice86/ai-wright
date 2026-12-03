-- The spec runner. Runs under `love . --spec`, which disables the window and graphics
-- modules: these tests are about logic, and they run over ssh.

local SPECS = {
  "rect_spec",
  "backend_spec",
  "utf8_spec",
  "text_spec",
  "textedit_spec",
  "core_spec",
  "widgets_spec",
  "field_spec",
  "list_spec",
  "menu_spec",
  "dialog_spec",
  "tooltip_spec",
  "tree_spec",
  "select_spec",
  "spinner_spec",
  "image_spec",
  "textlayout_spec",
  "semantics_spec",
  "dnd_spec",
  "ime_spec",
  "a11y_spec",
  "json_spec",
  "view_spec",
  "scroll_area_spec",
  "snapshot_spec",
  "automation_spec",
  "drive_spec",
  "filedialog_spec",
  "datepicker_spec",
  "colorpicker_spec",
  "rich_spec",
  "tabbar_spec",
  "bidi_spec",
  "shaping_spec",
  "bidilayout_spec",
  "text_bidi_spec",
  "dock_spec",
  "propertygrid_spec",
  "zone_audit_spec",
  "cursor_spec",
  "modules_spec",
  "touch_spec",
  "touch_controls_spec",
  "osk_spec",
  "gesture_spec",
  "pan_spec",
  "keyboard_spec",
  "action_spec",
  "a11y_bridge_spec",
  "redraw_spec",
  "crash_spec",
  "safe_run_spec",
  "fileio_spec",
  "log_spec",
  "host_spec",
  "remote_spec",
  "shots_spec",
  "session_spec",
  "procwindow_spec",
  "desktop_spec",
  "windows_spec",
  "loop_spec",
  "syntax_spec",
  "debughook_spec",
}

-- `love . --spec datepicker_spec` runs one suite.
local requested = {}
for _, value in ipairs(arg or {}) do
  if tostring(value):match("_spec$") then requested[#requested + 1] = value end
end

--- Every `*_spec.lua` beside this file that the list above does not already name, in name order.
---
--- The list is an *order*, not an inventory. It exists because a few suites are worth running first, and because
--- a spec that silently stops running is worse than one that fails. What it must not be is a gate: a program that
--- adds `modules/core/spec/its_own_spec.lua` could not get it into the default run without editing a file the toolkit
--- owns -- and in a project that vendors a copy of the toolkit, editing it
--- would make every sync report the copy as stale, over a name.
---
--- So the list is what runs first and discovery is what runs next. A suite already named is not run twice, and
--- a new file runs without anyone being told about it.
---
--- `filesystem` is not one of the modules `--spec` disables (`conf.lua` turns off window, graphics, audio and
--- friends), so the directory can be read with the window closed -- which is the whole point of `--spec`.
local function discover()
  local seen = {}
  for _, name in ipairs(SPECS) do seen[name] = true end
  local ok, items = pcall(love.filesystem.getDirectoryItems, "modules/core/spec")
  if not ok or type(items) ~= "table" then return {} end
  local found = {}
  for _, file in ipairs(items) do
    local name = tostring(file):match("^(.-)%.lua$")
    if name and name:match("_spec$") and not seen[name] then
      seen[name] = true
      found[#found + 1] = name
    end
  end
  table.sort(found)
  return found
end

if #requested > 0 then
  SPECS = requested
else
  for _, name in ipairs(discover()) do SPECS[#SPECS + 1] = name end
end

--- What `t.skip` raises, so the rest of the case does not run. Compared by identity, and never a failure.
local SKIP = {}

local function harness()
  local pass, fail = 0, 0
  local failures = {}
  local skips = {}
  local pending_skip = nil  -- set by t.skip, so a `pcall` that swallows SKIP cannot turn a skip back into a pass
  local current = "?"

  local t = {}

  --- This did not run, and here is why: `if not have_plugin() then t.skip("needs PLUGIN_DIR") end`.
  ---
  --- An early `return` from a case reads as a pass, so a machine without the dependency would report the same number as
  --- one that ran everything. A skip is counted and listed on its own. Inside `t.test` it ends that case; in a suite's
  --- body it ends the suite. A reason is required, so a skip can be acted on.
  function t.skip(reason)
    if type(reason) ~= "string" or reason == "" then error("t.skip needs a reason", 2) end
    pending_skip = reason
    error(SKIP, 0)
  end

  --- The skip the case or suite just took, if it took one, written down under `name`.
  local function settle_skip(name)
    if not pending_skip then return false end
    skips[#skips + 1] = string.format("%s\n    %s", name, pending_skip)
    pending_skip = nil
    io.write("S")
    return true
  end

  function t.test(name, fn)
    current = name
    local ok, err = xpcall(fn, function(e)
      if e == SKIP then return e end
      return tostring(e)
    end)
    if not ok and err ~= SKIP then
      pending_skip = nil
      fail = fail + 1
      failures[#failures + 1] = string.format("%s\n    %s", name, tostring(err))
      io.write("F")
    elseif not settle_skip(name) then
      pass = pass + 1
      io.write(".")
    end
    io.flush()
  end

  local function show(value)
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) == "table" then
      local bits = {}
      for index = 1, math.min(#value, 8) do bits[#bits + 1] = tostring(value[index]) end
      return "{" .. table.concat(bits, ", ") .. "}"
    end
    return tostring(value)
  end

  function t.eq(actual, expected, message)
    if actual ~= expected then
      error((message or "values differ") .. "\n    expected: " .. show(expected)
        .. "\n    actual:   " .. show(actual), 2)
    end
  end

  function t.near(actual, expected, epsilon, message)
    if math.abs((actual or 0) - expected) > (epsilon or 0.001) then
      error((message or "values differ") .. "\n    expected: " .. show(expected)
        .. "\n    actual:   " .. show(actual), 2)
    end
  end

  function t.ok(value, message)
    if not value then error(message or "expected truthy", 2) end
  end

  function t.contains(haystack, needle)
    if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
      error("expected a string containing " .. show(needle) .. ", got " .. show(haystack), 2)
    end
  end

  t.show = show
  return t, function() return pass, fail, failures, skips end, settle_skip
end

return function()
  local t, report, settle_skip = harness()
  local failed_before = 0

  for _, name in ipairs(SPECS) do
    io.write("\n" .. name .. " ")
    io.flush()
    local passed_then, failed_then, _, skips_then = report()
    local counted = passed_then + failed_then + #skips_then
    local ok, spec = pcall(require, "modules.core.spec." .. name)
    if not ok then
      failed_before = failed_before + 1
      print("\n  cannot load: " .. tostring(spec))
    else
      local ok_run, err = xpcall(function() spec(t) end, function(e)
        if e == SKIP then return e end
        return debug.traceback(e)
      end)
      if not ok_run and err ~= SKIP then
        failed_before = failed_before + 1
        print("\n  suite blew up: " .. tostring(err))
      end
      settle_skip(name)
      -- A suite that ran no case and took no skip proved nothing, and its early `return` must not read as a pass.
      local passed_now, failed_now, _, skips_now = report()
      if ok_run and passed_now + failed_now + #skips_now == counted then
        failed_before = failed_before + 1
        print("\n  ran no case and took no t.skip: " .. name)
      end
    end
  end

  local pass, fail, failures, skips = report()
  print("")
  print(string.format("\n%d passed, %d failed, %d skipped", pass, fail + failed_before, #skips))
  for _, failure in ipairs(failures) do print("   " .. failure) end
  for _, skipped in ipairs(skips) do print("   skipped: " .. skipped) end
  love.event.quit((fail + failed_before) == 0 and 0 or 1)
end
