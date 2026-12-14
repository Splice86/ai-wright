-- Drawing needs a window (docs/VISUALS.md, "Checking it"); these cover what does not.
local Heard = require("modules.visuals.heard")
local Visuals = require("modules.visuals")

return function(t)
  t.test("with no input and no tempo, everything is at rest and complete", function()
    local heard = Heard.new():update(1 / 60, nil, {})
    t.eq(heard.beat, false); t.eq(heard.energy, 0); t.eq(heard.snap, 0); t.eq(heard.pace, 1)
    t.eq(#heard.wave, 128); t.eq(#heard.hist, 120)
  end)

  t.test("a tempo makes its own kicks", function()
    local state, kicks, loudest = Heard.new(), 0, 0
    for _ = 1, 600 do
      local heard = state:update(1 / 60, nil, { tempo = 120 })
      if heard.beat then kicks = kicks + 1 end
      loudest = math.max(loudest, heard.snap)
    end
    t.ok(kicks >= 19 and kicks <= 20, "kicks " .. kicks)
    t.ok(loudest > 0.4)
  end)

  t.test("real input wins, and gains snap, since and phase", function()
    local state = Heard.new()
    local heard = state:update(1 / 60, { beat = true, strength = 1, energy = 1, interval = 0.5 }, { tempo = 100 })
    t.ok(heard.snap > 0.8); t.eq(heard.since, 0); t.eq(heard.phase, 0)
    heard = state:update(0.25, { beat = false, interval = 0.5 }, {})
    t.near(heard.phase, 0.5, 1e-9); t.ok(heard.snap < 0.3)
  end)

  t.test("an unknown visual is nil and a reason", function()
    local player, why = Visuals.new("nope")
    t.eq(player, nil); t.contains(why, "nope")
  end)

  t.test("every listed visual loads and declares settings under its own id", function()
    local has_3d = pcall(require, "modules.3d.scene3d")
    for _, id in ipairs(Visuals.ids) do
      if id ~= "pipes" or has_3d then
      local def, why = Visuals.def(id)
      t.ok(def, id .. ": " .. tostring(why))
      t.eq(def.id, id)
      t.ok(#def.settings >= 8, id)
      for _, spec in ipairs(def.settings) do t.eq(spec.id:sub(1, #id + 1), id .. ".") end
      end
    end
  end)
end
