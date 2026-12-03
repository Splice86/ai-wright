-- The admin exit: the corner gesture, the PIN, the lockout; and the PIN entry screen on the headless backend.
local Admin = require("modules.kiosk.admin")
local Pin = require("modules.kiosk.pin")
local Testkit = require("modules.core.dev.testkit")

local W, H = 800, 480

local function taps(admin, n, x, y, start, step)
  local result
  for i = 1, n do result = admin:tap(x, y, W, H, start + (i - 1) * (step or 0.2)) end
  return result
end

-- The PIN entry as the adapter draws it: program = { value, message, first, action }.
local function pin_screen(program)
  return Testkit.screen(function(ui, state)
    local action, value = Pin.draw(ui, { value = state.value, message = state.message, first = state.first })
    state.first = false
    state.value = value
    if action then state.action = action end
  end, { program = program or { value = "", first = true }, width = W, height = H })
end

return function(t)
  t.test("five taps in the corner within three seconds open the PIN entry", function()
    local admin = Admin.new({ corner = "top_left", taps = 5, within = 3, pin = "2468" })
    t.eq(taps(admin, 4, 10, 10, 0), nil)
    t.eq(admin:state(), "locked")
    t.eq(admin:tap(10, 10, W, H, 0.8), "pin")
    t.eq(admin:state(), "pin")
    t.eq(admin:may_quit(), false, "the gesture alone is not enough")
  end)

  t.test("taps too slow, or broken by a tap elsewhere, start again", function()
    local admin = Admin.new({ taps = 5, within = 3, pin = "1" })
    t.eq(taps(admin, 5, 10, 10, 0, 1), nil, "five taps over four seconds")
    admin = Admin.new({ taps = 5, within = 3, pin = "1" })
    taps(admin, 3, 10, 10, 0)
    admin:tap(400, 240, W, H, 0.7)
    t.eq(taps(admin, 4, 10, 10, 0.8), nil, "the middle tap reset the count")
    t.eq(admin:tap(10, 10, W, H, 1.8), "pin")
  end)

  t.test("each corner is its own square", function()
    local admin = Admin.new({ corner = "bottom_right", size = 96, pin = "1" })
    t.eq(admin:in_corner(W - 1, H - 1, W, H), true)
    t.eq(admin:in_corner(W - 97, H - 1, W, H), false)
    t.eq(admin:in_corner(10, 10, W, H), false)
    t.eq(Admin.new({ corner = "top_right", pin = "1" }):in_corner(W - 5, 5, W, H), true)
    t.eq(Admin.new({ corner = "bottom_left", pin = "1" }):in_corner(5, H - 5, W, H), true)
    t.eq(pcall(Admin.new, { corner = "middle", pin = "1" }), false)
    t.eq(pcall(Admin.new, {}), false, "a pin (or pin = false) must be given")
  end)

  t.test("the right PIN unlocks; a wrong one says so", function()
    local admin = Admin.new({ pin = "2468" })
    taps(admin, 5, 1, 1, 0)
    local ok, why = admin:submit("1111", 2)
    t.eq(ok, false); t.eq(why, "wrong pin"); t.eq(admin.message, "Wrong PIN.")
    t.eq(admin:submit("2468", 3), true)
    t.eq(admin:state(), "unlocked")
    t.eq(admin:may_quit(), true)
  end)

  t.test("three wrong PINs lock it out, even for the right one, until the lockout ends", function()
    local admin = Admin.new({ pin = "2468", attempts = 3, lockout = 60 })
    taps(admin, 5, 1, 1, 0)
    admin:submit("0", 1); admin:submit("0", 2)
    local ok, why = admin:submit("0", 3)
    t.eq(why, "locked out")
    ok, why = admin:submit("2468", 10)
    t.eq(ok, false); t.eq(why, "locked out")
    t.contains(admin.message, "Try again in 53 s")
    t.eq(admin:submit("2468", 64), true)
  end)

  t.test("a PIN entry left alone closes; typing keeps it open; cancel closes it", function()
    local admin = Admin.new({ pin = "1", pin_timeout = 30 })
    taps(admin, 5, 1, 1, 0)
    admin:touched(20)
    t.eq(admin:update(45), false)
    t.eq(admin:update(50), true)
    t.eq(admin:state(), "locked")
    taps(admin, 5, 1, 1, 60)
    admin:cancel()
    t.eq(admin:state(), "locked")
    t.eq(select(2, admin:submit("1", 70)), "not asked")
  end)

  t.test("pin = false: the gesture alone unlocks", function()
    local admin = Admin.new({ pin = false })
    t.eq(taps(admin, 5, 1, 1, 0), "unlocked")
    t.eq(admin:may_quit(), true)
    admin:lock()
    t.eq(admin:may_quit(), false)
  end)

  t.test("press everything on the PIN entry", function()
    local result = Testkit.exercise(pin_screen())
    t.ok(result.ok, result.message)
    t.eq(result.unnamed, 0)
  end)

  t.test("press everything on the PIN entry with a finger", function()
    local result = Testkit.exercise(pin_screen(), { touch = true })
    t.ok(result.ok, result.message)
  end)

  t.test("the PIN entry focuses its field, masks it, and the number pad types into it", function()
    local screen = pin_screen()
    screen.frame(2)
    t.eq(screen.ui.focus, "kiosk:pin")
    t.ok(screen.bot:find("#osk:key:2"), "the on-screen number pad is up")
    for _, digit in ipairs({ "2", "4", "6", "8" }) do
      screen.bot:tap("#osk:key:" .. digit)
      screen.frame(1)
    end
    t.eq(screen.program.value, "2468")
    local node = screen.bot:find("#kiosk:pin")
    t.ok(node.value ~= "2468", "the field does not publish the PIN")
    screen.bot:tap("#kiosk:pin:ok")
    screen.frame(1)
    t.eq(screen.program.action, "submit")
  end)

  t.test("Cancel and Escape cancel", function()
    local screen = pin_screen()
    screen.frame(2)
    screen.bot:click("#kiosk:pin:cancel")
    screen.frame(1)
    t.eq(screen.program.action, "cancel")
    screen = pin_screen()
    screen.frame(2)
    screen.bot:key("escape")
    screen.frame(2)
    t.eq(screen.program.action, "cancel")
  end)

  t.test("the message shows under the title", function()
    local screen = pin_screen({ value = "", first = true, message = "Wrong PIN." })
    screen.frame(1)
    local found = false
    for _, op in ipairs(screen.backend.log) do
      if op.op == "print" and op.text == "Wrong PIN." then found = true end
    end
    t.ok(found, "the message was drawn")
  end)
end
