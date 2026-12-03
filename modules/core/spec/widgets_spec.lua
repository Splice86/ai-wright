local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

return function(t)
  t.test("a label with zone = true can be asserted by a plan", function()
    local s = helpers.screen(function(ui)
      widgets.label(ui, { id = "status", rect = rect.new(0, 0, 300, 20), text = "saved", zone = true })
    end)
    s:frame()
    local node = s:zone("status")   -- find_zone takes the id, not a plan selector
    t.eq(node ~= nil, true)
    t.eq(node.value, "saved")
    t.eq(node.role, "text")
  end)

  t.test("a wrapped label can be asserted as well", function()
    -- The wrap branch returns early and must still register the zone, or the *long* text would be
    -- the one you cannot check.
    local s = helpers.screen(function(ui)
      widgets.label(ui, { id = "body", rect = rect.new(0, 0, 300, 120), text = "many words here",
                          wrap = true, zone = true })
    end)
    s:frame()
    local node = s:zone("body")
    t.eq(node ~= nil, true)
    t.eq(node.value, "many words here")
  end)

  t.test("a label without zone stays out of automation's way", function()
    local s = helpers.screen(function(ui)
      widgets.label(ui, { id = "quiet", rect = rect.new(0, 0, 300, 20), text = "hidden" })
    end)
    s:frame()
    t.eq(s:zone("quiet"), nil)
  end)

  t.test("checkbox toggles on click and reports once", function()
    local program = { value = false, changes = 0 }
    local s = helpers.screen(function(ui, a)
      local value, changed = widgets.checkbox(ui, {
        id = "c", rect = rect.new(10, 10, 200, 26), value = a.value, label = "Check",
      })
      a.value = value
      if changed then a.changes = a.changes + 1 end
    end, { program = program })
    s:frame()
    s:click("c")
    t.eq(program.value, true)
    t.eq(program.changes, 1)
    s:click("c")
    t.eq(program.value, false)
    t.eq(program.changes, 2)
  end)

  t.test("checkbox answers space while focused", function()
    local program = { value = false }
    local s = helpers.screen(function(ui, a)
      a.value = widgets.checkbox(ui, {
        id = "c", rect = rect.new(10, 10, 200, 26), value = a.value, label = "Check",
      })
    end, { program = program })
    s:frame()
    s:key("tab")
    t.eq(s.ui.focus, "c")
    s:key("space")
    t.eq(program.value, true)
  end)

  t.test("slider follows the pointer and clamps", function()
    local program = { value = 0.5, changes = 0 }
    local s = helpers.screen(function(ui, a)
      local value, changed = widgets.slider(ui, {
        id = "s", rect = rect.new(10, 10, 210, 24), value = a.value, min = 0, max = 1, step = 0.1,
      })
      a.value = value
      if changed then a.changes = a.changes + 1 end
    end, { program = program })
    s:frame()
    s:move(10, 22):down(10, 22)
    s:frame()
    t.near(program.value, 0, 0.001)
    s:move(220, 22)
    s:frame()
    t.near(program.value, 1, 0.001)
    s:up(220, 22)
    s:frame()
    t.ok(program.changes > 0)
  end)

  t.test("slider arrows step, shift steps further", function()
    local program = { value = 0.5 }
    local s = helpers.screen(function(ui, a)
      a.value = widgets.slider(ui, {
        id = "s", rect = rect.new(10, 10, 210, 24), value = a.value, min = 0, max = 1, step = 0.1,
      })
    end, { program = program })
    s:frame()
    s:click("s")
    s:key("right")
    t.near(program.value, 0.6, 0.001)
    s:key("right", { shift = true })
    t.near(program.value, 1.0, 0.001)
  end)

  t.test("toggle returns the new value", function()
    local program = { value = false }
    local s = helpers.screen(function(ui, a)
      a.value = widgets.toggle(ui, { id = "t", rect = rect.new(10, 10, 80, 26), value = a.value })
    end, { program = program })
    s:frame()
    s:click("t")
    t.eq(program.value, true)
  end)

  t.test("radio picks the clicked option", function()
    local program = { value = "a" }
    local s = helpers.screen(function(ui, a)
      a.value = widgets.radio(ui, {
        id = "r", rect = rect.new(10, 10, 200, 90), value = a.value,
        options = { { value = "a", label = "A" }, { value = "b", label = "B" } },
      })
    end, { program = program })
    s:frame()
    s:click("r:2")
    t.eq(program.value, "b")
  end)

  t.test("tabs change by click and by arrow", function()
    local program = { index = 1 }
    local s = helpers.screen(function(ui, a)
      a.index = widgets.tabs(ui, {
        id = "tabs", rect = rect.new(10, 10, 300, 30), index = a.index,
        items = { { label = "One" }, { label = "Two" }, { label = "Three" } },
      })
    end, { program = program })
    s:frame()
    s:click("tabs:2")
    t.eq(program.index, 2)
    s:key("right")
    t.eq(program.index, 3)
    s:key("left")
    t.eq(program.index, 2)
  end)

  t.test("splitter drags its ratio", function()
    local program = { ratio = 0.3 }
    local s = helpers.screen(function(ui, a)
      local ratio = widgets.splitter(ui, {
        id = "split", rect = rect.new(0, 0, 600, 400), axis = "x", ratio = a.ratio, gap = 8,
      })
      if ui:is_dragging("split") then a.ratio = ratio end
    end, { program = program })
    s:frame()
    s:move(180, 200):down(180, 200)
    s:frame()
    s:move(300, 200)
    s:frame()
    t.near(program.ratio, 0.5, 0.05)
  end)

  t.test("the indeterminate mark draws eight ticks", function()
    local s = helpers.screen(function(ui)
      widgets.activity(ui, { rect = rect.new(0, 0, 24, 24) })
    end)
    s:frame()
    local ticks = 0
    for _, op in ipairs(s.backend.log) do
      if op.op == "line" then ticks = ticks + 1 end
    end
    t.eq(ticks, 8)
    t.ok(s.ui:needs_frame(s.ui:now() + 1), "it asks for its next frame, so an on-demand loop keeps it spinning")
  end)

  t.test("a button ellipsizes instead of painting outside its rect", function()
    local label = "A button label that is far too long for the rect"
    local s = helpers.screen(function(ui)
      widgets.button(ui, {
        id = "long", rect = rect.new(0, 0, 80, 30), label = label,
      })
    end)
    s:frame()
    local printed = nil
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" then printed = op.text end
    end
    t.ok(printed and #printed < #label, "the label should be shortened")
    t.eq(printed:sub(-3), "...", "the shortened label should say it was shortened")
  end)

  -- The label sits on its ink, not on its leading. Centring `line_height` (the face times 1.38) instead of
  -- `font:getHeight()` lifts a button label by a few pixels. The helper is tested in `text_spec`;
  -- this is the case that says the *button* uses it, because a correct helper nobody calls fixes
  -- nothing.
  t.test("a button label is centred on its ink, not its leading", function()
    local box = rect.new(0, 0, 200, 26)
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "b", rect = box, label = "Send" })
    end)
    s:frame()
    local print_op = nil
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" then print_op = op end
    end
    t.ok(print_op, "the button printed its label")
    local ink = print_op.y
    local glyph_h = print_op.font:getHeight()
    local above = ink - box.y
    local below = (box.y + box.h) - (ink + glyph_h)
    t.eq(above, 5, "a 26px button and a 16px face leave 5px above")
    t.eq(below, 5, "and 5px below -- centre is the same number twice")
  end)

  t.test("a zone without an id is an error, not a silent no-op", function()
    local ui = helpers.screen(function() end).ui
    local ok = pcall(function() ui:zone({ rect = rect.new(0, 0, 10, 10) }) end)
    t.ok(not ok)
  end)

  local function printed(s)
    local out = {}
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" then out[#out + 1] = op.text end
    end
    return out
  end

  -- A caller sizing a button to its text must not get "E..." for "Edit".
  t.test("a button sized by button_width shows its label whole", function()
    for _, label in ipairs({ "Edit", "Fetch models" }) do
      local width
      local s = helpers.screen(function(ui)
        width = widgets.button_width(ui, label)
        widgets.button(ui, { id = "b", rect = rect.new(0, 0, width, 28), label = label })
      end)
      s:frame()
      t.eq(printed(s)[1], label, "button_width must leave room for the padding")

      local narrow = helpers.screen(function(ui)
        widgets.button(ui, { id = "b", rect = rect.new(0, 0, width - 1, 28), label = label })
      end)
      narrow:frame()
      t.ok(printed(narrow)[1] ~= label, "one pixel less is the width where it starts to cut")
    end
  end)

  t.test("badge_size is what badge draws", function()
    local drawn_w, drawn_h, asked_w, asked_h
    local s = helpers.screen(function(ui)
      asked_w, asked_h = widgets.badge_size(ui, "beta")
      drawn_w, drawn_h = widgets.badge(ui, { rect = rect.new(0, 0, 200, 24), text = "beta" })
    end)
    s:frame()
    t.eq(asked_w, drawn_w)
    t.eq(asked_h, drawn_h)
  end)

  t.test("a progress bar with an id is a progressbar zone with its ratio; without one it is only paint", function()
    local s = helpers.screen(function(ui, program)
      widgets.progress(ui, { id = "upload", rect = rect.new(0, 0, 200, 12), ratio = program.ratio, label = "Uploading" })
      widgets.progress(ui, { rect = rect.new(0, 20, 200, 12), ratio = 0.3 })
      widgets.progress(ui, { id = "quiet", rect = rect.new(0, 40, 200, 12), ratio = 2, zone_label = "Disk" })
    end, { program = { ratio = 0.25 } })
    s:frame()
    local zone = s:zone("upload")
    t.eq(zone.role, "progressbar")
    t.eq(zone.label, "Uploading")
    t.eq(zone.value, 0.25)
    t.eq(#s.ui.zones, 2, "the bar without an id registers nothing")
    t.eq(s:zone("quiet").value, 1, "the value is clamped like the bar")
    t.eq(s:zone("quiet").label, "Disk")
    s.program.ratio = 0.5
    s:frame(2)
    local found = nil
    for _, node in ipairs(s.ui:semantics()) do if node.id == "upload" then found = node end end
    t.eq(found.value, 0.5, "the semantics tree carries the value")
  end)

  t.test("a progress label is accent_ink over the fill and mute on the track, each clipped to its side", function()
    local s = helpers.screen(function(ui)
      widgets.progress(ui, { rect = rect.new(0, 0, 200, 12), ratio = 0.3, label = "Uploading" })
    end)
    local log = s.backend.log
    local from = #log + 1
    s:frame()
    local prints, clip = {}, nil
    for index = from, #log do
      local op = log[index]
      if op.op == "print" and op.text == "Uploading" then prints[#prints + 1] = { color = op.color, clip = clip } end
      if op.op == "clip" then clip = op elseif op.op == "unclip" then clip = nil end
    end
    local color = s.ui.theme.color
    t.eq(#prints, 2, "drawn once in each ink")
    t.eq(prints[1].color, color.accent_ink)
    t.eq(prints[1].clip.x + prints[1].clip.w, 60, "the fill's ink stops at the fill's edge: 30% of 200")
    t.eq(prints[2].color, color.mute)
    t.eq(prints[2].clip.x, 60, "the track's ink starts there")
  end)

  t.test("radio rows are targets at every scale and radio_height holds them", function()
    for _, scale in ipairs({ 1, 2 }) do
      local s = helpers.screen(function(ui)
        widgets.radio(ui, { id = "r", rect = rect.new(0, 0, 200, widgets.radio_height(ui, 3)), value = "a",
          options = { { value = "a", label = "A" }, { value = "b", label = "B" }, { value = "c", label = "C" } } })
      end, { scale = scale, width = 900 * scale, height = 600 * scale })
      s:frame()
      local group = s:zone("r").rect
      for index = 1, 3 do
        local row = s:zone("r:" .. index).rect
        t.ok(row.h >= s.ui.theme.min_target, "scale " .. scale .. ": row " .. row.h .. " tall")
        t.ok(row.y + row.h <= group.y + group.h, "scale " .. scale .. ": row " .. index .. " inside the group")
      end
    end
  end)
end
