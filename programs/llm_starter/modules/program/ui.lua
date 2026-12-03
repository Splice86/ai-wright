-- The LLM program's one screen: the chat, or the provider settings (modules/llm's own screen) when no provider is
-- chosen yet or Settings was pressed. Reads state and sends through the chat; calls no love.*.
local field = require("modules.core.field")
local rect = require("modules.core.rect")
local scroll = require("modules.core.scroll")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")

local UI = {}

local WHO = { you = "You", model = "Model", error = "Error" }

-- The top row: a sentence on the left, one button on the right. Returns the button's click and the rest.
local function header(ui, area, sentence, id, label, enabled)
  local t = ui.theme
  local top, rest = rect.split_y(area, t.control, t.space.md)
  local w = widgets.button_width(ui, label)
  widgets.label(ui, { rect = rect.new(top.x, text.middle(top.y, top.h, t.font.body), top.w - w - t.space.md, t.control),
    text = sentence, color = t.color.ink_dim })
  local clicked = widgets.button(ui, { id = id, rect = rect.new(top.x + top.w - w, top.y, w, t.control),
    label = label, enabled = enabled })
  return clicked, rest
end

local function settings(ui, area, program, has_provider)
  local open, rest = header(ui, area, has_provider and "Choose the default provider, then go back to the chat."
    or "Add a provider to talk to: a server on your network needs no key.", "program:chat", "Chat", has_provider)
  program.panel:draw(ui, rest)
  if open then program.page = "chat" end
end

local function transcript(ui, area, lines)
  local t = ui.theme
  local width = area.w - t.space.md * 2
  local heights, total = {}, 0
  for i, line in ipairs(lines) do
    heights[i] = text.height(WHO[line.who] .. ": " .. (line.text == "" and "..." or line.text), t.font.body, width)
      + t.space.sm
    total = total + heights[i]
  end
  -- Follow the conversation: when it grows, show its end.
  local state = ui:state("chat:log")
  if total ~= state.followed then
    state.followed = total
    scroll.of(ui, "chat:log"):to(math.max(0, total - area.h))
  end
  local content = scroll.area(ui, { id = "chat:log", rect = area, content_height = total })
  local y = content.y
  for i, line in ipairs(lines) do
    widgets.label(ui, { id = "chat:line:" .. i, zone = true, wrap = true,
      rect = rect.new(content.x + t.space.md, y, width, heights[i]),
      text = WHO[line.who] .. ": " .. (line.text == "" and "..." or line.text),
      color = line.who == "you" and t.color.ink or (line.who == "error" and t.color.bad or t.color.ink_dim) })
    y = y + heights[i]
  end
  scroll.end_area(ui)
end

local function conversation(ui, area, program)
  local t = ui.theme
  local provider = program.kit.providers:default()
  local open, rest = header(ui, area, "Talking to " .. provider.label .. (provider.model and (" (" .. provider.model .. ")") or ""),
    "program:settings", "Settings", true)
  local log, bottom = rect.split_y(rest, rest.h - t.control, t.space.md)
  transcript(ui, log, program.chat.lines)
  local send_w = widgets.button_width(ui, "Send")
  local value, _, submitted = field.widget(ui, { id = "chat:input",
    rect = rect.new(bottom.x, bottom.y, bottom.w - send_w - t.space.sm, t.control),
    value = program.chat.input, zone_label = "Message", placeholder = "Say something" })
  program.chat.input = value or program.chat.input
  local busy = program.chat:busy()
  local pressed = widgets.button(ui, { id = "chat:send", rect = rect.new(bottom.x + bottom.w - send_w, bottom.y, send_w, t.control),
    label = "Send", kind = "primary", enabled = not busy and program.chat.input ~= "" })
  if (pressed or submitted) and not busy and program.chat:send(program.chat.input) then program.chat.input = "" end
  if open then program.page = "settings" end
end

--- Draw into `area`. `program` = { kit, chat (modules/program/chat.lua), panel (modules/llm/ui/providers.lua), page }.
function UI.draw(ui, area, program)
  local has_provider = program.kit.providers:default() ~= nil
  if program.page == "chat" and has_provider then
    conversation(ui, area, program)
  else
    settings(ui, area, program, has_provider)
  end
end

return UI
