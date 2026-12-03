-- anchors: screen-space UI for points in the world, checked without a window.
local Anchors = require("modules.core.anchors")
local Camera = require("modules.core.camera")

return function(t)
  local SCREEN = { x = 0, y = 0, w = 800, h = 600 }
  local SAFE = { x = 10, y = 10, w = 780, h = 580 }

  local function overlap(a, b)
    return a.bx < b.bx + b.w and b.bx < a.bx + a.w and a.by < b.by + b.h and b.by < a.by + a.h
  end

  local function by_id(placed)
    local out = {}
    for _, p in ipairs(placed) do out[p.id] = p end
    return out
  end

  local function inside_safe(p)
    return p.bx >= SAFE.x and p.by >= SAFE.y and p.bx + p.w <= SAFE.x + SAFE.w and p.by + p.h <= SAFE.y + SAFE.h
  end

  t.test("a point on screen keeps its pixel size at any zoom", function()
    local camera = Camera.new({ width = 800, height = 600, x = 0, y = 0 })
    local anchors = Anchors.new()
    local items = { { id = "a", x = 50, y = -20, w = 40, h = 12 } }
    for _, zoom in ipairs({ 1, 3 }) do
      camera.zoom = zoom
      local p = anchors:place(items, { camera = camera, screen = SCREEN, safe = SAFE })[1]
      local sx, sy = camera:to_screen(50, -20)
      t.eq(p.state, "onscreen"); t.eq(p.edge, false)
      t.near(p.x, sx, 1e-9); t.near(p.y, sy, 1e-9)
      t.eq(p.w, 40); t.eq(p.h, 12)
      t.near(p.bx, sx - 20, 1e-9, "centred on the point by default")
      t.near(p.by, sy - 6, 1e-9)
      t.eq(p.row, 0)
    end
  end)

  t.test("an offset puts the box where the program wants it", function()
    local p = Anchors.new():place({ { id = 1, sx = 100, sy = 100, w = 40, h = 10, ox = -20, oy = -18 } }, { screen = SCREEN })[1]
    t.eq(p.bx, 80); t.eq(p.by, 82)
  end)

  t.test("off screen in each direction becomes an indicator on that edge", function()
    local cases = {
      { id = "right", sx = 2000, sy = 300, side = "right", angle = 0 },
      { id = "left", sx = -900, sy = 300, side = "left", angle = math.pi },
      { id = "top", sx = 400, sy = -700, side = "top", angle = -math.pi / 2 },
      { id = "bottom", sx = 400, sy = 1500, side = "bottom", angle = math.pi / 2 },
    }
    for _, case in ipairs(cases) do
      local p = Anchors.new():place({ { id = case.id, sx = case.sx, sy = case.sy, w = 30, h = 16 } },
        { screen = SCREEN, safe = SAFE })[1]
      t.eq(p.state, "offscreen", case.id); t.eq(p.edge, true, case.id); t.eq(p.side, case.side, case.id)
      t.near(p.angle, case.angle, 1e-9, case.id)
      t.ok(inside_safe(p), case.id .. ": the box stays inside the safe rect")
      if case.side == "right" then t.eq(p.x, 790); t.eq(p.y, 300); t.eq(p.bx, 790 - 30) end
      if case.side == "left" then t.eq(p.x, 10); t.eq(p.bx, 10) end
      if case.side == "top" then t.eq(p.y, 10); t.eq(p.x, 400); t.eq(p.by, 10) end
      if case.side == "bottom" then t.eq(p.y, 590); t.eq(p.by, 590 - 16) end
    end
  end)

  t.test("a corner target lands on the border along its ray, with the box kept inside", function()
    local p = Anchors.new():place({ { id = 1, sx = 2000, sy = 2000, w = 60, h = 20 } }, { screen = SCREEN, safe = SAFE })[1]
    local cx, cy = 400, 300
    t.near((p.y - cy) / (p.x - cx), (2000 - cy) / (2000 - cx), 1e-9, "on the ray from the safe centre")
    t.near(p.dx * p.dx + p.dy * p.dy, 1, 1e-12)
    t.ok(inside_safe(p))
  end)

  t.test("a 2D camera off-screen point uses its projection", function()
    local camera = Camera.new({ width = 800, height = 600, x = 0, y = 0, zoom = 2 })
    local p = Anchors.new():place({ { id = 1, x = -1000, y = 0, w = 10, h = 10 } }, { camera = camera, screen = SCREEN })[1]
    t.eq(p.state, "offscreen"); t.eq(p.side, "left"); t.eq(p.x, 0, "the safe rect defaults to the screen")
  end)

  t.test("a point under a HUD panel becomes an edge indicator", function()
    local panel = { x = 600, y = 400, w = 200, h = 200 }
    local placed = by_id(Anchors.new():place({
      { id = "under", sx = 700, sy = 500, w = 30, h = 12 },
      { id = "clear", sx = 300, sy = 300, w = 30, h = 12 },
    }, { screen = SCREEN, safe = SAFE, obstructions = { panel } }))
    t.eq(placed.under.state, "covered"); t.eq(placed.under.edge, true)
    t.ok(placed.under.dx > 0 and placed.under.dy > 0, "toward the panel's corner")
    local u = placed.under
    t.ok(not (u.bx < panel.x + panel.w and panel.x < u.bx + u.w and u.by < panel.y + panel.h and panel.y < u.by + u.h),
      "the indicator slid off the panel")
    t.eq(placed.clear.state, "onscreen")
  end)

  t.test("overlapping labels step to free rows, higher priority keeps its place", function()
    local items = {
      { id = "low", sx = 400, sy = 300, w = 60, h = 14, priority = 0 },
      { id = "high", sx = 405, sy = 300, w = 60, h = 14, priority = 5 },
      { id = "mid", sx = 398, sy = 300, w = 60, h = 14, priority = 2 },
    }
    local placed = Anchors.new():place(items, { screen = SCREEN, gap = 2 })
    t.eq(placed[1].id, "high"); t.eq(placed[2].id, "mid"); t.eq(placed[3].id, "low")
    local p = by_id(placed)
    t.eq(p.high.row, 0); t.eq(p.mid.row, 1); t.eq(p.low.row, -1)
    t.eq(p.mid.by, 300 - 7 + 16, "one row is the height plus the gap")
    for i = 1, 3 do
      t.eq(placed[i].crowded, false)
      for j = i + 1, 3 do t.ok(not overlap(placed[i], placed[j]), placed[i].id .. " over " .. placed[j].id) end
    end
  end)

  t.test("a label steps away from a panel it would overlap", function()
    local panel = { x = 0, y = 500, w = 800, h = 100 }
    local p = Anchors.new():place({ { id = 1, sx = 300, sy = 495, w = 40, h = 12 } },
      { screen = SCREEN, obstructions = { panel } })[1]
    t.eq(p.state, "onscreen"); t.eq(p.row, -1)
    t.ok(p.by + p.h + 2 <= panel.y)
  end)

  t.test("a label with nowhere to go is crowded, and others do not move for it", function()
    local items = {}
    for i = 1, 6 do items[i] = { id = i, sx = 400, sy = 300, w = 60, h = 14 } end
    local placed = Anchors.new():place(items, { screen = SCREEN, rows = 1 })
    local crowded = 0
    for _, p in ipairs(placed) do if p.crowded then crowded = crowded + 1 end end
    t.eq(crowded, 3, "rows 0, 1 and -1 hold three; the rest are crowded")
    t.eq(placed[6].row, 0)
  end)

  t.test("edge indicators toward the same side slide along it without overlapping", function()
    local items = {}
    for i = 1, 5 do items[i] = { id = i, sx = 2000, sy = 300 + i, w = 40, h = 20 } end
    local placed = Anchors.new():place(items, { screen = SCREEN, safe = SAFE, gap = 2 })
    for i = 1, 5 do
      t.eq(placed[i].side, "right"); t.eq(placed[i].crowded, false)
      t.ok(inside_safe(placed[i]))
      t.eq(placed[i].x, 790, "the tip stays on the border")
      for j = i + 1, 5 do t.ok(not overlap(placed[i], placed[j]), i .. " over " .. j) end
    end
    t.ok(placed[2].y > placed[1].y, "the tip moves with its box")
  end)

  t.test("near a corner an indicator slides back when forward leaves the safe rect", function()
    local items = {
      { id = "a", sx = 2000, sy = 1450, w = 40, h = 20, priority = 1 },
      { id = "b", sx = 2000, sy = 1451, w = 40, h = 20 },
    }
    local p = by_id(Anchors.new():place(items, { screen = SCREEN, safe = SAFE }))
    t.eq(p.b.side, "right"); t.eq(p.b.crowded, false)
    t.ok(p.b.by + p.b.h <= p.a.by, "b went up, above a")
    t.ok(inside_safe(p.a)); t.ok(inside_safe(p.b))
  end)

  t.test("the same input in any order gives the same placements", function()
    local function items_in(order)
      local base = {
        { id = "a", sx = 400, sy = 300, w = 60, h = 14 },
        { id = "b", sx = 402, sy = 301, w = 60, h = 14 },
        { id = "c", sx = 2000, sy = 300, w = 40, h = 20 },
        { id = "d", sx = 2000, sy = 305, w = 40, h = 20 },
        { id = 7, sx = 399, sy = 303, w = 60, h = 14 },
      }
      local out = {}
      for i, k in ipairs(order) do out[i] = base[k] end
      return out
    end
    local view = { screen = SCREEN, safe = SAFE }
    local function snapshot(placed)
      local out = {}
      for i, p in ipairs(placed) do out[i] = { p.id, p.state, p.x, p.y, p.bx, p.by, p.row, p.crowded } end
      return out
    end
    local anchors = Anchors.new()
    local first = snapshot(anchors:place(items_in({ 1, 2, 3, 4, 5 }), view))
    local again = snapshot(anchors:place(items_in({ 1, 2, 3, 4, 5 }), view))
    local shuffled = snapshot(Anchors.new():place(items_in({ 4, 5, 2, 1, 3 }), view))
    for i = 1, #first do
      for k = 1, 8 do
        t.eq(again[i][k], first[i][k], "repeat " .. i .. "." .. k)
        t.eq(shuffled[i][k], first[i][k], "shuffled " .. i .. "." .. k)
      end
    end
    t.eq(first[1][1], 7, "numbers sort before strings at equal priority")
  end)

  t.test("the result is reused from frame to frame and trimmed to the items", function()
    local anchors = Anchors.new()
    local a = anchors:place({ { id = 1, sx = 1, sy = 1 }, { id = 2, sx = 50, sy = 50 } }, { screen = SCREEN })
    local b = anchors:place({ { id = 3, sx = 9, sy = 9 } }, { screen = SCREEN })
    t.ok(a == b); t.eq(#b, 1); t.eq(b[1].id, 3)
  end)

  t.test("a project function can stand in for a camera", function()
    local project = function(item)
      if item.x < 0 then return nil end
      return item.x * 2, item.y * 2
    end
    local p = by_id(Anchors.new():place({ { id = "ok", x = 10, y = 10 }, { id = "gone", x = -1, y = 0 } },
      { project = project, screen = SCREEN }))
    t.eq(p.ok.x, 20); t.eq(p.gone.state, "behind"); t.eq(p.gone.side, "bottom")
  end)

  t.test("a label near the screen edge is kept inside the safe rect; its point stays put", function()
    local anchors = Anchors.new()
    local items = {
      { id = "left", sx = 12, sy = 300, w = 60, h = 12 },
      { id = "corner", sx = 795, sy = 595, w = 60, h = 12 },
      { id = "top", sx = 400, sy = 2, w = 60, h = 12, oy = -20 },
    }
    local placed = by_id(anchors:place(items, { screen = SCREEN, safe = SAFE }))
    for _, id in ipairs({ "left", "corner", "top" }) do
      t.eq(placed[id].state, "onscreen", id)
      t.ok(inside_safe(placed[id]), id .. " box inside the safe rect")
    end
    t.eq(placed.left.x, 12, "the point is where it was"); t.eq(placed.left.bx, SAFE.x)
    t.eq(placed.corner.x, 795); t.eq(placed.corner.y, 595)
    t.eq(placed.corner.bx, SAFE.x + SAFE.w - 60); t.eq(placed.corner.by, SAFE.y + SAFE.h - 12)
    t.eq(placed.top.by, SAFE.y)

    -- Two labels at the bottom edge: the second may not step down out of the safe rect.
    local pair = by_id(anchors:place({
      { id = "a", sx = 400, sy = 598, w = 60, h = 12, priority = 1 },
      { id = "b", sx = 410, sy = 598, w = 60, h = 12 },
    }, { screen = SCREEN, safe = SAFE }))
    t.ok(inside_safe(pair.a) and inside_safe(pair.b), "both inside")
    t.ok(not overlap(pair.a, pair.b), "and decluttered")
    t.eq(pair.b.row, -1, "the free row inside is the one above")
    local a_by, b_by = pair.a.by, pair.b.by   -- the placements are reused by the next place
    local again = by_id(anchors:place({
      { id = "b", sx = 410, sy = 598, w = 60, h = 12 },
      { id = "a", sx = 400, sy = 598, w = 60, h = 12, priority = 1 },
    }, { screen = SCREEN, safe = SAFE }))
    t.eq(again.b.by, b_by, "deterministic"); t.eq(again.a.by, a_by)
  end)
end
