-- A property grid: a labelled editor list, the right-hand panel of every desktop program.
--
--   local values, changed_key = grid.widget(ui, {
--     id = "props", rect = r, row_height = 30,
--     items = {
--       { kind = "section", label = "General" },
--       { key = "name", label = "Name", kind = "text", value = "shopcart" },
--       { key = "strict", label = "Strict mode", kind = "bool", value = true },
--     },
--   })
--
-- The item list *describes* a form; the values table *is* the form. On first sight each
-- item's `value` is adopted into `ui:state(id).values`, and from then on that table owns the
-- value. That split is what lets a program rebuild the item list from cheap literals every
-- frame (labels, options, sections are layout, not state) while an in-progress edit survives
-- the rebuild. The table is returned, so a program reads it as its model and may write to it.
--
-- Only the rows inside the rect are drawn and only those register zones, so a grid over a
-- long item list costs what a screen of rows costs.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local scroll = require("modules.core.scroll")
local field = require("modules.core.field")
local spinner = require("modules.core.spinner")
local select = require("modules.core.select")
local widgets = require("modules.core.widgets")

local grid = {}

--: Kinds the grid knows how to edit. Anything else -- including "readonly", which is an
--: honest name for "show it, do not edit it" -- falls through to a value display. An item
--: marked `readonly = true` is displayed the same way whatever its kind, so a form can
--: grey out one row without changing its type.
local EDITABLE = { text = true, number = true, bool = true, choice = true }

local function state_of(ui, id)
  local state = ui:state(id)
  -- `adopted` exists because nil is a legitimate value: "not adopted yet" and "adopted as
  -- nil" cannot be told apart by the value alone. (`seen` is taken by the core, which uses
  -- it to date the slot for its sweep.)
  state.adopted = state.adopted or {}
  state.values = state.values or {}
  return state
end

--- The grid's live values table. The same table every frame.
function grid.values(ui, id)
  return state_of(ui, id).values
end

--- Write one value from code (a reset button, a loaded record). The row adopts it on the
--- next frame: the editor widgets reset themselves when the model disagrees with them.
function grid.set(ui, id, key, value)
  local state = state_of(ui, id)
  state.adopted[key] = true
  state.values[key] = value
end

--- Forget every adopted value, so the next frame re-adopts from the item list.
function grid.reset(ui, id)
  local state = state_of(ui, id)
  state.adopted = {}
  state.values = {}
end

--- Row heights, including an optional description underneath. Wrapping is cached per font
--- and width, so measuring every item each frame is a table lookup -- far cheaper than the
--- drawing it decides, and it has to be known up front for the scroll range to be right.
local function heights_of(ui, o, items)
  local t = ui.theme
  local row_h = o.row_height or (t.control + t.space.sm)
  local width = math.max(40, o.rect.w - t.space.sm * 2)
  local out = {}
  for index, item in ipairs(items) do
    local h = row_h
    if item.description and item.description ~= "" then
      h = h + text.height(item.description, t.font.small, width) + t.space.xs
    end
    out[index] = h
  end
  return out
end

--- Draw and edit the grid.
---   id, rect, items, row_height, label_width (fraction or px, default 0.38),
---   on_change(key, value), enabled, focusable, label
--- Returns values (the live table) and the key that changed this frame, or nil.
function grid.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local items = o.items or {}
  local state = state_of(ui, id)
  local enabled = o.enabled ~= false
  local row_h = o.row_height or (t.control + t.space.sm)
  local pad = t.space.sm
  local root_id = tostring(id)

  -- First sight: the item list seeds the values. Afterwards the table wins, so a program that
  -- throws the return value away still sees its own edits, and one that keeps it can write.
  for _, item in ipairs(items) do
    if item.key and item.kind ~= "section" and not state.adopted[item.key] then
      state.adopted[item.key] = true
      state.values[item.key] = item.value
    end
  end

  local heights = heights_of(ui, o, items)
  local content_height = pad
  for index = 1, #items do content_height = content_height + heights[index] end
  content_height = content_height + pad

  -- The viewport owns clipping, the wheel and the scrollbar; the rows are drawn into the
  -- content rect it hands back, which is already offset by the scroll position.
  local content = scroll.area(ui, {
    id = id, rect = o.rect, content_height = content_height,
    step = row_h * 2, row = row_h, role = "list", label = o.label or "properties",
    focusable = o.focusable ~= false,
  })
  local view = rect.new(o.rect.x, o.rect.y, content.w, o.rect.h)

  local x = content.x + pad
  local w = math.max(1, content.w - pad * 2)
  local label_w = o.label_width or 0.38
  if label_w <= 1 then label_w = math.floor(w * label_w) end
  label_w = math.max(1, math.min(label_w, w))
  local edit_x = x + label_w + pad
  local edit_w = math.max(40, w - label_w - pad)
  -- An editor is a control, not a slab: it keeps the control height and centres in the row.
  local editor_h = math.max(t.font.body:getHeight() + 2,
    math.min(row_h - 4, t.control or row_h - 4))
  -- The visible band is the viewport, not the content rect: content.y moves with the
  -- scroll offset while the window it is seen through does not.
  local view_top, view_bottom = o.rect.y, o.rect.y + o.rect.h
  local body_h = text.line_height(t.font.body)
  local small_h = text.line_height(t.font.small)

  local changed_key = nil

  --- Record a value the widgets changed. The *first* change in a frame becomes the return
  -- value (a program acts on one thing at a time); later ones still reach on_change.
  local function note(key, value, changed)
    if not changed then return value end
    state.adopted[key] = true
    state.values[key] = value
    if changed_key == nil then changed_key = key end
    if o.on_change then o.on_change(key, value) end
    return value
  end

  local y = content.y + pad
  for index, item in ipairs(items) do
    local row = rect.new(x, y, w, heights[index])
    y = y + heights[index]

    -- Break rather than continue: rows are laid out in order, so once one starts below the
    -- viewport every row after it does too. This is what keeps a long list cheap.
    if row.y > view_bottom then break end
    if row.y + row.h >= view_top then
      local kind = item.kind or "text"
      local key = item.key
      local row_id = root_id .. ":row:" .. tostring(key or index)

      if kind == "section" then
        -- A heading marks a group; it is not a control, so it registers a heading zone and
        -- never an editor.
        text.draw(ui.backend, text.ellipsize(item.label or "", t.font.small, row.w),
          row.x, row.y + t.space.xs, { font = t.font.small, color = item.color or t.color.mute })
        widgets.rule(ui, {
          rect = rect.new(row.x, row.y + row.h - t.hairline - t.space.xs, row.w, t.hairline),
          color = t.color.line,
        })
        if item.description and item.description ~= "" then
          text.paragraph(ui.backend, item.description, row.x, row.y + t.space.xs + small_h,
            row.w, { font = t.font.small, color = t.color.faint })
        end
        ui:zone({ id = root_id .. ":section:" .. index, rect = rect.intersect(row, view) or row,
          role = "heading", label = item.label })
      else
        -- Only a row with a key owns a value, and only an owned value can be edited: an
        -- editor with nowhere to put its result would silently discard typing. The read is
        -- an `if`, not an `and/or`: `false` is a value, and `x and false or item.value`
        -- would quietly resurrect the item's default every frame for every unchecked box.
        local value = item.value
        if key ~= nil then value = state.values[key] end
        local eid = key ~= nil and (root_id .. ":" .. tostring(key)) or nil
        local editable = eid ~= nil and EDITABLE[kind] == true
          and item.readonly ~= true and enabled

        -- The row zone goes down *first*: zones are hit tested last-to-first, so the editor
        -- registered below it wins a click on the editor, and the row wins one on the label.
        ui:zone({ id = row_id, rect = rect.intersect(row, view) or row, role = "row",
          label = item.label or key, value = value, focus_target = id })

        text.draw(ui.backend,
          text.ellipsize(item.label or tostring(key or ""), t.font.body, label_w - t.space.xs),
          row.x, row.y + (row_h - body_h) / 2,
          { font = t.font.body, color = editable and t.color.ink_dim or t.color.mute })

        local editor = rect.new(edit_x, row.y + (row_h - editor_h) / 2, edit_w, editor_h)

        if not editable then
          -- A value you cannot edit still reads as a value, not as a broken control.
          local shown = value == nil and "" or tostring(value)
          widgets.fill(ui, editor, t.color.sunk, t.radius_sm)
          widgets.stroke(ui, editor, t.color.line, t.radius_sm)
          text.draw(ui.backend,
            text.ellipsize(shown, t.font.body, editor.w - pad * 2),
            editor.x + t.space.xs, editor.y + (editor.h - body_h) / 2,
            { font = t.font.body, color = t.color.mute })
          if eid then
            ui:zone({ id = eid, rect = editor, role = "text", label = item.label,
              value = shown, disabled = true })
          end
        elseif kind == "bool" then
          -- The left column already carries the label, so the box arrives unlabelled; the
          -- row zone above is what names it for anything reading the semantics tree.
          local on, changed = widgets.checkbox(ui, {
            id = eid, rect = editor, value = value == true, label = item.label,
          })
          note(key, on, changed)
        elseif kind == "number" then
          local number, changed = spinner.widget(ui, {
            id = eid, rect = editor, value = tonumber(value) or item.min or 0,
            min = item.min, max = item.max, step = item.step,
            label = item.label, format = item.format,
          })
          note(key, number, changed)
        elseif kind == "choice" then
          local chosen, changed = select.widget(ui, {
            id = eid, rect = editor, value = value, options = item.options,
            label = item.label, placeholder = item.placeholder,
          })
          note(key, chosen, changed)
        else
          -- Text is the default kind: an unrecognised kind the grid cannot edit is handled
          -- above, so anything reaching here really is a line of text.
          local shown, changed = field.widget(ui, {
            id = eid, rect = editor, value = value == nil and "" or tostring(value),
            font = t.font.body, placeholder = item.placeholder, label = item.label,
          })
          note(key, shown, changed)
        end

        if item.description and item.description ~= "" then
          text.paragraph(ui.backend, item.description, row.x, row.y + row_h + t.space.xs,
            row.w, { font = t.font.small, color = t.color.faint })
        end
      end
    end
  end

  scroll.end_area(ui)

  return state.values, changed_key
end

return grid
