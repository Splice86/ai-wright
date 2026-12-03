-- sheet: where a frame sits on a sprite sheet; and assets made in code.
local Sheet = require("modules.core.sheet")
local Assets = require("modules.core.assets")

return function(t)
  t.test("frames count from 1, left to right, then down", function()
    local sheet = { frame_w = 32, frame_h = 16 }
    local x, y, w, h = Sheet.rect(sheet, 1, 128, 64)
    t.eq(x, 0); t.eq(y, 0); t.eq(w, 32); t.eq(h, 16)
    x, y = Sheet.rect(sheet, 4, 128, 64); t.eq(x, 96); t.eq(y, 0)
    x, y = Sheet.rect(sheet, 5, 128, 64); t.eq(x, 0); t.eq(y, 16)
    t.eq(Sheet.count(sheet, 128, 64), 16)
    local u0, v0, u1, v1 = Sheet.uv(sheet, 6, 128, 64)
    t.eq(u0, 0.25); t.eq(v0, 0.25); t.eq(u1, 0.5); t.eq(v1, 0.5)
  end)

  t.test("margin and spacing are skipped", function()
    local sheet = { frame_w = 16, frame_h = 16, margin = 1, spacing = 2 }
    local x, y = Sheet.rect(sheet, 2, 54, 36)                -- 1 + 16 + 2 + 16 + 2 + 16 + 1 = 54: three across
    t.eq(x, 19); t.eq(y, 1)
    x, y = Sheet.rect(sheet, 4, 54, 36); t.eq(x, 1); t.eq(y, 19)
    t.eq(Sheet.count(sheet, 54, 36), 6)
  end)

  t.test("the assets make assets in code", function()
    local assets = Assets.new({ loaders = { image = function(entry) return { made_from = entry.path } end } })
    local calls = 0
    assets:declare({ image = { checker = { make = function(entry) calls = calls + 1; return { generated = entry.id } end } } })
    t.eq(assets:get("image", "checker").generated, "checker")
    assets:get("image", "checker")
    t.eq(calls, 1, "made once and kept")
    assets:release()
    assets:get("image", "checker")
    t.eq(calls, 2, "and made again after a release")
    -- with nothing to hold an image (no window), a generated one is a descriptor like any other
    local headless = Assets.new({ loaders = {} })
    headless:declare({ image = { checker = { make = function() error("must not be called") end } } })
    t.eq(headless:get("image", "checker").placeholder, true)
  end)
end
