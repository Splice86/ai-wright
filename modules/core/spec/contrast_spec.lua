-- WCAG AA contrast for the theme's text-on-surface pairs, and for every registered theme.
local theme = require("modules.core.theme")

return function(t)
  t.test("contrast: black on white is 21, a colour on itself is 1, and the order does not matter", function()
    local black, white = { 0, 0, 0 }, { 1, 1, 1 }
    t.near(theme.contrast(black, white), 21, 0.001)
    t.near(theme.contrast(white, black), 21, 0.001)
    t.near(theme.contrast(white, white), 1, 0.001)
    t.near(theme.contrast(theme.hex("777777"), white), 4.48, 0.01, "#777 on white is the classic near miss")
  end)

  t.test("check_contrast holds body text to 4.5:1 and large text to 3:1", function()
    local palette = { ink = theme.hex("777777"), page = theme.hex("ffffff") }
    local body = theme.check_contrast(palette, { { text = { "ink" }, on = { "page" } } })
    t.eq(body.ok, false)
    t.eq(body.checked, 1)
    t.eq(body.failures[1].text, "ink")
    t.eq(body.failures[1].on, "page")
    t.eq(body.failures[1].need, 4.5)
    t.near(body.failures[1].ratio, 4.48, 0.001)
    local large = theme.check_contrast(palette, { { text = { "ink" }, on = { "page" }, large = true } })
    t.eq(large.ok, true)
    local missing = theme.check_contrast(palette, { { text = { "ink" }, on = { "nowhere" } } })
    t.eq(missing.checked, 0, "a colour the palette lacks is not checked")
  end)

  -- Every registered theme, so a new theme file is held to its contrast without a new test.
  local total = 0
  for _, entry in ipairs(theme.text_pairs) do total = total + #entry.text * #entry.on end
  for _, entry in ipairs(theme.list()) do
    local name = entry.id
    t.test("the " .. name .. " palette's text is readable on its surfaces (WCAG AA, or its own need)", function()
      local report = theme.check_contrast(name)
      t.eq(report.checked, total, "every pair is checked: no colour is missing")
      local parts = {}
      for _, failure in ipairs(report.failures) do
        parts[#parts + 1] = string.format("%s on %s %.2f:1 (needs %g)", failure.text, failure.on, failure.ratio, failure.need)
      end
      t.ok(report.ok, #report.failures .. " of " .. report.checked .. " pairs under AA: " .. table.concat(parts, ", "))
    end)
  end
end
