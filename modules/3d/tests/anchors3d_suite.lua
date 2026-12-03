-- anchors with a 3D camera: screen-space UI for points in a 3D world, checked without a window.
local Anchors = require("modules.core.anchors")
local Camera3D = require("modules.3d.camera3d")

return function(t)
  local SCREEN = { x = 0, y = 0, w = 800, h = 600 }
  local SAFE = { x = 10, y = 10, w = 780, h = 580 }

  local function by_id(placed)
    local out = {}
    for _, p in ipairs(placed) do out[p.id] = p end
    return out
  end

  t.test("a 3D point behind the eye points the way to turn", function()
    local camera = Camera3D.new({ x = 0, y = 0, z = 0, width = 800, height = 600 })
    local anchors = Anchors.new()
    local items = {
      { id = "ahead", x = 0, y = 0, z = -10, w = 20, h = 10 },
      { id = "behind_right", x = 5, y = 0, z = 10, w = 20, h = 10 },
      { id = "behind_left", x = -5, y = 0, z = 10, w = 20, h = 10 },
      { id = "behind_above", x = 0, y = 8, z = 10, w = 20, h = 10 },
      { id = "straight_back", x = 0, y = 0, z = 10, w = 20, h = 10 },
    }
    local p = by_id(anchors:place(items, { camera = camera, screen = SCREEN, safe = SAFE }))
    t.eq(p.ahead.state, "onscreen")
    t.near(p.ahead.x, 400, 1e-9); t.near(p.ahead.y, 300, 1e-9)
    for _, id in ipairs({ "behind_right", "behind_left", "behind_above", "straight_back" }) do
      t.eq(p[id].state, "behind", id); t.eq(p[id].edge, true, id)
    end
    t.eq(p.behind_right.side, "right")
    t.eq(p.behind_left.side, "left")
    t.eq(p.behind_above.side, "top")
    t.eq(p.straight_back.side, "bottom", "nothing to go on: point down")
    local sx, sy, behind = Anchors.project3d(camera, 5, 0, 10)
    t.eq(behind, true); t.ok(sx > 400); t.near(sy, 300, 1e-9)
  end)
end
