-- Visual stress cases. Each page deliberately uses narrow rects, long strings, mixed scripts
-- and overlapping chrome; the screenshot is the assertion.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local select = require("modules.core.select")
local spinner = require("modules.core.spinner")
local menu = require("modules.core.menu")
local dock = require("modules.core.dock")
local windows = require("modules.core.windows")
local utf8x = require("modules.core.utf8x")
local icons = require("modules.core.icons")

local cases = {}

local function cps(...)
  local out = {}
  for _, cp in ipairs({ ... }) do out[#out + 1] = utf8x.char(cp) end
  return table.concat(out)
end

local function outline(ui, r, color)
  ui.backend.set_color(color or ui.theme.color.info)
  ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, 1)
end

local function label_box(ui, r, value, opts)
  opts = opts or {}
  widgets.label(ui, {
    rect = r, text = value, font = opts.font or ui.theme.font.body,
    color = opts.color or ui.theme.color.ink, ellipsize = opts.ellipsize,
    align = opts.align,
  })
  outline(ui, r, opts.outline)
end

local function panel(ui, r, title, right)
  return widgets.panel(ui, { rect = r, title = title, right = right })
end

local arabic = cps(0x645, 0x631, 0x62D, 0x628, 0x627) .. " "
  .. cps(0x628, 0x627, 0x644, 0x639, 0x627, 0x644, 0x645)
local hebrew = cps(0x5E9, 0x5DC, 0x5D5, 0x5DD)
local thai = cps(0x0E20, 0x0E32, 0x0E29, 0x0E32, 0x0E44, 0x0E17, 0x0E22)
local devanagari = cps(0x0928, 0x092E, 0x0938, 0x094D, 0x0924, 0x0947)

function cases.text(ui, content, program)
  local t = ui.theme
  local left, right = rect.split_x(content, 0.52, t.space.lg)
  local l = panel(ui, left, "Fixed-width text", "ellipsis")
  local y = l.y
  local rows = {
    { width = 84, value = "Supercalifragilisticexpialidocious" },
    { width = 120, value = "A long sentence that must not escape its own box." },
    { width = 180, value = "buttons and badges" },
  }
  for _, row in ipairs(rows) do
    label_box(ui, rect.new(l.x, y, row.width, 20), row.value, { outline = t.color.info })
    label_box(ui, rect.new(l.x + row.width + 12, y, math.max(50, l.w - row.width - 12), 20),
      "(this side is just a ruler)", { color = t.color.faint })
    y = y + 26
  end
  y = y + 8
  label_box(ui, rect.new(l.x, y, 150, 20), "no ellipsis on purpose: " .. string.rep("W", 22),
    { ellipsize = false, outline = t.color.bad })
  y = y + 30
  local bw = math.floor((l.w - t.space.sm) / 2)
  widgets.button(ui, {
    id = "visual:long-button", rect = rect.new(l.x, y, bw, t.control),
    label = "A button label that is far too long for its width",
  })
  widgets.badge(ui, {
    rect = rect.new(l.x + bw + t.space.sm, y, l.w - bw - t.space.sm, t.control),
    text = "a-very-long-badge-value", tone = t.color.warn,
  })
  y = y + t.control + 18
  text.draw(ui.backend, "A paragraph in a 220px column:", l.x, y,
    { font = t.font.small, color = t.color.mute })
  y = y + 18
  text.paragraph(ui.backend,
    "Wrapping is greedy and codepoint-based; this sentence is long enough to wrap in a narrow "
      .. "measure and still leave a visible margin.",
    l.x, y, 220, { font = t.font.body, color = t.color.ink_dim })

  local r = panel(ui, right, "Cells and headers", "table")
  local rows_data = {}
  for index = 1, 12 do
    rows_data[index] = {
      name = "row-" .. index .. "-" .. string.rep("x", 18),
      kind = index % 2 == 0 and "even" or "odd",
      note = "A note with a long unbroken token " .. string.rep("Z", 24),
    }
  end
  list.table(ui, {
    id = "visual:tight-table", rect = r, items = rows_data, selected = program.table or 1,
    row_height = 24, frozen = 1,
    columns = {
      { label = "Name", key = "name", width = 110 },
      { label = "Kind", key = "kind", width = 70 },
      { label = "A long header for a narrow cell", key = "note", width = 150 },
    },
  })
end

function cases.bidi(ui, content, program)
  local t = ui.theme
  local left, right = rect.split_x(content, 0.5, t.space.lg)
  local l = panel(ui, left, "RTL and shaping", "logical -> visual")
  local y = l.y
  label_box(ui, rect.new(l.x, y, l.w, 22), arabic, { color = t.color.ink })
  y = y + 28
  label_box(ui, rect.new(l.x, y, l.w, 22), hebrew .. " " .. hebrew, { color = t.color.ink })
  y = y + 28
  label_box(ui, rect.new(l.x, y, l.w, 22), "abc " .. arabic .. " 123",
    { color = t.color.ink_dim })
  y = y + 28
  label_box(ui, rect.new(l.x, y, l.w, 22), "(" .. hebrew .. ") [abc] {123}",
    { color = t.color.ink_dim })
  y = y + 28
  widgets.label(ui, { rect = rect.new(l.x, y, l.w, 18), text = "RTL field",
    font = t.font.small, color = t.color.mute })
  y = y + 18
  program.rtl = field.widget(ui, {
    id = "visual:rtl", rect = rect.new(l.x, y, l.w, t.control),
    value = program.rtl or (arabic .. " 123"),
  }) or program.rtl
  y = y + t.control + 16
  text.draw(ui.backend, "Long RTL line in a 280px box:", l.x, y,
    { font = t.font.small, color = t.color.mute })
  y = y + 18
  label_box(ui, rect.new(l.x, y, 280, 44), arabic .. " " .. arabic .. " " .. hebrew,
    { color = t.color.ink_dim })

  local r = panel(ui, right, "Fallback scripts", "no GSUB")
  y = r.y
  label_box(ui, rect.new(r.x, y, r.w, 22), "Thai: " .. thai, { color = t.color.ink })
  y = y + 28
  label_box(ui, rect.new(r.x, y, r.w, 22), "Devanagari: " .. devanagari, { color = t.color.ink })
  y = y + 28
  text.paragraph(ui.backend,
    "These are fallback glyphs, not a shaping engine. If they render disconnected or with "
      .. "marks in the wrong place, that is the known GSUB gap, not a clipping bug.",
    r.x, y, r.w, { font = t.font.small, color = t.color.mute })
  y = y + 64
  widgets.badge(ui, { rect = rect.new(r.x, y, 130, 24), text = "fallback: on", tone = t.color.ok })
  widgets.badge(ui, { rect = rect.new(r.x + 138, y, 120, 24), text = "shaping: partial",
    tone = t.color.warn })
end

function cases.grid(ui, content, program)
  local t = ui.theme
  local p = panel(ui, content, "Frozen columns and a detail band", "stress")
  local items = {}
  for index = 1, 30 do
    items[index] = {
      name = "record-" .. string.format("%02d", index) .. "-" .. string.rep("n", 10),
      kind = index % 3 == 0 and "folder" or "file",
      size = tostring(index * 137) .. " B",
      modified = "2026-02-" .. string.format("%02d", (index % 28) + 1),
      path = "/very/long/path/that/keeps/going/" .. string.rep("segment/", 5) .. index,
    }
  end
  program.grid = list.table(ui, {
    id = "visual:grid", rect = p, items = items, selected = program.grid or 1,
    row_height = 26, frozen = 1, detail_height = 44, sort = { key = "name", dir = 1 },
    detail = function(item, r)
      text.draw(ui.backend, item.name .. " - " .. item.path, r.x + 10, r.y + 8,
        { font = t.font.small, color = t.color.ink_dim })
    end,
    columns = {
      { label = "Name", key = "name", width = 170 },
      { label = "Kind", key = "kind", width = 80 },
      { label = "Size", key = "size", width = 90, align = "right" },
      { label = "Modified", key = "modified", width = 120, align = "right" },
      { label = "Path", key = "path", width = 360 },
    },
  }) or program.grid
end

function cases.controls(ui, content, program)
  local t = ui.theme
  local columns = rect.cols(content, { 0.34, 0.32, 0.34 }, t.space.lg)
  local a, b, c = columns[1], columns[2], columns[3]
  local p1 = panel(ui, a, "Narrow controls", "240px")
  local y = p1.y
  program.check = widgets.checkbox(ui, {
    id = "visual:check", rect = rect.new(p1.x, y, p1.w, 24),
    label = "A checkbox whose label is deliberately too long", value = program.check,
  }) or program.check
  y = y + 30
  program.switch = widgets.toggle(ui, {
    id = "visual:switch", rect = rect.new(p1.x, y, p1.w, 24),
    label = "A switch with a long label", value = program.switch,
  }) or program.switch
  y = y + 30
  program.radio = widgets.radio(ui, {
    id = "visual:radio", rect = rect.new(p1.x, y, p1.w, 86),
    value = program.radio or "One",
    options = {
      { value = "One option with a very long name", label = "One option with a very long name" },
      { value = "Two", label = "Two" },
      { value = "Three", label = "Three" },
    },
  }) or program.radio
  y = y + 96
  program.slider = widgets.slider(ui, {
    id = "visual:slider", rect = rect.new(p1.x, y, p1.w, 28),
    value = program.slider or 0.65,
  }) or program.slider
  y = y + 38
  widgets.progress(ui, {
    rect = rect.new(p1.x, y, p1.w, 10), ratio = 0.73, label = "73%",
  })
  y = y + 24
  widgets.activity(ui, { rect = rect.new(p1.x, y, 22, 22) })

  local p2 = panel(ui, b, "Fields", "clipping")
  y = p2.y
  program.password = field.widget(ui, {
    id = "visual:password", rect = rect.new(p2.x, y, p2.w, t.control),
    value = "correct horse battery staple", password = true,
  }) or program.password
  y = y + t.control + 8
  field.widget(ui, {
    id = "visual:readonly", rect = rect.new(p2.x, y, p2.w, t.control),
    value = "readonly text that is longer than the field", readonly = true,
  })
  y = y + t.control + 10
  program.select = select.widget(ui, {
    id = "visual:select", rect = rect.new(p2.x, y, p2.w, t.control),
    value = program.select or "An option with a very long label",
    options = { "Short", "An option with a very long label", "Another" },
  }) or program.select
  y = y + t.control + 10
  program.spinner = spinner.widget(ui, {
    id = "visual:spinner", rect = rect.new(p2.x, y, p2.w, t.control),
    value = program.spinner or 99, min = 0, max = 99,
  }) or program.spinner
  y = y + t.control + 18
  program.note = field.widget(ui, {
    id = "visual:note", rect = rect.new(p2.x, y, p2.w, 110),
    value = program.note or "A multiline field with a long line that should scroll horizontally.\n"
      .. string.rep("0123456789", 12),
    multiline = true,
  }) or program.note

  local p3 = panel(ui, c, "Tabs and overflow", "clipped")
  y = p3.y
  program.tab = widgets.tabs(ui, {
    id = "visual:tabs", rect = rect.new(p3.x, y, p3.w, 30), index = program.tab or 2,
    items = { "Overview", "A very long tab name", "Settings" },
  }) or program.tab
  y = y + 42
  text.paragraph(ui.backend,
    "Long labels in tabs and buttons are centred, ellipsized and clipped by the widget rect. "
      .. "Nothing here should paint outside its panel.",
    p3.x, y, p3.w, { font = t.font.body, color = t.color.ink_dim })
  y = y + 86
  widgets.button(ui, {
    id = "visual:wide", rect = rect.new(p3.x, y, p3.w, t.control),
    label = "A button with a label that will not fit", kind = "danger",
  })
  y = y + t.control + 10
  widgets.button(ui, {
    id = "visual:disabled", rect = rect.new(p3.x, y, p3.w, t.control),
    label = "Disabled button", enabled = false,
  })
end

function cases.overlays(ui, content, program, shell)
  local t = ui.theme
  local p = panel(ui, content, "Overlays", "menu, dialog, context, toast")
  if not program.overlay_opened then
    program.overlay_opened = true
    shell:notify("A toast with a message that is longer than usual", "warn", 30)
    menu.open_context(ui, "visual", p.x + 40, p.y + 50, {
      { label = "A context item with a very long label", action = function() end },
      { label = "Short", action = function() end },
      { separator = true },
      { label = "Disabled item", enabled = false },
    })
    ui:state("menubar:desktop").open = 1
    ui:state("menubar:desktop").hot = 1
  end
  text.paragraph(ui.backend,
    "The menubar, context menu, modal wash and toast are drawn in layers over this page. "
      .. "Check that none of them clip against the content rect.",
    p.x, p.y, p.w, { font = t.font.body, color = t.color.ink_dim })
  menu.context(ui, "visual")
end

function cases.dialog(ui, content, program, shell)
  local t = ui.theme
  local p = panel(ui, content, "Modal dialog", "one layer")
  if not program.dialog_opened then
    program.dialog_opened = true
    shell:open_dialog("visual", {
      title = "A dialog with a long title for a narrow screen",
      body = "This body is intentionally long so wrapping, the panel width and the button row "
        .. "are all visible in one frame.\n\nA second paragraph checks spacing.",
      width = 420,
      buttons = {
        { label = "A long cancel label", value = false, key = "esc" },
        { label = "Accept", value = true, kind = "primary", default = true },
      },
    })
    shell:notify("A toast under a modal is still drawn above the content", "warn", 30)
  end
  text.paragraph(ui.backend,
    "The dialog owns a modal layer; click outside or press Escape to close it. The toast is a "
      .. "non-capturing layer at the bottom.",
    p.x, p.y, p.w, { font = t.font.body, color = t.color.ink_dim })
end

function cases.dock(ui, content, program)
  local t = ui.theme
  if not program.layout then
    program.layout = dock.split({
      axis = "x", ratio = 0.3,
      a = dock.pane("side"),
      b = dock.split({
        axis = "y", ratio = 0.62,
        a = dock.pane("main"),
        b = dock.pane("console"),
      }),
    })
  end
  local panes = dock.widget(ui, {
    id = "visual", rect = content, layout = program.layout, min = 80, gap = 8,
  })
  local titles = {
    side = "A long sidebar title that may not fit",
    main = "Main pane with a long title",
    console = "Console",
  }
  for id, r in pairs(panes) do
    local p = panel(ui, r, titles[id], id)
    text.paragraph(ui.backend,
      "Pane " .. id .. " has a rect computed by the dock tree. Resize the split and this text "
        .. "must wrap, not spill across the gutter.",
      p.x, p.y, p.w, { font = t.font.small, color = t.color.ink_dim })
  end
end

function cases.windows(ui, content, program)
  local t = ui.theme
  if not program.window_set then
    program.window_set = windows.new({ rect = content })
    local specs = {
      { id = "one", title = "A very long window title for the first frame",
        rect = rect.new(content.x + 30, content.y + 30, 380, 230) },
      { id = "two", title = "Second", rect = rect.new(content.x + 250, content.y + 170, 360, 220) },
      { id = "three", title = "Third", rect = rect.new(content.x + 520, content.y + 90, 320, 210) },
    }
    for _, spec in ipairs(specs) do
      program.window_set:add({
        id = spec.id, title = spec.title, rect = spec.rect,
        build = function(u, r, win)
          text.paragraph(u.backend,
            win.title .. " content wraps inside the frame. The title bar, close button and "
              .. "resize grip must stay inside the window.",
            r.x + 10, r.y + 10, r.w - 20,
            { font = t.font.small, color = t.color.ink_dim })
          widgets.button(u, {
            id = "win:" .. win.id .. ":button",
            rect = rect.new(r.x + 10, r.y + r.h - t.control - 10, 150, t.control),
            label = "A long button label",
          })
        end,
      })
    end
  end
  program.window_set.rect = content
  program.window_set:draw(ui)
end

cases.names = {
  { label = "Text", hint = "ellipsis, overflow, cells", icon = "file" },
  { label = "Bidi", hint = "RTL, fallback, brackets", icon = "info" },
  { label = "Grid", hint = "frozen columns, detail", icon = "folder" },
  { label = "Controls", hint = "narrow fields and tabs", icon = "gear" },
  { label = "Overlays", hint = "menu, modal, toast", icon = "warning" },
  { label = "Dock", hint = "split gutters and wrapping", icon = "file" },
  { label = "Windows", hint = "floating frames at stress", icon = "plus" },
  { label = "Dialog", hint = "modal wash and toast", icon = "warning" },
}

return cases
