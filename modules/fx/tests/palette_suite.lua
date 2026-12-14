local Palette = require("modules.fx.palette")

return function(t)
  t.test("every palette gives colours in 0..1 and wraps round", function()
    for _, name in ipairs(Palette.names) do
      for step = 0, 20 do
        local r, g, b = Palette.color(name, step / 20)
        t.ok(r >= 0 and r <= 1 and g >= 0 and g <= 1 and b >= 0 and b <= 1, name)
      end
      local r1, g1, b1 = Palette.color(name, 0.3)
      local r2, g2, b2 = Palette.color(name, 1.3)
      t.near(r1, r2, 1e-9); t.near(g1, g2, 1e-9); t.near(b1, b2, 1e-9)
    end
  end)

  t.test("the menu options list every palette", function()
    t.eq(#Palette.options, #Palette.names)
    for _, option in ipairs(Palette.options) do t.ok(Palette.by_name[option.value] and option.label ~= "") end
  end)

  t.test("an unknown palette falls back to neon rather than crashing", function()
    local r = Palette.color("nope", 0.2)
    local n = Palette.color("neon", 0.2)
    t.eq(r, n)
  end)

  t.test("mono is grey and fire leans red", function()
    local r, g, b = Palette.color("mono", 0.37)
    t.near(r, g, 1e-9); t.near(g, b, 1e-9)
    local fr, fg, fb = Palette.color("fire", 0)
    t.ok(fr > fb)
  end)
end
