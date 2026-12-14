local Transition = require("modules.fx.transition")
local Grade = require("modules.fx.grade")

return function(t)
  t.test("the transition kinds are named, and the default grade is complete", function()
    t.eq(#Transition.KINDS, 4)
    for _, key in ipairs({ "time", "strength", "kick", "edge", "sweep", "lines", "vignette", "dark", "mid", "light", "edge_color" }) do
      t.ok(Grade.DEFAULTS[key] ~= nil, key)
    end
  end)
end
