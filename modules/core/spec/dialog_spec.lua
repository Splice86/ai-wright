local helpers = require("modules.core.spec.helpers")
local dialog = require("modules.core.dialog")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")
local transition = require("modules.core.transition")

--- Alpha of every print, by text, since the stub does not record colour.
local function watch_prints(screen)
  local stub = screen.backend
  local seen = {}
  local print = stub.print
  stub.print = function(content, x, y)
    seen[#seen + 1] = { text = content, x = x, y = y, a = stub.color[4] or 1, frame = screen.ui.frame }
    return print(content, x, y)
  end
  return seen
end

local function prints_of(seen, wanted, frame)
  local out = {}
  for _, item in ipairs(seen) do
    if item.text == wanted and (frame == nil or item.frame == frame) then out[#out + 1] = item end
  end
  return out
end

local function make(program)
  return helpers.screen(function(ui, a)
    widgets.button(ui, { id = "under", rect = rect.new(0, 0, 100, 30), label = "Under" })
    a.result = dialog.draw(ui, "prompt") or a.result
  end, { program = program })
end

return function(t)
  t.test("a prompt focuses its field and returns its button on enter", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    s:click("under")
    t.eq(s.ui.focus, "under")
    dialog.open(s.ui, "prompt", {
      title = "Name",
      fields = { { key = "value", label = "Name", value = "" } },
      buttons = { { label = "Cancel", value = false }, { label = "OK", value = true, default = true, kind = "primary" } },
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    t.eq(s.ui.focus, "dialog:prompt:field:value", "the dialog takes the keyboard")
    s:type("abc")
    s:key("enter")
    t.eq(#program.results, 1)
    t.eq(program.results[1].value, true)
    t.eq(program.results[1].values.value, "abc")
    s:frame()
    t.eq(s.ui.focus, "under", "focus returns to what was focused before")
  end)

  t.test("escape dismisses and reports the reason", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    dialog.open(s.ui, "prompt", {
      title = "Name", fields = { { key = "value", value = "x" } },
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    s:key("esc")
    t.eq(#program.results, 1)
    t.eq(program.results[1].dismissed, true)
    t.eq(program.results[1].reason, "escape")
  end)

  t.test("a click outside dismisses", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    dialog.open(s.ui, "prompt", {
      title = "Name", fields = { { key = "value", value = "x" } },
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    s:click_at(5, 500)
    t.eq(#program.results, 1)
    t.eq(program.results[1].reason, "outside")
  end)

  t.test("validation refuses to close and says why", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    dialog.open(s.ui, "prompt", {
      title = "Name",
      fields = { { key = "value", value = "" } },
      buttons = { { label = "OK", value = true, default = true } },
      validate = function(values)
        if values.value == "" then return false, "A value is required." end
        return true
      end,
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    s:key("enter")
    t.eq(#program.results, 0)
    t.ok(dialog.is_open(s.ui, "prompt"))
    t.eq(s.ui:state("dialog:prompt").error, "A value is required.")
    s:type("ok")
    s:key("enter")
    t.eq(#program.results, 1)
    t.eq(program.results[1].values.value, "ok")
  end)

  t.test("a cancel button returns its value", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    dialog.open(s.ui, "prompt", {
      title = "Name",
      buttons = { { label = "Cancel", value = false }, { label = "OK", value = true, default = true } },
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    s:click("dialog:prompt:button:1")
    t.eq(#program.results, 1)
    t.eq(program.results[1].value, false)
    t.eq(program.results[1].dismissed, false)
  end)

  t.test("a cancel button closes without validating, and says it closes", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    dialog.open(s.ui, "prompt", {
      title = "Name",
      fields = { { key = "value", value = "" } },
      buttons = { { label = "Cancel", value = false }, { label = "OK", value = true, default = true } },
      validate = function(values)
        if values.value == "" then return false, "A value is required." end
        return true
      end,
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    s:frame()
    local closes = {}
    for _, node in ipairs(s.ui:semantics()) do
      if node.role == "button" and node.id ~= "under" then closes[node.label] = node.closes == true end
    end
    t.eq(closes.Cancel, true)
    t.eq(closes.OK, false, "a validated button may refuse, so it does not promise to close")
    s:click("dialog:prompt:button:1")
    t.eq(#program.results, 1)
    t.eq(program.results[1].value, false)
    t.ok(not dialog.is_open(s.ui, "prompt"))
  end)

  t.test("exercise fails a Cancel that does not close its dialog", function()
    local Testkit = require("modules.core.dev.testkit")
    local open = true
    local screen = Testkit.screen(function(ui)
      if not open then return end
      ui:begin_layer({ id = "stuck", rect = rect.new(10, 10, 200, 100), capture = true })
      widgets.button(ui, { id = "stuck:cancel", rect = rect.new(20, 20, 90, 30), label = "Cancel", closes = true })
      ui:end_layer()
    end)
    local result = Testkit.exercise(screen)
    t.ok(not result.ok, "a stuck dialog passed")
    t.contains(result.message, "stuck:cancel")
    t.contains(result.message, "still open")

    local fixed = Testkit.screen(function(ui)
      if not open then return end
      ui:begin_layer({ id = "fine", rect = rect.new(10, 10, 200, 100), capture = true })
      if widgets.button(ui, { id = "fine:cancel", rect = rect.new(20, 20, 90, 30), label = "Cancel", closes = true }) then
        open = false
      end
      ui:end_layer()
    end)
    local passed = Testkit.exercise(fixed)
    t.ok(passed.ok, passed.message)
  end)

  t.test("a checkbox field toggles 0 and 1 and carries its own label", function()
    local program = { results = {} }
    local s = make(program)
    s:frame()
    dialog.open(s.ui, "prompt", {
      title = "Options",
      fields = { { key = "confine", label = "Confine tools", value = "0", type = "checkbox" } },
      buttons = { { label = "OK", value = true, default = true } },
      on_result = function(result) program.results[#program.results + 1] = result end,
    })
    s:frame()
    t.ok(s:zone("dialog:prompt:field:confine") ~= nil, "the checkbox is drawn")
    s:click("dialog:prompt:field:confine")
    s:key("enter")
    t.eq(#program.results, 1)
    t.eq(program.results[1].values.confine, "1", "a click turns 0 into 1")
  end)

  t.test("a toast appears, then expires on its own clock", function()
    local program = { shown = true }
    local now = 100
    local s = helpers.screen(function(ui, a)
      if a.shown then
        dialog.toast(ui, { id = "t", text = "hello", seconds = 0.1 })
      end
    end, { program = program, clock = function() return now end })
    s:frame()
    t.ok(s.ui:layer_open("toast:t"))
    for _ = 1, 12 do s:frame() end
    t.ok(s.ui:layer_open("toast:t"), "animation frames alone do not expire a wall-clock toast")
    now = now + 0.2
    s:frame()
    t.ok(not s.ui:layer_open("toast:t"), "the toast expires after its seconds")
  end)

  t.test("a dialog fades in, and its controls are where it will settle", function()
    local s = make({})
    local seen = watch_prints(s)
    s:frame()
    dialog.open(s.ui, "prompt", { title = "Fading", buttons = { { label = "OK", value = true, default = true } } })
    s:frame()
    local first = prints_of(seen, "Fading", s.ui.frame)[1]
    t.ok(first and first.a < 1, "the first frame is not fully opaque")
    local zone = s:zone("dialog:prompt:button:1")
    s:frame(30)
    local settled = prints_of(seen, "Fading", s.ui.frame)[1]
    t.near(settled.a, 1, 1e-9, "it arrives")
    t.ok(settled.y < first.y, "it slid up into place")
    t.eq(s:zone("dialog:prompt:button:1").rect.y, zone.rect.y, "the zone did not move while the panel did")
  end)

  t.test("a closing dialog fades out as a picture: no layer, no zones, clicks go through", function()
    local program = { results = {} }
    local s = make(program)
    local seen = watch_prints(s)
    s:frame()
    dialog.open(s.ui, "prompt", { title = "Leaving",
      on_result = function(result) program.results[#program.results + 1] = result end })
    s:frame(30)
    s:key("esc")
    t.eq(#program.results, 1)
    s:frame()
    t.ok(not s.ui:layer_open("dialog:prompt"), "the layer is gone at once")
    local fading = prints_of(seen, "Leaving", s.ui.frame)
    t.eq(#fading, 1, "but it is still drawn")
    t.ok(fading[1].a < 1 and fading[1].a > 0)
    for _, zone in ipairs(s.ui.zones) do
      t.ok(not tostring(zone.id):find("^dialog:"), "no dialog zone while fading: " .. tostring(zone.id))
    end
    s:click("under")
    t.eq(s.ui.focus, "under", "the control underneath takes the click during the fade")
    s:frame(30)
    t.eq(#prints_of(seen, "Leaving", s.ui.frame), 0, "and then it is gone")
    t.eq(#program.results, 1, "the result arrived once")
  end)

  t.test("reduced motion: a dialog appears and disappears in one frame", function()
    local s = make({})
    local seen = watch_prints(s)
    s.ui.reduced_motion = true
    s:frame()
    dialog.open(s.ui, "prompt", { title = "Still" })
    s:frame()
    t.near(prints_of(seen, "Still", s.ui.frame)[1].a, 1, 1e-9)
    s:key("esc")
    s:frame()
    t.eq(#prints_of(seen, "Still", s.ui.frame), 0)
  end)

  t.test("transition = false in the spec turns one dialog's fade off", function()
    local s = make({})
    local seen = watch_prints(s)
    s:frame()
    dialog.open(s.ui, "prompt", { title = "Plain", transition = false })
    s:frame()
    t.near(prints_of(seen, "Plain", s.ui.frame)[1].a, 1, 1e-9)
    t.eq(s.ui:state("dialog:prompt").exit, nil, "nothing is recorded when there is nothing to fade")
  end)

  t.test("a toast fades out after it expires, and is not a layer while it does", function()
    local now = 100
    local s = helpers.screen(function(ui)
      dialog.toast(ui, { id = "t", text = "bye", seconds = 1 })
    end, { clock = function() return now end })
    local seen = watch_prints(s)
    s:frame(20)
    t.near(prints_of(seen, "bye", s.ui.frame)[1].a, 1, 1e-9, "arrived")
    now = now + 2
    s:frame()
    t.ok(not s.ui:layer_open("toast:t"), "an expired toast is not a layer")
    local fading = prints_of(seen, "bye", s.ui.frame)
    t.eq(#fading, 1, "still painted while it fades")
    t.ok(fading[1].a < 1)
    s:frame(20)
    t.eq(#prints_of(seen, "bye", s.ui.frame), 0, "gone")
    t.eq(transition.duration(s.ui, nil) > 0, true)
  end)

  t.test("the same toast requested again shows again; drawn every frame it does not", function()
    local now = 100
    local program = {}
    local s = helpers.screen(function(ui, a)
      -- The demo's way: the text once, when asked for, and a draw with no text every frame.
      dialog.toast(ui, { id = "t", text = a.request, seconds = 1 })
      a.request = nil
    end, { program = program, clock = function() return now end })
    program.request = "Saved"
    s:frame()
    t.ok(s.ui:layer_open("toast:t"))
    now = now + 2
    s:frame()
    t.ok(not s.ui:layer_open("toast:t"), "expired")
    program.request = "Saved"
    s:frame()
    t.ok(s.ui:layer_open("toast:t"), "the same text, asked for again, shows again")
    s:frame()
    now = now + 0.8
    program.request = "Saved"
    s:frame()
    now = now + 0.5
    s:frame()
    t.ok(s.ui:layer_open("toast:t"), "and a request while it is up restarts its timer")

    local every = helpers.screen(function(ui)
      dialog.toast(ui, { id = "t", text = "bye", seconds = 1 })
    end, { clock = function() return now end })
    every:frame()
    now = now + 2
    every:frame(5)
    t.ok(not every.ui:layer_open("toast:t"), "the same text every frame does not resurrect it")
  end)

  t.test("a toast over a dialog does not keep Escape from closing the dialog", function()
    local program = {}
    local s = helpers.screen(function(ui, a)
      local result = dialog.draw(ui, "ask")
      if result then a.result = result end
      dialog.toast(ui, { id = "t", text = "saved" })
    end, { program = program })
    dialog.open(s.ui, "ask", { title = "Sure?", buttons = { { label = "OK", value = true } } })
    s:frame(2)
    t.ok(s.ui:layer_open("toast:t"), "the toast is the top layer")
    s:key("escape")
    s:frame(2)
    t.ok(not dialog.is_open(s.ui, "ask"), "Escape closed the dialog under the toast")
  end)
end
