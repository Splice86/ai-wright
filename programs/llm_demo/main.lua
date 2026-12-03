-- The LLM toolkit's demo: the provider settings screen, and one field that sends a message
-- to the default provider and shows the reply as it streams. Nothing else.
--
--   tools/run-program.sh programs/llm_demo
--   (love programs/llm_demo)                          in place, from the repository root
--   love programs/llm_demo --sample --shot /abs/out.png     sample providers, nothing read or written
--   love programs/llm_demo --sample --drive /abs/plan.json  drive it with a plan (docs/AUTOMATION.md)
--
-- Without --sample, the provider list is kept in this program's LÖVE save directory and keys
-- go to the system keychain (or a private file there when the machine has none).
package.path = package.path .. ";./?/init.lua"

local Desktop = require("modules.core.desktop")
local Jobs = require("modules.core.jobs")
local backend = require("modules.core.backend.love")
local field = require("modules.core.field")
local host = require("modules.core.host")
local rect = require("modules.core.rect")
local view = require("modules.core.view")
local widgets = require("modules.core.widgets")
local LLM = require("modules.llm")
local Panel = require("modules.llm.ui.providers")

local run, shooter, driver, desktop, handlers, jobs, kit, panel
local chat = { input = "", reply = "", handle = nil, client = nil }

local function sample_kit()
  local credentials = LLM.Credentials.new({ backends = { LLM.Credentials.env(), LLM.Credentials.memory() } })
  local sample = LLM.setup({ providers = LLM.Providers.new(), credentials = credentials, jobs = jobs })
  sample.providers:from_preset("llamacpp", { label = "Living room PC", base_url = "http://192.168.1.20:8080/v1", model = "qwen2.5-14b" })
  sample.providers:from_preset("openai", { model = "gpt-4o-mini", key_ref = "key:openai" })
  credentials:set("key:openai", "sample-key-not-real")
  return sample
end

local function send()
  if chat.handle or chat.input == "" then return end
  local client, why = kit:client()
  if not client then chat.reply = why return end
  chat.client, chat.reply = client, ""
  chat.handle = client:chat({
    messages = { LLM.Message.user(chat.input) }, stream = true, max_tokens = 256,
    on_delta = function(delta) if delta.type == "text" then chat.reply = chat.reply .. delta.text end end,
  })
  chat.input = ""
end

local function build(ui, content)
  local t = ui.theme
  local row = t.control
  local panel_rect, chat_rect = rect.split_y(content, content.h - row * 4, t.space.md)
  panel:draw(ui, rect.inset(panel_rect, t.space.md, t.space.md, t.space.md, 0))

  local area = rect.inset(chat_rect, t.space.md, 0, t.space.md, t.space.md)
  local send_w = widgets.button_width(ui, "Send")
  local busy = chat.handle ~= nil
  local text, _, submitted = field.widget(ui, { id = "chat:input", rect = rect.new(area.x, area.y, area.w - send_w - t.space.sm, row),
    value = chat.input, zone_label = "Message", placeholder = "Say something to the default provider" })
  chat.input = text
  local pressed = widgets.button(ui, { id = "chat:send", rect = rect.new(area.x + area.w - send_w, area.y, send_w, row),
    label = "Send", kind = "primary", enabled = not busy and chat.input ~= "" })
  if (pressed or submitted) and not busy then send() end
  widgets.label(ui, { id = "chat:reply", zone = true, wrap = true, rect = rect.new(area.x, area.y + row + t.space.sm, area.w, row * 2),
    text = busy and chat.reply == "" and "..." or chat.reply, color = t.color.ink_dim })
end

function love.load()
  run = host.start({ argv = arg })
  shooter = host.shooter({ path = run.flags.shot, capture = backend.capture, quit = run.quit })
  jobs = Jobs.new()
  local sample = false
  for _, value in ipairs(arg or {}) do if value == "--sample" then sample = true end end
  kit = sample and sample_kit() or LLM.setup({ dir = love.filesystem.getSaveDirectory() .. "/llm", jobs = jobs })
  panel = Panel.new({ kit = kit })

  desktop = Desktop.new({
    backend = backend, title = "LLM demo", width = 1000, height = 680, sidebar = false,
    palette = view.option(arg or {}, "--theme") == "light" and "light" or "dark",
    build = build,
    status = function()
      local default = kit.providers:default()
      return { left = default and ("default: " .. default.label) or "no provider", right = panel:busy() and "working" or "" }
    end,
    on_quit = function() jobs:shutdown() end,
  })
  desktop:load()
  handlers = desktop:handlers()

  -- Collect what the worker threads have produced. Nothing here waits.
  local function poll()
    panel:update()
    if chat.handle then
      chat.client:update()
      if chat.handle.done then
        if not chat.handle.ok then chat.reply = "Failed: " .. chat.handle.error.message end
        chat.handle = nil
      end
    end
    if chat.handle or panel:busy() then desktop:invalidate() end   -- an answer is arriving: keep drawing
  end

  if run.flags.drive then
    local why
    -- The plan's bot owns the frame, so it polls and paints in one step.
    driver, why = host.driver({
      ui = desktop.ui, build = function() poll(); desktop:paint() end, path = run.flags.drive,
      quit = run.quit, shots = run.shots,
    })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end

  function love.update(dt)
    run.watchdog:tick()
    if driver and driver:active() then return end
    poll()
    handlers.update(dt)
  end
  function love.draw()
    if driver and driver:step() then return end
    handlers.draw()
    shooter:tick()
  end
  function love.keypressed(key, scancode, is_repeat) handlers.keypressed(key, scancode, is_repeat) end
  function love.textinput(value) handlers.textinput(value) end
  function love.mousemoved(x, y, dx, dy) handlers.mousemoved(x, y, dx, dy) end
  function love.mousepressed(x, y, button) handlers.mousepressed(x, y, button) end
  function love.mousereleased(x, y, button) handlers.mousereleased(x, y, button) end
  function love.wheelmoved(dx, dy) handlers.wheelmoved(dx, dy) end
  function love.resize(w, h) handlers.resize(w, h) end
  function love.quit() jobs:shutdown() end

  -- The development layer: the ` panel and the agent's tools. Gone from a packaged build.
  host.dev({ backend = backend, title = "LLM demo",
    state = function()
      local default = kit.providers:default()
      return { providers = #kit.providers:list(), default = default and default.id, waiting = chat.handle ~= nil }
    end })
end
