-- Clipboard access with a deterministic fallback.
--
-- A host may provide a real clipboard; a headless spec run does not have one, and neither
-- does a port that has not wired it yet. The fallback is an in-process buffer, so copy/paste
-- still works in tests and in a demo, and a failed host call never loses the text.

local clipboard = {}

function clipboard.get(ui)
  local backend = ui.backend
  if backend.clipboard_get then
    local ok, text = pcall(backend.clipboard_get)
    if ok and text and text ~= "" then return text end
  end
  return ui.clip_buffer or ""
end

function clipboard.set(ui, text)
  text = text or ""
  ui.clip_buffer = text
  if ui.backend.clipboard_set then pcall(ui.backend.clipboard_set, text) end
end

return clipboard
