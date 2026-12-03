local Ui = require("modules.core")
local backend = require("modules.core.backend")
local theme = require("modules.core.theme")

local function make_ui(opts)
  opts = opts or {}
  local stub = backend.stub({ width = opts.width or 1280, height = opts.height or 720, dpi = opts.dpi })
  local ui = Ui.new({
    backend = stub,
    theme = theme.build({ backend = stub, font = false, scale = opts.scale or 1 }),
    scaling = opts.scaling,
  })
  return ui, stub
end

return function(t)
  t.test("px rounds a design size at the ui scale, like the theme's own tokens", function()
    local ui = make_ui()
    t.eq(ui:px(12), 12)
    local big = make_ui({ scale = 1.5 })
    t.eq(big:px(12), 18)
    t.eq(big:px(5), 8, "7.5 rounds up")
    t.eq(big:px(theme.space_base.md), big.theme.space.md)
    t.eq(big:px(0), 0)
  end)

  t.test("fit_scale follows the window against a reference, clamped, times the user setting", function()
    local spec = { width = 1280, height = 720, min = 0.8, max = 2.2 }
    t.eq(theme.fit_scale(spec, 1280, 720), 1)
    t.eq(theme.fit_scale(spec, 2560, 1440), 2)
    t.eq(theme.fit_scale(spec, 2560, 720), 1, "the smaller axis decides")
    t.eq(theme.fit_scale(spec, 960, 540), 0.8, "clamped at min")
    t.eq(theme.fit_scale(spec, 7680, 4320), 2.2, "clamped at max")
    t.eq(theme.fit_scale({ width = 1280, height = 720, min = 0.8, user = 1.25 }, 960, 540), 1,
      "the user setting multiplies after the clamp")
    t.eq(theme.fit_scale({}, 960, 540), 1, "no reference: the window does not enter into it")
  end)

  t.test("fit_scale quantizes to a step and takes dpi only when asked", function()
    local spec = { width = 1000, height = 1000 }
    t.eq(theme.fit_scale(spec, 1013, 1013), 1, "default step 0.05")
    t.near(theme.fit_scale(spec, 1013, 1013, nil), 1, 1e-9)
    t.near(theme.fit_scale({ width = 1000, height = 1000, step = 0 }, 1013, 1013), 1.013, 1e-9)
    t.eq(theme.fit_scale({ user = 1 }, 0, 0, 2), 1, "dpi is ignored unless dpi = true")
    t.eq(theme.fit_scale({ dpi = true }, 0, 0, 2), 2)
    t.eq(theme.fit_scale({ dpi = true, user = 1.5 }, 0, 0, 2), 3)
  end)

  t.test("a ui without scaling keeps its scale at any dpi", function()
    local ui = make_ui({ dpi = 2 })
    ui:begin_frame(0)
    ui:end_frame()
    t.eq(ui.scale, 1)
    t.eq(ui.theme.control, 30)
  end)

  t.test("scale_to rebuilds the theme only when the window or setting changes", function()
    local ui, stub = make_ui({ scaling = { width = 1280, height = 720, min = 0.8, max = 2.2 } })
    t.eq(ui.scale, 1)
    local first = ui.theme
    ui:begin_frame(0); ui:end_frame()
    t.ok(ui.theme == first, "same size: the theme is not rebuilt")

    stub.set_size(2560, 1440)
    ui:begin_frame(0); ui:end_frame()
    t.eq(ui.scale, 2)
    t.eq(ui.theme.scale, 2)
    t.eq(ui.theme.control, 60)
    t.eq(ui.theme.font.body.size, 28, "fonts are rebuilt at the new size")
    t.eq(ui:px(12), 24)
    local second = ui.theme
    ui:begin_frame(0); ui:end_frame()
    t.ok(ui.theme == second)

    ui:scale_to({ width = 1280, height = 720, min = 0.8, max = 2.2, user = 0.5 })
    t.eq(ui.scale, 1, "a new setting applies at once")
    t.eq(ui.theme.color, second.color, "the palette survives a rescale")

    stub.set_size(960, 540)
    ui:scale_to(nil)
    ui:begin_frame(0); ui:end_frame()
    t.eq(ui.scale, 1, "after scale_to(nil) the window no longer moves the scale")
  end)

  t.test("scaling with dpi = true reads the backend's dpi", function()
    local ui = make_ui({ dpi = 2, scaling = { dpi = true } })
    t.eq(ui.scale, 2)
    t.eq(ui.theme.space.md, 24)
  end)

  t.test("set_scale is a no-op at the current scale", function()
    local ui = make_ui()
    local before = ui.theme
    t.eq(ui:set_scale(1), false)
    t.ok(ui.theme == before)
    t.eq(ui:set_scale(1.25), true)
    t.eq(ui.theme.row, 33)
  end)

  t.test("a rescale keeps the fields a program set on the theme that the build does not make", function()
    local stub = backend.stub()
    local ui = Ui.new({ backend = stub, width = 800, height = 600, theme = theme.build({ backend = stub, font = false }) })
    ui.theme.transition = 0
    ui.theme.program_accent = "gold"
    ui:set_scale(1.5)
    t.eq(ui.theme.transition, 0, "transitions stay off")
    t.eq(ui.theme.program_accent, "gold")
    t.eq(ui.theme.scale, 1.5, "while what the build derives is rebuilt")
  end)
end
