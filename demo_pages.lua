-- The gallery's pages, kept out of the host file. Each one is a plain function of
-- (ui, rect, env), so the demo reads as a tour and `main.lua` stays about the window.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local dialog = require("modules.core.dialog")
local select = require("modules.core.select")
local spinner = require("modules.core.spinner")
local tree = require("modules.core.tree")
local icons = require("modules.core.icons")
local image = require("modules.core.image")
local tooltip = require("modules.core.tooltip")
local windows = require("modules.core.windows")
local filedialog = require("modules.core.filedialog")
local datepicker = require("modules.core.datepicker")
local colorpicker = require("modules.core.colorpicker")
local rich = require("modules.core.rich")
local tabbar = require("modules.core.tabbar")
local bidi = require("modules.core.bidi")
local dock = require("modules.core.dock")
local grid = require("modules.core.propertygrid")
local utf8x = require("modules.core.utf8x")

local pages = {}
local program, actions

--- The host hands the pages its model once, after `new_program`. A page is still a plain
--- function of (ui, rect); it reads the shared demo model through this one seam.
function pages.attach(model, handlers)
  program = model
  actions = handlers or {}
end

--- The gallery's New project dialog. Its result goes to the attached model's status line.
function pages.open_new_project(ui)
  dialog.open(ui, "new-project", {
    title = "New project",
    body = "The dialog owns its fields and its result. Validation refuses to close.",
    fields = {
      { key = "name", label = "Name", placeholder = "shopcart" },
      { key = "path", label = "Folder", placeholder = "~/Projects" },
    },
    buttons = {
      { label = "Cancel", value = false },
      { label = "Create", value = true, kind = "primary", default = true },
    },
    validate = function(values)
      if values.name == nil or values.name == "" then return false, "A name is required." end
      if #values.name < 3 then return false, "At least three characters, please." end
      return true
    end,
    on_result = function(result)
      if result.value then
        program.message = "Created " .. tostring(result.values.name) .. " in " .. tostring(result.values.path)
        dialog.toast(ui, { id = "made", text = "Project created", tone = ui.theme.color.ok })
      else
        program.message = "New project cancelled."
      end
    end,
  })
end

local function act(name, ...)
  if actions[name] then return actions[name](...) end
end

--- The gallery's menubar items, built from the attached model and handlers (`open_new`, `about`,
--- `theme(name)`, `quit`), so a spec can pick the very items the window shows.
function pages.menus()
  local themes = {}
  for _, entry in ipairs(require("modules.core.theme").list()) do
    themes[#themes + 1] = { label = entry.name, checked = function() return program.theme == entry.id end,
      action = function() act("theme", entry.id) end }
  end
  return {
    { label = "File", items = {
      { label = "New project…", key = "mod+n", action = function() act("open_new") end },
      { label = "Save", key = "mod+s", action = function() program.message = "Saved (pretend)." end },
      { separator = true },
      { label = "Theme", items = themes },
      { separator = true },
      { label = "Quit", key = "mod+q", action = function() act("quit") end },
    } },
    { label = "View", items = {
      { label = "Controls", action = function() program.page = 1 end },
      { label = "Text", action = function() program.page = 2 end },
      { label = "Lists", action = function() program.page = 3 end },
      { label = "Files", action = function() program.page = 4 end },
      { label = "Overlays", action = function() program.page = 5 end },
      { label = "Layout", action = function() program.page = 6 end },
      { label = "Pickers", action = function() program.page = 7 end },
      { separator = true },
      { label = "Wide sidebar", checked = function() return program.ratio > 0.3 end,
        action = function() program.ratio = program.ratio > 0.3 and 0.24 or 0.36 end },
    } },
    { label = "Help", items = {
      { label = "About ai-wright", action = function() act("about") end },
      { label = "Keyboard", key = "f1", action = function() program.message = "tab moves focus; enter activates; esc closes." end },
    } },
  }
end

local ROWS = {}
for index = 1, 40 do
  ROWS[index] = {
    label = "record-" .. string.format("%02d", index),
    name = "record-" .. string.format("%02d", index) .. ".json",
    size = (index * 1337) .. " B",
    modified = "2026-0" .. ((index % 9) + 1) .. "-" .. string.format("%02d", (index % 27) + 1),
  }
end

--- The gallery's model: everything the pages read and change. `page` is the page to open on.
function pages.model(page)
  return {
    page = page or 1,
    ratio = 0.24,
    pick = 1,
    checked = true,
    toggled = true,
    radio = "grid",
    volume = 0.45,
    tab = 1,
    name = "",
    secret = "hunter2",
    note = "The library owns the editing session.\nThe program owns the value.\n\nArrows, home/end, shift+click,\ndouble-click. Ctrl+Z walks back.",
    rows = ROWS,
    selected = 1,
    multi = { [1] = true },
    table_selected = 1,
    sort = { key = "name", dir = 1 },
    layout = "grid",
    workers = 4,
    tree_selected = "modules/core/init.lua",
    due = "2026-10-19",
    accent = { 0.43, 0.90, 0.70, 1 },
    tabs = {
      { id = "init", label = "init.lua", closable = true },
      { id = "router", label = "router.lua", closable = true },
      { id = "field", label = "field.lua", closable = false },
    },
    tab_index = 1,
    rich_clicks = 0,
    dock = dock.split({
      axis = "x", ratio = 0.31,
      a = dock.pane("resizable"),
      b = dock.split({ axis = "y", ratio = 0.55, a = dock.pane("stacked"), b = dock.pane("notes") }),
    }),
    rtl = "مرحبا 123",
    message = "Ready.",
    theme = "dark",
  }
end

local TREE = {
  { key = "ai-wright", label = "ai-wright", depth = 1, has_children = true, expanded = true },
  { key = "modules/core/init.lua", label = "init.lua", depth = 2, badge = "599" },
  { key = "modules/core/router.lua", label = "router.lua", depth = 2, badge = "250" },
  { key = "modules/core/field.lua", label = "field.lua", depth = 2, badge = "390" },
  { key = "modules/core/list.lua", label = "list.lua", depth = 2, badge = "290" },
  { key = "modules/core/tree.lua", label = "tree.lua", depth = 2, badge = "250" },
  { key = "modules/core/menu.lua", label = "menu.lua", depth = 2, badge = "480" },
  { key = "modules/core/dialog.lua", label = "dialog.lua", depth = 2, badge = "330" },
  { key = "modules/core/spec", label = "spec", depth = 2, has_children = true },
  { key = "modules/core/spec/core_spec.lua", label = "core_spec.lua", depth = 3, badge = "9" },
  { key = "modules/core/spec/field_spec.lua", label = "field_spec.lua", depth = 3, badge = "13" },
  { key = "tools", label = "tools", depth = 1, has_children = true },
  { key = "tools/shots.sh", label = "shots.sh", depth = 2 },
}


function pages.controls(ui, area)
  local t = ui.theme
  local left, right = rect.split_x(area, 0.5, t.space.lg)

  local panel = widgets.panel(ui, { rect = left, title = "Buttons" })
  -- Buttons and icons run left to right and wrap at the panel's edge: a narrow window moves
  -- one to the next row instead of drawing it over the panel beside this one.
  local x, y, row_h = panel.x, panel.y, 0
  local function place(w, h, gap)
    if x > panel.x and x + w > panel.x + panel.w then x, y, row_h = panel.x, y + row_h + t.space.sm, 0 end
    local r = rect.new(x, y, w, h)
    x, row_h = x + w + gap, math.max(row_h, h)
    return r
  end
  local function next_row(gap)
    x, y, row_h = panel.x, y + row_h + gap, 0
  end
  local function button_rect(label)
    return place(math.max(4 * t.control, widgets.button_width(ui, label)), t.control, t.space.md)
  end
  if widgets.button(ui, { id = "btn:default", rect = button_rect("Default"), label = "Default" }) then
    program.message = "Default pressed."
  end
  if widgets.button(ui, { id = "btn:primary", rect = button_rect("Primary"), label = "Primary", kind = "primary" }) then
    program.message = "Primary pressed."
  end
  if widgets.button(ui, { id = "btn:ghost", rect = button_rect("Ghost"), label = "Ghost", kind = "ghost" }) then
    program.message = "Ghost pressed."
  end
  next_row(t.space.sm)
  if widgets.button(ui, { id = "btn:danger", rect = button_rect("Danger"), label = "Danger", kind = "danger" }) then
    program.message = "Nothing was deleted. Promise."
  end
  widgets.button(ui, { id = "btn:off", rect = button_rect("Disabled"), label = "Disabled", enabled = false })
  next_row(t.space.sm)

  local icon_names = { "plus", "minus", "search", "gear", "play", "stop", "warning", "info" }
  for _, name in ipairs(icon_names) do
    if icons.button(ui, { id = "icon:" .. name, rect = place(t.control, t.control, t.space.xs), icon = name, label = name }) then
      program.message = "Icon " .. name
    end
    tooltip.widget(ui, { id = "icon:" .. name, text = "Icon: " .. name })
  end
  next_row(t.space.sm * 2)

  program.checked = widgets.checkbox(ui, {
    id = "check", rect = rect.new(panel.x, y, panel.w, t.min_target), value = program.checked,
    label = "Checkbox with a label",
  })
  y = y + t.min_target + t.space.xs
  program.toggled = widgets.toggle(ui, {
    id = "toggle", rect = rect.new(panel.x, y, panel.w, t.min_target), value = program.toggled,
    label = "Switch",
  })
  y = y + t.min_target + t.space.md

  local lh = text.line_height(t.font.small)
  widgets.label(ui, { rect = rect.new(panel.x, y, panel.w, lh), text = "Radio group",
    font = t.font.small, color = t.color.mute })
  y = y + lh
  program.radio = widgets.radio(ui, {
    id = "radio", rect = rect.new(panel.x, y, panel.w, widgets.radio_height(ui, 3)), value = program.radio,
    options = {
      { value = "grid", label = "Grid" },
      { value = "list", label = "List" },
      { value = "board", label = "Board" },
    },
  })

  local panel2 = widgets.panel(ui, { rect = right, title = "Values" })
  -- Every label is a line of the small face tall and its control starts under it; the facts are
  -- one line each, and those that do not fit in the panel are left out.
  local y2 = panel2.y + t.space.sm
  text.draw(ui.backend, "Volume", panel2.x, y2, { font = t.font.small, color = t.color.mute })
  local slider_rect = rect.new(panel2.x, y2 + lh, panel2.w, t.min_target)
  program.volume = widgets.slider(ui, {
    id = "volume", rect = slider_rect, value = program.volume, min = 0, max = 1, step = 0.05,
  })
  text.draw(ui.backend, string.format("%d%%", math.floor(program.volume * 100 + 0.5)),
    panel2.x, y2, { font = t.font.small, color = t.color.faint, align = "right", width = panel2.w })

  y2 = slider_rect.y + slider_rect.h + t.space.lg
  widgets.label(ui, { rect = rect.new(panel2.x, y2, panel2.w, lh), text = "Progress",
    font = t.font.small, color = t.color.mute })
  local spin = t.space.lg + t.space.xs
  local bar = rect.new(panel2.x, y2 + lh, panel2.w - spin - t.space.sm, t.space.lg)
  widgets.progress(ui, {
    rect = bar,
    ratio = 0.35 + 0.25 * (1 + math.sin(ui.time * 0.9)) / 2,
    label = "working",
  })
  widgets.activity(ui, { rect = rect.new(panel2.x + panel2.w - spin, bar.y + (bar.h - spin) / 2, spin, spin) })

  y2 = bar.y + bar.h + t.space.lg + t.space.xs
  widgets.label(ui, { rect = rect.new(panel2.x, y2, panel2.w, lh), text = "Tabs",
    font = t.font.small, color = t.color.mute })
  program.tab = widgets.tabs(ui, {
    id = "tabs", rect = rect.new(panel2.x, y2 + lh, panel2.w, t.control), index = program.tab,
    items = { { label = "Overview" }, { label = "Activity" }, { label = "Settings" } },
  })
  y2 = y2 + lh + t.control + t.space.md
  widgets.label(ui, { rect = rect.new(panel2.x, y2, panel2.w, lh), text = "Select",
    font = t.font.small, color = t.color.mute })
  program.layout, _ = select.widget(ui, {
    id = "layout", rect = rect.new(panel2.x, y2 + lh, panel2.w, t.control),
    value = program.layout, label = "Layout",
    options = { { value = "grid", label = "Grid" }, { value = "list", label = "List" },
      { value = "board", label = "Board" } },
  })
  y2 = y2 + lh + t.control + t.space.md

  local label_w = 3 * t.control
  widgets.label(ui, { rect = rect.new(panel2.x, text.middle(y2, t.control, t.font.small), label_w, lh),
    text = "Workers", font = t.font.small, color = t.color.mute })
  program.workers, _ = spinner.widget(ui, {
    id = "workers", rect = rect.new(panel2.x + label_w, y2, 3 * t.control + t.space.lg, t.control),
    value = program.workers, min = 1, max = 16, step = 1, label = "Workers",
  })
  y2 = y2 + t.control + t.space.md
  widgets.rule(ui, { rect = rect.new(panel2.x, y2, panel2.w, 1) })
  y2 = y2 + t.space.md
  local facts = {
    { "theme", program.theme },
    { "volume", string.format("%.2f", program.volume) },
    { "checked", tostring(program.checked) },
    { "layout", program.layout },
    { "workers", tostring(program.workers) },
    { "tab", tostring(program.tab) },
  }
  for _, fact in ipairs(facts) do
    if y2 + lh > panel2.y + panel2.h then break end
    text.draw(ui.backend, fact[1], panel2.x, y2, { font = t.font.small, color = t.color.mute })
    text.draw(ui.backend, fact[2], panel2.x, y2,
      { font = t.font.small, color = t.color.ink_dim, align = "right", width = panel2.w })
    y2 = y2 + lh
  end
end

function pages.text(ui, area)
  local t = ui.theme
  local left, right = rect.split_x(area, 0.46, t.space.lg)

  local panel = widgets.panel(ui, { rect = left, title = "Single line" })
  local y = panel.y
  local lh = text.line_height(t.font.small)
  widgets.label(ui, { rect = rect.new(panel.x, y, panel.w, lh), text = "Name",
    font = t.font.small, color = t.color.mute })
  program.name = field.widget(ui, {
    id = "name", rect = rect.new(panel.x, y + lh, panel.w, t.control),
    value = program.name, placeholder = "type, select, undo…",
  })
  y = y + lh + t.control + t.space.md

  widgets.label(ui, { rect = rect.new(panel.x, y, panel.w, lh), text = "Password",
    font = t.font.small, color = t.color.mute })
  program.secret = field.widget(ui, {
    id = "secret", rect = rect.new(panel.x, y + lh, panel.w, t.control),
    value = program.secret, password = true,
  })
  y = y + lh + t.control + t.space.md

  widgets.label(ui, { rect = rect.new(panel.x, y, panel.w, lh), text = "Read only",
    font = t.font.small, color = t.color.mute })
  field.widget(ui, {
    id = "readonly", rect = rect.new(panel.x, y + lh, panel.w, t.control),
    value = "selectable, not editable", readonly = true,
  })
  y = y + lh + t.control + t.space.md

  local ime_pre = utf8x.char(0x306B) .. utf8x.char(0x307B) .. utf8x.char(0x3093)
  local ime_commit = utf8x.char(0x65E5) .. utf8x.char(0x672C)
  local button_w = math.floor((panel.w - t.space.sm) / 2)
  if widgets.button(ui, { id = "ime:pre", rect = rect.new(panel.x, y, button_w, t.control),
    label = "IME pre-edit" }) then
    ui:focus_on("note")
    ui:queue_event({ type = "ime_preedit", text = ime_pre, start = 0, length = 0 })
    program.message = "Composing at the editor's caret."
  end
  if widgets.button(ui, { id = "ime:commit",
    rect = rect.new(panel.x + button_w + t.space.sm, y, button_w, t.control),
    label = "IME commit", kind = "primary" }) then
    ui:focus_on("note")
    ui:queue_event({ type = "ime_commit", text = ime_commit })
    program.message = "Committed the composition."
  end
  y = y + t.control + t.space.lg

  local arabic = utf8x.char(0x645) .. utf8x.char(0x631) .. utf8x.char(0x62D)
    .. utf8x.char(0x628) .. utf8x.char(0x627)
  local hebrew = utf8x.char(0x5E9) .. utf8x.char(0x5DC) .. utf8x.char(0x5D5)
    .. utf8x.char(0x5DD)
  local thai = utf8x.char(0x0E20) .. utf8x.char(0x0E32) .. utf8x.char(0x0E29)
    .. utf8x.char(0x0E32) .. utf8x.char(0x0E44) .. utf8x.char(0x0E17)
    .. utf8x.char(0x0E22)
  -- The sample lines give way first: in a short window the RTL field below them keeps its
  -- place in the panel and the lines that do not fit above it are left out.
  local bottom = panel.y + panel.h
  local field_h = lh + t.control + t.space.lg
  local samples = {
    { text = arabic .. " " .. utf8x.char(0x628) .. utf8x.char(0x627) .. utf8x.char(0x644)
      .. utf8x.char(0x639) .. utf8x.char(0x627) .. utf8x.char(0x644) .. utf8x.char(0x645),
      font = t.font.ui, color = t.color.ink },
    { text = hebrew .. " " .. hebrew, font = t.font.ui, color = t.color.ink },
    { text = "abc " .. arabic .. " 123", font = t.font.body, color = t.color.ink_dim },
    { text = "Thai: " .. thai, font = t.font.ui, color = t.color.ink },
  }
  for _, sample in ipairs(samples) do
    local sample_h = text.line_height(sample.font)
    if y + sample_h + field_h > bottom then break end
    widgets.label(ui, { rect = rect.new(panel.x, y, panel.w, sample_h), text = sample.text,
      font = sample.font, color = sample.color })
    y = y + sample_h
  end
  widgets.label(ui, { rect = rect.new(panel.x, y, panel.w, lh), text = "RTL field",
    font = t.font.small, color = t.color.mute })
  program.rtl = field.widget(ui, {
    id = "rtl", rect = rect.new(panel.x, y + lh, panel.w, t.control), value = program.rtl,
  })
  y = y + field_h

  -- Whole lines only: the note is left out a line at a time where the panel ends.
  text.paragraph(ui.backend, "Caret, selection and undo are codepoint-based: an emoji, an accent or a CJK glyph "
    .. "is one character to the arrows.", panel.x, y, panel.w,
    { font = t.font.small, color = t.color.faint, limit = bottom })

  local panel2 = widgets.panel(ui, { rect = right, title = "Editor", right = "multi-line" })
  -- The editor leaves one small line under it for the byte count, so the count is not drawn
  -- on the editor's border.
  local count_h = text.line_height(t.font.small)
  local editor = field.widget(ui, {
    id = "note", rect = rect.inset(panel2, 0, 0, 0, count_h + t.space.xs), value = program.note,
    multiline = true, wrap = true,
  })
  program.note = editor
  text.draw(ui.backend, #editor .. " bytes", panel2.x, panel2.y + panel2.h - count_h,
    { font = t.font.small, color = t.color.faint })
end

function pages.lists(ui, area)
  local t = ui.theme
  local left, right = rect.split_x(area, 0.38, t.space.lg)

  local chosen = 0
  for _ in pairs(program.multi) do chosen = chosen + 1 end
  local panel = widgets.panel(ui, {
    rect = left, title = "List", right = chosen .. " of " .. #program.rows,
  })
  local selected, activated = list.widget(ui, {
    id = "rows", rect = panel, items = program.rows, selected = program.multi, multi = true,
    label_of = function(item) return item.label end,
    on_move = function(from, to)
      local row = table.remove(program.rows, from)
      table.insert(program.rows, to, row)
      program.message = "Moved " .. tostring(row.label) .. " to " .. tostring(to)
    end,
  })
  program.multi = selected
  if activated then program.message = "Opened " .. tostring(program.rows[activated].label) end

  local panel2 = widgets.panel(ui, { rect = right, title = "Table" })
  local rows = {}
  for index, row in ipairs(program.rows) do rows[index] = row end
  if program.sort then
    local key, dir = program.sort.key, program.sort.dir or 1
    table.sort(rows, function(a, b)
      local left, right_value = a[key], b[key]
      if left == right_value then return false end
      if type(left) == "number" and type(right_value) == "number" then
        if dir > 0 then return left < right_value end
        return left > right_value
      end
      left, right_value = tostring(left), tostring(right_value)
      if dir > 0 then return left < right_value end
      return left > right_value
    end)
  end
  local function column_width(sample)
    return math.ceil(text.width(t.font.body, sample)) + t.space.sm * 2 + t.space.lg
  end
  local table_selected, _, requested = list.table(ui, {
    id = "table", rect = panel2, items = rows, selected = program.table_selected,
    sort = program.sort, frozen = 1,
    detail_height = t.space.sm * 3 + text.line_height(t.font.body) + text.line_height(t.font.small),
    detail = function(item, r)
      text.draw(ui.backend, tostring(item.name), r.x + t.space.md, r.y + t.space.sm,
        { font = t.font.body, color = t.color.ink })
      text.draw(ui.backend, "Size " .. tostring(item.size) .. "   " .. tostring(item.modified),
        r.x + t.space.md, r.y + t.space.sm + text.line_height(t.font.body), { font = t.font.small, color = t.color.mute })
    end,
    -- Columns as wide as their longest value, measured; together still wider than the panel,
    -- so the table scrolls sideways past its frozen first column.
    columns = {
      { label = "Name", key = "name", width = column_width("record-00.json") },
      { label = "Size", key = "size", width = column_width("00000 B"), align = "right" },
      { label = "Modified", key = "modified", width = column_width("0000-00-00"), align = "right" },
      { label = "Path", key = "name", width = 10 * t.control },
    },
  })
  program.table_selected = table_selected
  if requested then program.sort = requested end
end

function pages.windows(ui, area)
  local t = ui.theme
  program.win_name = program.win_name or "Untitled"
  program.win_note = program.win_note or "One layer, focus and z-order."
  if not program.window_set then
    program.window_set = windows.new({ rect = area })
    program.window_set:add({
      id = "win:inspector", title = "Inspector",
      -- Both start inside the area they are given, however small: a window whose close
      -- button starts off screen cannot be closed.
      rect = rect.new(area.x + 24, area.y + 18, math.min(340, area.w - 48), math.min(250, area.h - 36)),
      build = function(u, content)
        local y = content.y + 12
        program.win_name = field.widget(u, {
          id = "win:name", rect = rect.new(content.x + 12, y, content.w - 24, t.control),
          value = program.win_name, label = "Name",
        }) or program.win_name
        y = y + t.control + 24
        widgets.label(u, { rect = rect.new(content.x + 12, y, content.w - 24, 40),
          text = "Drag the title, resize from the corner, click another window to raise it.",
          font = t.font.small, color = t.color.mute })
      end,
    })
    program.window_set:add({
      id = "win:notes", title = "Notes",
      rect = rect.new(area.x + math.min(300, area.w - math.min(360, area.w - 48) - 24),
        area.y + math.min(150, area.h - math.min(240, area.h - 36) - 18),
        math.min(360, area.w - 48), math.min(240, area.h - 36)),
      build = function(u, content)
        program.win_note = field.widget(u, {
          id = "win:note", multiline = true,
          rect = rect.new(content.x + 12, content.y + 12, content.w - 24, content.h - 24),
          value = program.win_note,
        }) or program.win_note
      end,
    })
  end
  program.window_set.rect = area
  program.window_set:draw(ui)
  text.draw(ui.backend, "In-window windows: one UI root, independent layers.",
    area.x + t.space.xs, area.y + area.h - text.line_height(t.font.small), { font = t.font.small, color = t.color.faint })
end

function pages.files(ui, area)
  local t = ui.theme
  local left, right = rect.split_x(area, 0.44, t.space.lg)
  local panel = widgets.panel(ui, { rect = left, title = "Project", right = "tree" })
  local selected, activated = tree.widget(ui, {
    id = "files", rect = panel, items = TREE, selected = program.tree_selected,
    row_height = t.min_target, label = "Project files",
    on_toggle = function(key, open) program.message = key .. (open and " opened" or " closed") end,
  })
  program.tree_selected = selected
  if activated then program.message = "Opened " .. tostring(activated) end

  local panel2 = widgets.panel(ui, { rect = right, title = "Details" })
  local selected_name = tostring(program.tree_selected or "nothing")
  local extension = selected_name:match("%.([%w]+)$") or "none"
  local props = {
    { kind = "section", label = "Selected" },
    { key = "name", label = "Name", kind = "text", value = selected_name },
    { key = "kind", label = "Kind", kind = "choice", value = extension,
      options = { { value = "lua", label = "Lua" }, { value = "md", label = "Markdown" },
        { value = "sh", label = "Shell" }, { value = "none", label = "Other" } } },
    { key = "pinned", label = "Pinned", kind = "bool", value = false },
    { key = "lines", label = "Lines", kind = "number", value = 120, min = 0, max = 5000, step = 10 },
  }
  -- The grid gets every row it has and the preview what is left, up to its own size: a short
  -- window shrinks the picture, not the editors. The preview is sized from the theme, so it
  -- grows with the scale like everything around it.
  local preview_w = 5 * t.control
  local preview_h = math.floor(preview_w * 0.7)
  local prop_row = t.control + t.space.sm
  local grid_h = #props * prop_row + t.space.sm * 2
  local top_h = math.min(preview_w, panel2.h - grid_h - t.space.md - t.space.sm)
  if top_h < 2 then top_h = 0 end -- split_y reads 1 or less as a fraction
  local top, bottom = rect.split_y(panel2, top_h, t.space.md)
  image.widget(ui, {
    id = "preview", rect = rect.new(top.x, top.y, preview_w, math.min(preview_h, top.h)),
    path = "assets/does-not-exist.png", placeholder = "CH",
    tone = t.color.accent, fit = "cover", alt = "Project preview",
  })
  local name_h = text.line_height(t.font.ui)
  local info_x = top.x + preview_w + t.space.lg
  widgets.label(ui, {
    rect = rect.new(info_x, top.y, math.max(80, top.x + top.w - info_x), name_h),
    text = tostring(program.tree_selected or "nothing chosen"), font = t.font.ui, color = t.color.ink,
  })
  -- Whole lines, as many as the space above the grid holds.
  text.paragraph(ui.backend, "A tree is a flattened list with depth. The program owns the nodes; the library owns "
    .. "which branches are open.", info_x, top.y + name_h + t.space.xs, math.max(80, top.x + top.w - info_x),
    { font = t.font.small, color = t.color.faint, limit = top.y + top.h })
  widgets.rule(ui, { rect = rect.new(bottom.x, bottom.y, bottom.w, 1) })
  grid.widget(ui, {
    id = "fileprops:" .. selected_name, rect = rect.inset(bottom, 0, t.space.sm, 0, 0),
    row_height = prop_row, items = props,
    on_change = function(key, value)
      program.message = "File property: " .. key .. " = " .. tostring(value)
    end,
  })
end

function pages.pickers(ui, area)
  local t = ui.theme
  local left, right = rect.split_x(area, 0.38, t.space.lg)
  local panel = widgets.panel(ui, { rect = left, title = "Pickers" })
  local lh = text.line_height(t.font.small)
  -- The pickers draw their label a line above their rect.
  local y = panel.y + lh + 2
  program.due, _ = datepicker.widget(ui, {
    id = "due", rect = rect.new(panel.x, y, panel.w, t.control),
    value = program.due, label = "Due date", today = "2026-10-19",
    min = "2026-01-01", max = "2027-12-31",
  })
  y = y + t.control + t.space.xxl
  program.accent, _ = colorpicker.widget(ui, {
    id = "accent", rect = rect.new(panel.x, y, panel.w, t.control),
    value = program.accent, label = "Accent",
  })
  y = y + t.control + t.space.xxl
  widgets.rule(ui, { rect = rect.new(panel.x, y, panel.w, 1) })
  y = y + t.space.md

  local hebrew = utf8x.char(0x5D0) .. utf8x.char(0x5D1) .. utf8x.char(0x5D2)
  local sample = "abc " .. hebrew
  local facts = {
    { "date", tostring(program.due or "none") },
    { "accent", colorpicker.to_hex(program.accent) },
    { "bidi", bidi.base_direction(sample) .. " / " .. tostring(#bidi.runs(sample)) .. " runs" },
    { "link clicks", tostring(program.rich_clicks) },
  }
  for _, fact in ipairs(facts) do
    if y + lh > panel.y + panel.h then break end
    text.draw(ui.backend, fact[1], panel.x, y, { font = t.font.small, color = t.color.mute })
    text.draw(ui.backend, fact[2], panel.x, y,
      { font = t.font.small, color = t.color.ink_dim, align = "right", width = panel.w })
    y = y + lh
  end

  local strip, body = rect.split_y(right, t.control + t.space.sm, t.space.md)
  program.tab_index = tabbar.widget(ui, {
    id = "tabs", rect = strip, tabs = program.tabs, index = program.tab_index,
    on_close = function(tab_id)
      for index, tab in ipairs(program.tabs) do
        if tab.id == tab_id then table.remove(program.tabs, index) break end
      end
      if program.tab_index > #program.tabs then program.tab_index = math.max(1, #program.tabs) end
    end,
    on_move = function(from, to)
      local tab = table.remove(program.tabs, from)
      table.insert(program.tabs, to, tab)
      program.tab_index = to
    end,
    on_new = function()
      local name = "untitled-" .. tostring(#program.tabs + 1)
      table.insert(program.tabs, { id = name, label = name .. ".lua", closable = true })
      program.tab_index = #program.tabs
    end,
  })

  local panel2 = widgets.panel(ui, { rect = body, title = "Rich text", right = "spans + zones" })
  local spans = {
    { text = "Rich text is a span list, not a markup language. ", font = t.font.body, color = t.color.ink },
    { text = "This is a link", font = t.font.body, color = t.color.accent, underline = true, link = "docs" },
    { text = ", and it is a zone, so a click is a click. ", font = t.font.body, color = t.color.ink_dim },
    { text = "A bigger face ", font = t.font.title, color = t.color.ink },
    { text = "wraps across the line with the rest. ", font = t.font.small, color = t.color.mute },
    { text = "\n\nA newline starts a line. Layout is pure, so a caller can measure the "
      .. "paragraph before deciding how tall the panel has to be.", font = t.font.small,
      color = t.color.faint },
  }
  rich.widget(ui, {
    id = "rich", rect = panel2, spans = spans,
    on_link = function(link)
      program.rich_clicks = program.rich_clicks + 1
      program.message = "Rich text link: " .. tostring(link)
    end,
  })
end

function pages.overlays(ui, area)
  local t = ui.theme
  local panel = widgets.panel(ui, { rect = area, title = "Overlays" })
  local y = panel.y
  local specs = {
    { label = "Alert", run = function()
      dialog.alert(ui, "alert", { title = "Heads up", body = "An alert is a dialog with one button.",
        on_result = function() program.message = "Alert dismissed." end })
    end },
    { label = "Confirm", run = function()
      dialog.confirm(ui, "confirm", { title = "Delete the thing?", body = "The action is reversible in this demo.",
        ok = "Delete", kind = "danger",
        on_result = function(result) program.message = result.value and "Confirmed." or "Cancelled." end })
    end },
    { label = "Prompt", run = function()
      dialog.prompt(ui, "prompt", { title = "Rename", label = "New name", value = "untitled",
        on_result = function(result)
          if result.value then program.message = "Renamed to " .. tostring(result.values.value) end
        end })
    end },
  }
  -- Each column as wide as its longest label needs, so no label is cut short at any scale.
  local function column_width(labels)
    local w = 4 * t.control
    for _, label in ipairs(labels) do w = math.max(w, widgets.button_width(ui, label)) end
    return w
  end
  local w1 = column_width({ "Alert", "Confirm", "Prompt" })
  local w2 = column_width({ "New project…", "Toast", "Open file…" })
  for _, spec in ipairs(specs) do
    if widgets.button(ui, { id = "open:" .. spec.label, rect = rect.new(panel.x, y, w1, t.control),
      label = spec.label }) then
      spec.run()
    end
    y = y + t.control + t.space.sm
  end

  local x = panel.x + w1 + t.space.xl
  local y2 = panel.y
  if widgets.button(ui, { id = "open:new", rect = rect.new(x, y2, w2, t.control),
    label = "New project…", kind = "primary" }) then
    actions.open_new()
  end
  y2 = y2 + t.control + t.space.sm
  if widgets.button(ui, { id = "toast", rect = rect.new(x, y2, w2, t.control), label = "Toast" }) then
    dialog.toast(ui, { id = "hello", text = "That is a toast.", tone = t.color.ok })
  end
  y2 = y2 + t.control + t.space.sm
  if widgets.button(ui, { id = "open-file", rect = rect.new(x, y2, w2, t.control),
    label = "Open file…" }) then
    filedialog.open(ui, "open", {
      mode = "open",
      path = os.getenv("HOME") or "/",
      title = "Open a file",
      on_result = function(result)
        program.message = result.cancelled and "File dialog cancelled."
          or ("Chose " .. tostring(result.path))
      end,
    })
  end
  y2 = y2 + t.control + t.space.md
  widgets.label(ui, {
    rect = rect.new(x, y2, panel.x + panel.w - x, 100),
    text = "Right-click anywhere in this pane for a context menu. Menus and dialogs are "
      .. "layers: they own the pointer, they trap the focus, and escape always closes the top one.",
    font = t.font.small, color = t.color.faint, wrap = true,
  })
end

function pages.layout(ui, area)
  local t = ui.theme
  local panes = dock.widget(ui, {
    id = "layout", rect = area, layout = program.dock, min = 90, gap = t.space.lg,
  })

  local panel = widgets.panel(ui, { rect = panes.resizable, title = "Resizable (dock)" })
  text.paragraph(ui.backend, "Drag either divider. The tree stores one ratio per split and "
    .. "the geometry is derived every frame; nothing here is a second layout pass.",
    panel.x, panel.y, panel.w, { font = t.font.small, color = t.color.mute })

  local p2 = widgets.panel(ui, { rect = panes.stacked, title = "Stacked" })
  -- The message and its hint sit just above the button, measured, so they never meet it.
  local act = rect.align(p2, math.max(5 * t.control, widgets.button_width(ui, "Do the thing")), t.control, 0.5, 0.5)
  local empty_text, empty_hint = "An empty state says what is missing", "and offers the next action"
  local empty_h = text.height(empty_text, t.font.body, p2.w) + t.space.xs + text.height(empty_hint, t.font.small, p2.w)
  widgets.empty(ui, { rect = rect.new(p2.x, act.y - t.space.md - empty_h, p2.w, empty_h),
    text = empty_text, hint = empty_hint })
  if widgets.button(ui, { id = "empty:act", rect = act,
    label = "Do the thing", kind = "primary" }) then
    program.message = "Thing done."
  end

  local p3 = widgets.panel(ui, { rect = panes.notes, title = "Notes" })
  text.paragraph(ui.backend, "1024x640 is the floor: below it this pane would be dropped, not "
    .. "squashed. A layout that hides a pane it cannot fit is honest; one that halves every "
    .. "pane is not.", p3.x, p3.y, p3.w, { font = t.font.small, color = t.color.mute })
end

-- -- the 3D demo ---------------------------------------------------------
--
-- A small first-person game (`modules/demo3d`) shown in a panel and, with PLAY, given the
-- whole window. The page owns nothing of the game: it makes one, updates it, draws it into
-- a rectangle and puts ordinary widgets over it.

local demo = { game = nil, error = nil, saved = nil, level = "outpost" }
-- The outpost has everything in one map; the other two are smaller: a walled level, and open land at night.
local DEMO_LEVELS = { { id = "outpost", label = "THE OUTPOST" }, { id = "yard", label = "THE YARD" }, { id = "hill", label = "THE DARK HILL" } }

--- The demo game, made on first use. nil (and `pages.demo_error()`) when it cannot start.
function pages.demo_game()
  if demo.game or demo.error then return demo.game end
  local ok, result = pcall(function() return require("modules.demo3d").new({ snapshot = demo.saved, level = demo.level }) end)
  if ok then demo.game, demo.saved = result, nil else demo.error = tostring(result) end
  if demo.game then demo.game.profiler, demo.game.on_stuck = demo.profiler, demo.on_stuck end
  return demo.game
end

--- Development hooks from the host: a `modules.core.profile` to time the demo's parts
--- with, and a function told when the player pushes and goes nowhere.
function pages.demo_watch(profiler, on_stuck)
  demo.profiler, demo.on_stuck = profiler, on_stuck
  if demo.game then demo.game.profiler, demo.game.on_stuck = profiler, on_stuck end
end

--- How many rule ticks the demo has run since this was last asked.
function pages.demo_steps()
  local steps = demo.game and demo.game.steps or 0
  if demo.game then demo.game.steps = 0 end
  return steps
end

function pages.demo_error() return demo.error end

function pages.demo_update(dt, playing)
  if demo.game then demo.game:update(dt, playing) end
end

--- After the demo's code (or a 3D module) was reloaded: the same game, at the same moment,
--- on the new code. An error here is the reload's error, and the next call tries again
--- from the same saved moment.
function pages.demo_reload()
  if demo.game then
    demo.saved = demo.game:snapshot()
    demo.game:release()
    demo.game = nil
  end
  demo.error = nil
  if demo.saved then
    demo.game = require("modules.demo3d").new({ snapshot = demo.saved })
    demo.game.profiler, demo.game.on_stuck = demo.profiler, demo.on_stuck
    demo.saved = nil
  end
end

function pages.demo_state()
  return demo.game and demo.game:summary() or { error = demo.error }
end

local function demo_viewport(ui, area, game, preview)
  local t = ui.theme
  local stats = game and game:draw(area.x, area.y, area.w, area.h, preview)
  if not stats then
    -- no GPU (a headless run) or no game: say so instead of leaving a hole
    ui.backend.set_color(t.color.sunk)
    ui.backend.rect("fill", area.x, area.y, area.w, area.h, t.radius)
    text.draw(ui.backend, demo.error and "The 3D demo could not start." or "The 3D view needs a window.",
      area.x, area.y + area.h / 2 - 8, { font = t.font.small, color = t.color.mute, align = "center", width = area.w })
  end
  return stats
end

--- The gallery's 3D page: what the toolkit does, a live preview, and PLAY.
function pages.three_d(ui, area)
  local t = ui.theme
  local game = pages.demo_game()
  local info, view = rect.split_x(area, 300, t.space.lg)
  local panel = widgets.panel(ui, { rect = info, title = "3D" })
  local y = panel.y
  y = y + text.paragraph(ui.backend, "A small first-person game on the 3D modules: a building with a door and a lift, "
    .. "open land, a cave to walk or rope down into and dig, monsters that find their way, lights that cast "
    .. "moving shadows. The rules run with no window; this is only the picture.", panel.x, y, panel.w, { font = t.font.small, color = t.color.mute }) + t.space.md
  if widgets.button(ui, { id = "demo3d:play", rect = rect.new(panel.x, y, panel.w, t.control), label = "PLAY", kind = "primary",
    enabled = game ~= nil }) then
    if actions.play then actions.play() end
    program.message = "WASD moves, the mouse looks, click fires, space jumps, C ducks, E (or right click) holds a rope or rock, Esc opens the menu."
  end
  y = y + t.control + t.space.sm
  if widgets.button(ui, { id = "demo3d:restart", rect = rect.new(panel.x, y, panel.w, t.control), label = "RESTART", enabled = game ~= nil }) then
    game:restart()
    program.message = "The demo was restarted."
  end
  y = y + t.control + t.space.sm
  -- the next level in turn
  local other = DEMO_LEVELS[1]
  for index, entry in ipairs(DEMO_LEVELS) do
    if entry.id == demo.level then other = DEMO_LEVELS[index % #DEMO_LEVELS + 1] end
  end
  if widgets.button(ui, { id = "demo3d:level", rect = rect.new(panel.x, y, panel.w, t.control), label = "GO TO " .. other.label }) then
    demo.level = other.id
    if demo.game then demo.game:release() end
    demo.game, demo.error, demo.saved = nil, nil, nil
    program.message = "Level: " .. other.label
    game = pages.demo_game()
  end
  y = y + t.control + t.space.md
  local summary = pages.demo_state()
  local lines = demo.error and { demo.error } or {
    "level: " .. tostring(summary.level),
    "health: " .. tostring(summary.health) .. "   monsters: " .. tostring(summary.enemies),
    "tick: " .. tostring(summary.tick) .. "   " .. tostring(summary.status),
  }
  for _, line in ipairs(lines) do
    y = y + text.paragraph(ui.backend, line, panel.x, y, panel.w, { font = t.font.small, color = demo.error and t.color.danger or t.color.ink_dim }) + 2
  end
  local stats = demo_viewport(ui, view, game, true)
  if stats then
    text.draw(ui.backend, string.format("%d draws   %d triangles   %d lights   %d shadow draws", stats.draws, stats.triangles,
      stats.lights, stats.shadow_draws), view.x + t.space.sm, view.y + view.h - text.line_height(t.font.tiny) - t.space.xs, { font = t.font.tiny, color = { 1, 1, 1, 0.8 } })
  end
end

--- The demo with the whole window. `menu` true: the mouse is free and the menu is up.
--- Returns what was chosen from the menu: "resume" | "restart" | "back" | nil.
function pages.play(ui, area, menu)
  local t = ui.theme
  local game = pages.demo_game()
  demo_viewport(ui, area, game, false)
  if not game then
    if widgets.button(ui, { id = "play:back", rect = rect.align(area, 220, t.control, 0.5, 0.6), label = "BACK TO THE GALLERY" }) then return "back" end
    return nil
  end
  local summary = game:summary()
  -- crosshair
  local cx, cy = math.floor(area.x + area.w / 2), math.floor(area.y + area.h / 2)
  ui.backend.set_color({ 1, 1, 1, 0.85 })
  ui.backend.rect("fill", cx - 7, cy - 1, 14, 2)
  ui.backend.rect("fill", cx - 1, cy - 7, 2, 14)
  -- health and what is left
  local bar = rect.new(area.x + t.space.lg, area.y + area.h - t.space.lg - 14, 220, 14)
  widgets.progress(ui, { rect = bar, ratio = summary.health / 100 })
  text.draw(ui.backend, "HEALTH " .. tostring(summary.health), bar.x, bar.y - text.line_height(t.font.small), { font = t.font.small, color = { 1, 1, 1, 0.95 } })
  text.draw(ui.backend, "MONSTERS " .. tostring(summary.enemies), area.x, bar.y - text.line_height(t.font.small),
    { font = t.font.small, color = { 1, 1, 1, 0.95 }, align = "right", width = area.w - t.space.lg })
  if summary.message and not menu then
    text.draw(ui.backend, summary.message .. "  Esc for the menu.", area.x, area.y + area.h * 0.3,
      { font = t.font.heading or t.font.body, color = { 1, 1, 1, 1 }, align = "center", width = area.w })
  end
  if not menu then return nil end
  local box = rect.align(area, 280, 4 * t.control + 5 * t.space.md + 30, 0.5, 0.5)
  local panel = widgets.panel(ui, { rect = box, title = summary.message or "Paused" })
  local choice
  local y = panel.y
  for _, item in ipairs({ { "resume", "RESUME", "primary" }, { "restart", "RESTART" }, { "back", "BACK TO THE GALLERY" } }) do
    if widgets.button(ui, { id = "play:" .. item[1], rect = rect.new(panel.x, y, panel.w, t.control), label = item[2], kind = item[3] }) then
      choice = item[1]
    end
    y = y + t.control + t.space.md
  end
  if choice == "restart" then game:restart() end
  return choice
end

return pages
