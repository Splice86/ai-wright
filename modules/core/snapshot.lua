-- modules/core/snapshot.lua -- the checkable half of the contract between a program and its view.
--
-- The view may assume a program's snapshot is well formed, because the program's half is proved... except for
-- one thing a proof cannot see: whether *this* snapshot follows the contract. So the view checks the shape
-- before it draws, and refuses with a sentence rather than crashing on a `nil` halfway through a frame.
--
-- Nothing here knows about widgets. That is deliberate: this module is the contract, and the mapping from
-- `kind` to a constructor belongs to the view.
local snapshot = {}

snapshot.VERSION = 1

-- The kinds v1 knows. A view maps each of these to a constructor mechanically; an unknown kind is a refusal,
-- not a silent skip, because a skipped element is a button that is not there and nobody notices.
snapshot.KINDS = {
  label = true,
  button = true,
  field = true,
  list = true,
  text = true,
}

-- Returns `true` or `false, why`. `why` is one sentence naming what is wrong and what to do about it, because
-- the caller prints it to somebody who is not holding this file.
function snapshot.validate(value)
  if type(value) ~= "table" then
    return false, "the snapshot is a " .. type(value) .. ", not a table"
  end
  if value.snapshot == nil then
    return false, "the snapshot declares no version: add `snapshot = " .. snapshot.VERSION .. "`"
  end
  if type(value.snapshot) ~= "number" or value.snapshot ~= snapshot.VERSION then
    return false, "the snapshot is version " .. tostring(value.snapshot) ..
                  " and this view speaks " .. snapshot.VERSION
  end
  if type(value.elements) ~= "table" then
    return false, "the snapshot has no `elements` list"
  end

  local seen = {}
  for index, element in ipairs(value.elements) do
    if type(element) ~= "table" then
      return false, "element " .. index .. " is a " .. type(element) .. ", not a table"
    end
    if element.kind == nil then
      return false, "element " .. index .. " has no `kind`"
    end
    if not snapshot.KINDS[element.kind] then
      return false, "element " .. index .. " is a '" .. tostring(element.kind) ..
                    "', which this view does not know"
    end
    if type(element.id) ~= "string" or element.id == "" then
      -- Rule 2: an element with no id cannot be driven by a plan or named in an event.
      return false, "element " .. index .. " ('" .. tostring(element.kind) .. "') has no id"
    end
    if seen[element.id] then
      return false, "two elements share the id '" .. element.id .. "'"
    end
    seen[element.id] = true
  end

  if value.window ~= nil then
    if type(value.window) ~= "table" then
      return false, "`window` is a " .. type(value.window) .. ", not a table"
    end
    if value.window.width ~= nil and type(value.window.width) ~= "number" then
      return false, "`window.width` is not a number"
    end
    if value.window.height ~= nil and type(value.window.height) ~= "number" then
      return false, "`window.height` is not a number"
    end
  end
  return true
end

-- Vertical flow: where each element goes. Pure, so the one part of a view that could be argued about is a
-- function with a proof instead of a loop in a draw callback that nobody can test without a window.
--
-- v1 has no geometry in the snapshot (rule 5), so this is the whole layout engine: a column, padded, with a
-- height per kind. A view calls this and draws what it returns; it does not compute positions itself.
snapshot.HEIGHT = { label = 24, button = 34, field = 34, list = 24, text = 20 }

function snapshot.layout(value, opts)
  opts = opts or {}
  local padding = opts.padding or 12
  -- `measure(text, width) -> height` lets the caller answer a question this function cannot: how tall a wrapped
  -- block is. Without it every view would have to pay the overflow forward by hand; with it, there is one
  -- layout engine and one source of truth for height.
  local measure = opts.measure
  -- A list is as tall as the rows it draws, and only the caller knows how tall a row is (`theme.row`). The
  -- fixed 24 below is one row of one theme: with 26px rows the text was drawn in a box that clipped it, which
  -- reads as "the label is stuck to the top".
  local row_height = opts.row_height
  local title = (value.window and value.window.title) or "view"
  local width = (value.window and value.window.width) or 420
  local placed = {}
  local y = padding

  for index, element in ipairs(value.elements or {}) do
    local height = snapshot.HEIGHT[element.kind] or 24
    if row_height ~= nil and element.kind == "list" then
      local rows = element.items ~= nil and #element.items or 1
      height = math.max(1, rows) * row_height
    end
    if measure ~= nil and element.kind == "text" then
      local needed = measure(element.text or "", width - 2 * padding)
      if type(needed) == "number" and needed > height then
        height = needed
      end
    end
    placed[index] = {
      kind = element.kind,
      id = element.id,
      text = element.text or element.label or "",
      items = element.items,
      value = element.value,
      rect = { x = padding, y = y, w = width - 2 * padding, h = height },
    }
    y = y + height + 8
  end

  return {
    title = title,
    width = width,
    height = (value.window and value.window.height) or (y + padding),
    elements = placed,
  }
end

-- The event a view sends up. One constructor, so the shape is in one place rather than in every view.
function snapshot.event(id, kind, value)
  return { id = id, kind = kind, value = value }
end

return snapshot
