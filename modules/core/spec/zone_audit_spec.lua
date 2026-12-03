local helpers = require("modules.core.spec.helpers")
local backend = require("modules.core.backend")
local theme = require("modules.core.theme")
local Desktop = require("modules.core.desktop")
local icons = require("modules.core.icons")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local tree = require("modules.core.tree")
local menu = require("modules.core.menu")
local dialog = require("modules.core.dialog")
local select = require("modules.core.select")
local spinner = require("modules.core.spinner")
local datepicker = require("modules.core.datepicker")
local colorpicker = require("modules.core.colorpicker")
local tabbar = require("modules.core.tabbar")
local rich = require("modules.core.rich")
local dock = require("modules.core.dock")
local image = require("modules.core.image")
local icons = require("modules.core.icons")
local tooltip = require("modules.core.tooltip")
local feed = require("modules.core.feed")
local grid = require("modules.core.propertygrid")
local filedialog = require("modules.core.filedialog")

local ITEMS = {}
for index = 1, 12 do ITEMS[index] = { label = "row-" .. index, name = "n" .. index } end

-- One fixture per widget. Drawn together they are the identity audit's screen; drawn one at a
-- time they are the geometry audit's, where each widget is the only thing on its surface and
-- any two pieces of text that collide are the widget's own doing.
local FIXTURES = {
  { "menu.bar", function(ui)
    menu.bar(ui, {
      id = "m", rect = rect.new(0, 0, 300, 28),
      items = { { label = "File", items = {
        { label = "Open", action = function() end },
        { separator = true },
        { label = "Quit", action = function() end },
      } } },
    })
  end },
  { "button", function(ui)
    widgets.button(ui, { id = "b", rect = rect.new(10, 40, 100, 28), label = "Button" })
  end },
  { "checkbox", function(ui)
    widgets.checkbox(ui, { id = "c", rect = rect.new(10, 76, 150, 24), value = true, label = "Check" })
  end },
  { "toggle", function(ui)
    widgets.toggle(ui, { id = "tg", rect = rect.new(10, 104, 80, 24), value = false, label = "Toggle" })
  end },
  { "radio", function(ui)
    widgets.radio(ui, { id = "r", rect = rect.new(10, 136, 150, 50), value = 1,
      options = { { value = 1, label = "One" }, { value = 2, label = "Two" } } })
  end },
  { "slider", function(ui)
    widgets.slider(ui, { id = "sl", rect = rect.new(10, 196, 160, 24), value = 0.5 })
  end },
  { "progress", function(ui)
    widgets.progress(ui, { id = "pr", rect = rect.new(10, 228, 160, 12), ratio = 0.4, label = "Load" })
    widgets.activity(ui, { rect = rect.new(180, 228, 18, 18) })
  end },
  { "tabs", function(ui)
    widgets.tabs(ui, { id = "tb", rect = rect.new(10, 252, 200, 28), index = 1,
      items = { { label = "A" }, { label = "B" } } })
  end },
  { "field", function(ui)
    field.widget(ui, { id = "f", rect = rect.new(10, 292, 200, 30), value = "text" })
  end },
  { "field, empty, with a placeholder and a label", function(ui)
    field.widget(ui, { id = "f2", rect = rect.new(900, 300, 200, 30), value = "",
      placeholder = "a hint that is long enough to reach the edge", label = "Name" })
  end },
  { "list rows with long labels and a trailing badge", function(ui)
    local rows = { { label = string.rep("long label ", 6), tag = "beta" }, { label = "short" } }
    list.widget(ui, { id = "li2", rect = rect.new(900, 360, 220, 60), items = rows,
      trailing_width = function(item) return item.tag and widgets.badge_size(ui, item.tag) or 0 end,
      trailing = function(item, strip) widgets.badge(ui, { rect = strip, text = item.tag }) end })
  end },
  { "select", function(ui)
    select.widget(ui, { id = "se", rect = rect.new(10, 330, 200, 30), value = "a",
      options = { { value = "a", label = "A" }, { value = "b", label = "B" } } })
  end },
  { "spinner", function(ui)
    spinner.widget(ui, { id = "sp", rect = rect.new(10, 368, 120, 30), value = 3 })
  end },
  { "datepicker", function(ui)
    datepicker.widget(ui, { id = "dp", rect = rect.new(10, 406, 200, 30), value = "2026-10-19",
      today = "2026-10-19" })
  end },
  { "colorpicker", function(ui)
    colorpicker.widget(ui, { id = "cp", rect = rect.new(10, 446, 200, 30),
      value = { 0.4, 0.9, 0.7, 1 } })
  end },
  { "list", function(ui)
    list.widget(ui, { id = "li", rect = rect.new(230, 40, 220, 180), items = ITEMS,
      selected = { [1] = true }, multi = true })
  end },
  { "list.table", function(ui)
    list.table(ui, { id = "ta", rect = rect.new(230, 230, 300, 200), items = ITEMS, selected = 1,
      columns = { { label = "Name", key = "name", width = 0.6 },
        { label = "Kind", key = "label", width = 0.4 } } })
  end },
  { "tree", function(ui)
    tree.widget(ui, { id = "tr", rect = rect.new(230, 440, 220, 120),
      items = { { key = "root", label = "root", depth = 1, has_children = true } } })
  end },
  { "tabbar", function(ui)
    tabbar.widget(ui, { id = "tabs", rect = rect.new(470, 40, 300, 34), index = 1,
      tabs = { { id = "a", label = "a.lua", closable = true }, { id = "b", label = "b.lua" } } })
  end },
  { "dock", function(ui)
    dock.widget(ui, { id = "dk", rect = rect.new(470, 90, 300, 180),
      layout = dock.split({ axis = "x", ratio = 0.4, a = dock.pane("a"), b = dock.pane("b") }),
      min = 40, gap = 8 })
  end },
  { "propertygrid", function(ui)
    grid.widget(ui, { id = "pg", rect = rect.new(470, 290, 300, 150), items = {
      { kind = "section", label = "General" },
      { key = "name", label = "Name", kind = "text", value = "x" },
      { key = "strict", label = "Strict", kind = "bool", value = true },
    } })
  end },
  { "rich", function(ui)
    local t = ui.theme
    rich.widget(ui, { id = "ri", rect = rect.new(470, 450, 300, 100), spans = {
      { text = "Rich ", font = t.font.body, color = t.color.ink },
      { text = "link", font = t.font.body, color = t.color.accent, link = "docs" },
      { text = " text.", font = t.font.body, color = t.color.ink_dim },
    } })
  end },
  { "image", function(ui)
    image.widget(ui, { id = "im", rect = rect.new(800, 40, 100, 80), path = "missing.png",
      placeholder = "IM" })
  end },
  { "icon button + tooltip", function(ui)
    icons.button(ui, { id = "ic", rect = rect.new(800, 130, 30, 30), icon = "gear", label = "Settings" })
    tooltip.widget(ui, { id = "ic", text = "Settings", delay = 0 })
  end },
  { "dialog", function(ui)
    dialog.open(ui, "dlg", {
      title = "Dialog", fields = { { key = "value", label = "Value", value = "v" } },
      buttons = { { label = "OK", value = true, default = true } },
    })
    dialog.draw(ui, "dlg")
  end },
  { "filedialog", function(ui, program)
    filedialog.open(ui, "fd", { path = program["path"] or "/", mode = "open" })
    filedialog.draw(ui, "fd")
  end },
  { "context menu", function(ui)
    menu.open_context(ui, "ctx", 820, 200, { { label = "One", action = function() end } })
    menu.context(ui, "ctx")
  end },
  { "feed with stamps, wrapping and a clickable entry", function(ui)
    feed.widget(ui, { id = "fe", rect = rect.new(900, 440, 220, 90), timestamps = true, clickable = true,
      entries = { { id = 1, text = "Bravo: " .. string.rep("long radio line ", 4), time = 61 },
        { id = 2, text = "Alpha: copy", time = 75 } } })
  end },
  { "toast", function(ui)
    dialog.toast(ui, { id = "toast", text = "hello", seconds = 30 })
  end },
}

local function build(ui, program)
  for _, fixture in ipairs(FIXTURES) do fixture[2](ui, program) end
end

local function fake_directory(path)
  return { path = path, dirs = { "docs" }, files = { "a.lua" } }
end

local text_boxes, cropped, collide = helpers.text_boxes, helpers.text_cropped, helpers.text_collide

--- The rule, in one place, so the widget screen and the shell are held to the same one.
local function audit(t, zones, where)
  local seen, duplicates = {}, {}
  local unnamed = {}
  for _, zone in ipairs(zones) do
    if seen[zone.id] then
      duplicates[#duplicates + 1] = tostring(zone.id)
    end
    seen[zone.id] = true
    if zone.role == nil then
      duplicates[#duplicates + 1] = "no-role:" .. tostring(zone.id)
    end
    if zone.focusable and (zone.label == nil or zone.label == "") then
      unnamed[#unnamed + 1] = tostring(zone.id)
    end
  end

  t.eq(#duplicates, 0, where .. ": duplicate or unroled zones: " .. table.concat(duplicates, ", "))
  t.eq(#unnamed, 0, where .. ": focusable zones without a label: " .. table.concat(unnamed, ", "))
end

return function(t)
  t.test("every zone has an id, a role, and only one owner", function()
    local program = {}
    local s = helpers.screen(build, { program = program, width = 1200, height = 800 })
    s.backend.list_directory = fake_directory
    s:frame()
    s:frame()

    audit(t, s.ui.zones, "widgets")
  end)

  -- The identity audit above looks at no geometry: a hint printed through a field's value, or a
  -- row label through its badge, would pass it. So: each widget alone on a surface, and no two
  -- pieces of its text may touch.
  t.test("no widget paints two pieces of text into the same place", function()
    local collisions = {}
    for _, fixture in ipairs(FIXTURES) do
      local name, draw = fixture[1], fixture[2]
      local s = helpers.screen(draw, { program = {}, width = 1200, height = 800 })
      s.backend.list_directory = fake_directory
      s:frame(2)
      s.backend.clear_log()
      s:frame()
      for _, fault in ipairs(helpers.text_faults(s.backend.log, name)) do collisions[#collisions + 1] = fault end
    end
    t.eq(#collisions, 0, "overlapping text:\n      " .. table.concat(collisions, "\n      "))
  end)

  t.test("the geometry audit sees a collision when there is one", function()
    local s = helpers.screen(function(ui)
      local t_ = ui.theme
      text.draw(ui.backend, "value", 10, 10, { font = t_.font.body, color = t_.color.ink })
      text.draw(ui.backend, "hint", 30, 14, { font = t_.font.body, color = t_.color.mute })
    end)
    s:frame()
    local boxes = text_boxes(s.backend.log)
    t.eq(#boxes, 2)
    t.ok(collide(boxes[1], boxes[2]), "a hint printed through a value must count")
  end)

  t.test("the geometry audit sees text a one-line clip crops", function()
    local s = helpers.screen(function(ui)
      local t_ = ui.theme
      ui.backend.push_clip(0, 8, 200, 14)   -- a 30px control inset by 8: 14px for a 16px face
      text.draw(ui.backend, "glyph", 8, 8, { font = t_.font.body, color = t_.color.ink })
      ui.backend.pop_clip()
    end)
    s:frame()
    local boxes = text_boxes(s.backend.log)
    t.ok(cropped(boxes[1]), "the descenders are outside the clip")
  end)

  -- The shell *composes* the widgets above, so it is more zones than any one of them, and is built
  -- here too. A rule that stops at the components is a habit, not a rule: the assembled screen is
  -- the thing an agent actually has to operate.
  t.test("the desktop shell composes zones by the same rule", function()
    local stub = backend.stub({ width = 1100, height = 720 })
    local shell = Desktop.new({
      backend = stub,
      width = 1100,
      height = 720,
      title = "Starter",
      theme = theme.build({ backend = stub, font = false }),
      sidebar = {
        { label = "Overview", hint = "what this is" },
        { label = "Details", hint = "fields and controls" },
      },
      toolbar = function(ui, area)
        icons.button(ui, {
          id = "toolbar:new", rect = rect.new(area.x, area.y, area.h, area.h),
          icon = "plus", label = "New project",
        })
      end,
      build = function(ui, content)
        widgets.button(ui, {
          id = "page:save", rect = rect.new(content.x, content.y, 120, 28), label = "Save",
        })
      end,
    })
    shell:load()
    shell:update(1 / 60)
    shell:draw()

    t.ok(shell.ui:find_zone("desktop:sidebar"), "the shell's own rows register")
    t.ok(shell.ui:find_zone("toolbar:new"), "a control drawn in the toolbar seam is a zone")
    audit(t, shell.ui.zones, "desktop")
  end)
end
