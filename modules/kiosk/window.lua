-- modules/kiosk/window.lua -- which display the panel fills, as a plan, and applying it.
--
--   local plan = Window.plan({ display = "HDMI-A-1" }, Window.displays(love.window))
--   Window.apply(plan, love.window)                     -- or Window.open(opts, love.window): both at once
--
-- `plan` is pure: it takes the list of displays (`{ index, name, width, height }`) and returns the arguments
-- for `love.window.setMode`. `displays` and `apply` take the window module as an argument (`love.window`, or a
-- fake in a test), so nothing here reaches for a global.
--
-- A panel must show *something*: a display that is not found falls back to display 1, and the plan says so
-- (`fallback = true, why = ...`) for the log.
local Window = {}

--- The displays `win` (love.window) reports: { { index, name, width, height }, ... }.
function Window.displays(win)
  local out = {}
  for index = 1, win.getDisplayCount() do
    local width, height = win.getDesktopDimensions(index)
    out[index] = { index = index, name = win.getDisplayName(index), width = width, height = height }
  end
  return out
end

local function find(displays, wanted)
  if wanted == nil then return displays[1] end
  if type(wanted) == "number" then
    for _, d in ipairs(displays) do if d.index == wanted then return d end end
    return nil
  end
  local lower = tostring(wanted):lower()
  for _, d in ipairs(displays) do if d.name == wanted then return d end end
  for _, d in ipairs(displays) do
    if tostring(d.name):lower():find(lower, 1, true) then return d end
  end
  return nil
end

--- opts:
---   display      index (1-based) or name (exact, else a case-insensitive part of it); default 1
---   fullscreen   "desktop" (default: the display's own mode, no mode switch) | "exclusive" | false (a window
---                the size of the display, for a test)
---   vsync        default 1
---   flags        more `setMode` flags, copied as they are
--- Returns { width, height, flags, display, fallback, why } or nil and why (no display at all).
function Window.plan(opts, displays)
  opts = opts or {}
  if not displays or #displays == 0 then return nil, "no display" end
  local chosen = find(displays, opts.display)
  local plan = { fallback = false }
  if not chosen then
    chosen = displays[1]
    plan.fallback = true
    plan.why = "display " .. tostring(opts.display) .. " not found; using 1 (" .. tostring(chosen.name) .. ")"
  end
  local fullscreen = opts.fullscreen
  if fullscreen == nil or fullscreen == true then fullscreen = "desktop" end
  local flags = { display = chosen.index, vsync = opts.vsync or 1, borderless = true, resizable = false }
  if fullscreen then
    flags.fullscreen = true
    flags.fullscreentype = fullscreen
  else
    flags.fullscreen = false
  end
  for key, value in pairs(opts.flags or {}) do flags[key] = value end
  plan.width, plan.height, plan.flags = chosen.width, chosen.height, flags
  plan.display = { index = chosen.index, name = chosen.name }
  return plan
end

--- Apply a plan with `win.setMode`. Returns success.
function Window.apply(plan, win)
  return win.setMode(plan.width, plan.height, plan.flags) and true or false
end

--- Plan and apply. Returns ok, the plan (or why).
function Window.open(opts, win)
  local plan, why = Window.plan(opts, Window.displays(win))
  if not plan then return false, why end
  return Window.apply(plan, win), plan
end

return Window
