local helpers = require("modules.core.spec.helpers")
local transition = require("modules.core.transition")
local rect = require("modules.core.rect")
local backend = require("modules.core.backend")

--- The stub records geometry but not colour; note the alpha each print and rect was drawn at.
local function watch_alpha(screen)
  local stub = screen.backend
  local seen = {}
  local print, fill = stub.print, stub.rect
  stub.print = function(content, x, y)
    seen[#seen + 1] = { op = "print", text = content, x = x, y = y, a = stub.color[4] or 1 }
    return print(content, x, y)
  end
  stub.rect = function(mode, x, y, w, h, radius)
    seen[#seen + 1] = { op = "rect", x = x, y = y, w = w, h = h, a = stub.color[4] or 1 }
    return fill(mode, x, y, w, h, radius)
  end
  return seen
end

return function(t)
  t.test("step is linear in dt and the same every run", function()
    local runs = {}
    for run = 1, 2 do
      local s = helpers.screen(function() end)
      local slot, values = {}, {}
      s.ui:begin_frame(0.05)
      values[1] = transition.step(s.ui, slot, true, { duration = 0.2 })
      s.ui:end_frame()
      s.ui:begin_frame(0.05)
      values[2] = transition.step(s.ui, slot, true, { duration = 0.2 })
      s.ui:end_frame()
      runs[run] = values
    end
    t.near(runs[1][1], 0.25, 1e-9, "the first frame is already a step in")
    t.near(runs[1][2], 0.5, 1e-9)
    t.eq(runs[1][1], runs[2][1])
    t.eq(runs[1][2], runs[2][2])
  end)

  t.test("a moving transition asks for a frame; a settled one does not", function()
    local s = helpers.screen(function() end)
    local slot = {}
    s.ui:begin_frame(1 / 60)
    transition.step(s.ui, slot, true, { duration = 0.1 })
    t.ok(s.ui.wake_at ~= nil, "still moving")
    s.ui:end_frame()
    for _ = 1, 10 do
      s.ui:begin_frame(1 / 60)
      transition.step(s.ui, slot, true, { duration = 0.1 })
      s.ui:end_frame()
    end
    t.eq(slot.progress, 1)
    s.ui:begin_frame(1 / 60)
    transition.step(s.ui, slot, true, { duration = 0.1 })
    t.eq(s.ui.wake_at, nil, "arrived")
    s.ui:end_frame()
  end)

  t.test("reduced motion, the theme and the call can each turn it off", function()
    local s = helpers.screen(function() end)
    s.ui:begin_frame(1 / 60)
    t.eq(transition.step(s.ui, {}, true, { transition = false }), 1)
    t.eq(transition.duration(s.ui, nil), transition.DURATION)
    s.ui.theme.transition = 0
    t.eq(transition.step(s.ui, {}, true, nil), 1, "theme.transition = 0")
    s.ui.theme.transition = nil
    s.ui.reduced_motion = true
    t.eq(transition.step(s.ui, {}, true, { duration = 5 }), 1, "reduced motion wins over a duration")
    local slot = { progress = 1 }
    t.eq(transition.step(s.ui, slot, false, nil), 0, "and the exit is instant too")
    s.ui:end_frame()
  end)

  t.test("paint fades and slides what it draws; settled, it is the plain backend", function()
    local s = helpers.screen(function() end)
    local seen = watch_alpha(s)
    local backend = s.ui.backend
    s.ui:begin_frame(0)
    transition.paint(s.ui, 0.5, { slide = 10 }, function()
      s.ui.backend.set_color({ 1, 1, 1, 0.8 })
      s.ui.backend.rect("fill", 0, 0, 10, 10)
    end)
    t.eq(s.ui.backend, backend, "the backend is put back")
    transition.paint(s.ui, 1, { slide = 10 }, function()
      t.eq(s.ui.backend, backend, "no wrapper once it has arrived")
      s.ui.backend.set_color({ 1, 1, 1, 0.8 })
      s.ui.backend.rect("fill", 0, 0, 10, 10)
    end)
    s.ui:end_frame()
    local eased = transition.ease(0.5)
    t.near(seen[1].a, 0.8 * eased, 1e-9)
    t.near(seen[1].y, (1 - eased) * 10, 1e-9)
    t.near(seen[2].a, 0.8, 1e-9)
    t.eq(seen[2].y, 0)
  end)

  t.test("paint restores the backend when the draw raises", function()
    local s = helpers.screen(function() end)
    local backend = s.ui.backend
    local ok = pcall(transition.paint, s.ui, 0.5, nil, function() error("boom") end)
    t.ok(not ok)
    t.eq(s.ui.backend, backend)
  end)

  t.test("a recording replays as a picture with no zones", function()
    local s = helpers.screen(function() end)
    local seen = watch_alpha(s)
    s.ui:begin_frame(0)
    local ops = transition.record(s.ui, function()
      s.ui.backend.set_color({ 1, 0, 0, 1 })
      s.ui.backend.rect("fill", 5, 6, 7, 8)
      s.ui:zone({ id = "live", rect = rect.new(5, 6, 7, 8), role = "button" })
    end)
    s.ui:end_frame()
    t.eq(#seen, 1, "recording also draws")
    s.ui:begin_frame(0)
    transition.replay(s.ui, ops, 0.5, nil)
    t.eq(#s.ui.zones, 0, "a replay registers nothing")
    s.ui:end_frame()
    t.eq(#seen, 2)
    t.eq(seen[2].x, 5)
    t.near(seen[2].a, transition.ease(0.5), 1e-9)
  end)

  t.test("paint passes through every argument past the coordinates", function()
    local stub = backend.stub()
    local ui = { backend = stub, theme = {}, dt = 0 }
    local source = { x = 32, y = 0, w = 16, h = 16 }
    transition.paint(ui, 0.5, { slide = 8 }, function()
      ui.backend.rect("line", 0, 0, 10, 10, 0, 4)
      ui.backend.line(0, 0, 5, 5, 3)
      ui.backend.circle("line", 0, 0, 5, 2)
      ui.backend.polygon("line", { 0, 0, 1, 1, 2, 0 }, 5)
      ui.backend.draw_image({}, 0, 0, 16, 16, nil, source)
      ui.backend.print("shadow", 1, 1, true)
    end)
    local log = stub.log
    t.eq(log[1].width, 4, "outline width"); t.eq(log[1].y, 2, "moved")
    t.eq(log[2].width, 3); t.eq(log[3].width, 2); t.eq(log[4].width, 5)
    t.eq(log[5].source, source, "image source")
    t.eq(log[6].decoration, true, "print decoration")
    t.eq(ui.backend, stub, "the backend is back")
  end)

  t.test("record and replay keep blend, shader, transforms and cached pictures", function()
    local stub = backend.stub()
    local drawn = {}
    function stub.canvas_draw(handle, x, y, alpha) drawn[#drawn + 1] = { x = x, y = y, a = alpha } end
    local ui = { backend = stub, theme = {}, dt = 0 }
    local picture = {}
    local ops = transition.record(ui, function()
      ui.backend.set_blend("add")
      ui.backend.set_shader("glow")
      ui.backend.push_transform(5, 5, 2, 2, 0)
      ui.backend.canvas_draw(picture, 10, 20)
      ui.backend.pop_transform()
      ui.backend.set_shader(nil)
      ui.backend.set_blend("alpha")
    end)
    local names = {}
    for _, op in ipairs(ops) do names[#names + 1] = op[1] end
    t.eq(table.concat(names, ","), "set_blend,set_shader,push_transform,canvas_draw,pop_transform,set_shader,set_blend")
    stub.clear_log(); drawn = {}
    transition.replay(ui, ops, 0.5, { slide = 8 })
    local kinds = {}
    for _, op in ipairs(stub.log) do kinds[#kinds + 1] = op.op end
    t.eq(table.concat(kinds, ","), "blend,shader,transform,untransform,shader,blend")
    t.eq(#drawn, 1, "the picture is drawn again")
    t.eq(drawn[1].y, 22, "moved with the slide")
    t.near(drawn[1].a, transition.ease(0.5), 1e-9, "and faded")
  end)

  t.test("an error inside paint or record keeps its traceback and restores the backend", function()
    local stub = backend.stub()
    local ui = { backend = stub, theme = {}, dt = 0 }
    local function boom() error("inner failure") end
    for _, run in ipairs({
      function() transition.paint(ui, 0.5, nil, boom) end,
      function() transition.record(ui, boom) end,
    }) do
      local ok, err = pcall(run)
      t.ok(not ok)
      t.contains(err, "inner failure")
      t.contains(err, "stack traceback", "the traceback is kept")
      t.contains(err, ":" .. debug.getinfo(boom, "S").linedefined .. ": in function",
        "down to the function that raised")
      t.eq(ui.backend, stub)
    end
    t.eq(ui.transition_depth, 0)
  end)
end
