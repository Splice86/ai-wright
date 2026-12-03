-- The dashboard's one screen: a line chart of the series. Reads state; owns no rules and calls no love.*.
local Charts = require("modules.charts")
local widgets = require("modules.core.widgets")

local UI = {}

UI.WINDOW = 60          -- seconds of history the chart shows

--- Draw into `area`. `program.series` is a charts Series; `program.offset` the local time zone in seconds, for the labels.
function UI.draw(ui, area, program)
  local body = widgets.panel(ui, { rect = area, title = "Reading", right = "last " .. UI.WINDOW .. " s" })
  Charts.line(ui, { id = "dashboard:chart", rect = body, label = "reading", series = program.series,
    window = UI.WINDOW, offset = program.offset, decimals = 1 })
end

return UI
