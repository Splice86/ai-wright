local Text = require("modules.hud.text")
local Draw = require("modules.hud.draw")
local Terminal = require("modules.hud.terminal")

return function(t)
  t.test("spinning readouts keep their shape and settle on the true value", function()
    local spinning = Text.scramble("33.3943 N", 0.5, 7, 1)
    t.eq(#spinning, 9); t.eq(spinning:sub(1, 4), "33.3"); t.eq(spinning:sub(-2), " N")
    t.eq(Text.scramble("33.3943 N", 1, 99, 1), "33.3943 N")
  end)

  t.test("typing never cuts a character in half", function()
    t.eq(Text.typed("a°b", 2 / 60), "a"); t.eq(Text.typed("a°b", 3 / 60), "a°"); t.eq(Text.typed("ab", 9), "ab")
  end)

  t.test("terminal lines start in order and inside the duration", function()
    local last = -1
    for i = 1, 5 do
      local at = Terminal.line_time(i, 5, 2)
      t.ok(at > last and at < 2); last = at
    end
  end)

  t.test("colours can be overridden one at a time", function()
    local hud = Draw.new({ colors = { main = { 1, 0, 0 } } })
    t.eq(hud.colors.main[1], 1); t.eq(hud.colors.lock, Draw.COLORS.lock)
  end)
end
