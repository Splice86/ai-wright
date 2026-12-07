-- The provider settings screen: where a player says which model to use.
--
-- A prebuilt screen, made of ai-wright widgets and drawn into whatever rect it is given:
-- a list of providers on the left, the selected one's details on the right.
--
--   local Panel = require("modules.llm.ui.providers")
--   local panel = Panel.new({ kit = kit })        -- kit: from LLM.setup
--   -- each frame
--   panel:update(dt)
--   panel:draw(ui, rect)
--
-- It adds a provider from a preset (llama.cpp, vLLM, Ollama, LM Studio on the LAN; OpenAI,
-- Anthropic, OpenRouter remotely), edits its name, address and model, fetches the model
-- list, takes an API key, tests the connection, picks the default, and removes one (two
-- presses: removing also deletes the stored key).
--
-- The key is typed into a password field. It is handed to `credentials` when "Save key" is
-- pressed and the field is emptied at once, so the key is never held in this screen's
-- state, never drawn, and never in the semantic tree an agent or a plan reads. The screen
-- shows *where* the key is stored, and says so plainly when that is the unencrypted file.
--
-- Every control has a stable id under `llm:providers:` so a plan or a headless suite can
-- drive the whole screen (`modules/llm/tests/providers_ui_suite.lua`).
--
-- Boundaries: presentation only. Provider data lives in `kit.providers`, keys in
-- `kit.credentials`, requests in the client `kit:client` builds; this module owns the
-- text being typed and which row is selected, and nothing else.
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local select = require("modules.core.select")
local Providers = require("modules.llm.providers")
local Credentials = require("modules.llm.credentials")

local Panel = {}
Panel.__index = Panel

local ID = "llm:providers:"

--- opts.kit = { providers, credentials, client(id) } (from `LLM.setup`)
function Panel.new(opts)
  assert(type(opts) == "table" and opts.kit, "Panel.new needs opts.kit (LLM.setup)")
  local self = setmetatable({
    kit = opts.kit, selected = nil, form = nil, form_for = nil,
    preset = Providers.PRESETS[1].id, key_input = "", env_input = "",
    status = { tone = "info", text = "" }, models = {}, pending = nil,
  }, Panel)
  local first = self.kit.providers:default() or self.kit.providers:list()[1]
  if first then self:select(first.id) end
  return self
end

local function say(self, tone, text)
  self.status = { tone = tone, text = tostring(text) }
end

--- Show a provider's details. Unsaved edits to the previous one are dropped.
function Panel:select(id)
  local config = self.kit.providers:get(id)
  if not config then return false end
  self.selected, self.form_for, self.confirm_remove = id, id, nil
  self.form = { label = config.label or "", base_url = config.base_url or "", model = config.model or "" }
  self.key_input = ""
  self.env_input = config.key_ref and config.key_ref:match("^env:(.+)$") or ""
  self.models = {}
  return true
end

local function persist(self)
  if self.kit.providers.store then
    local ok, why = self.kit.providers:save()
    if not ok then say(self, "bad", "Could not save the provider list: " .. tostring(why)) return false end
  end
  return true
end

--- Add a provider from the chosen preset and select it.
function Panel:add()
  local config, errors = self.kit.providers:from_preset(self.preset)
  if not config then say(self, "bad", table.concat(errors, "; ")) return false end
  persist(self)
  self:select(config.id)
  say(self, "info", "Added " .. config.label .. ". Set its address and model, then test it.")
  return true
end

--- Remove the selected provider, and the key stored for it. It takes two presses: the
--- first arms it and says so, because the key goes with the provider and there is no undo.
function Panel:remove()
  local id = self.selected
  if not id then return false end
  if self.confirm_remove ~= id then
    self.confirm_remove = id
    say(self, "warn", "Press Remove again to delete " .. id .. " and its stored key.")
    return false
  end
  self.confirm_remove = nil
  local config = self.kit.providers:get(id)
  if config and config.key_ref and config.key_ref:match("^key:") then self.kit.credentials:delete(config.key_ref) end
  self.kit.providers:remove(id)
  persist(self)
  self.selected, self.form, self.models = nil, nil, {}
  local next_config = self.kit.providers:default() or self.kit.providers:list()[1]
  if next_config then self:select(next_config.id) end
  say(self, "info", "Removed " .. id .. ".")
  return true
end

--- Write the form's name, address and model to the provider.
function Panel:save()
  if not self.selected then return false end
  local updated, errors = self.kit.providers:update(self.selected, {
    label = self.form.label ~= "" and self.form.label or self.selected,
    base_url = self.form.base_url, model = self.form.model ~= "" and self.form.model or nil,
  })
  if not updated then say(self, "bad", table.concat(errors, "; ")) return false end
  self.form.base_url = updated.base_url
  if persist(self) then say(self, "ok", "Saved.") end
  return true
end

--- Store what was typed in the key field and empty the field.
function Panel:save_key()
  if not self.selected then return false end
  local secret = self.key_input
  self.key_input = ""                        -- the key leaves this screen's state now, whatever happens next
  local ref = Credentials.ref_for(self.selected)
  local ok, where = self.kit.credentials:set(ref, secret)
  if not ok then say(self, "bad", "The key was not stored: " .. tostring(where)) return false end
  self.kit.providers:update(self.selected, { key_ref = ref })
  self.env_input = ""
  persist(self)
  say(self, "ok", "Key stored in the " .. tostring(where) .. ".")
  return true
end

--- Read the key from an environment variable instead of storing one.
function Panel:use_env()
  if not self.selected then return false end
  local name = self.env_input
  if not name:match("^[%a_][%w_]*$") then say(self, "bad", "An environment variable name is letters, digits and _.") return false end
  local updated, errors = self.kit.providers:update(self.selected, { key_ref = "env:" .. name })
  if not updated then say(self, "bad", table.concat(errors, "; ")) return false end
  persist(self)
  local present = self.kit.credentials:describe("env:" .. name).present
  say(self, present and "ok" or "warn", present and ("Using $" .. name .. ".") or ("Using $" .. name .. ", which is not set right now."))
  return true
end

function Panel:forget_key()
  if not self.selected then return false end
  local config = self.kit.providers:get(self.selected)
  if config.key_ref and config.key_ref:match("^key:") then self.kit.credentials:delete(config.key_ref) end
  config.key_ref = nil
  self.key_input, self.env_input = "", ""
  persist(self)
  say(self, "info", "This provider now has no key.")
  return true
end

local function begin(self, kind)
  if self.pending then return false end
  if not self:save() then return false end
  local client, why = self.kit:client(self.selected, { retries = 0 })
  if not client then say(self, "bad", why) return false end
  self.pending = { kind = kind, client = client, handle = client:models(), id = self.selected }
  say(self, "info", kind == "test" and "Testing the connection..." or "Asking for the model list...")
  return true
end

--- Ask the server for its models: the cheapest request that proves the address and key work.
function Panel:test() return begin(self, "test") end
function Panel:fetch_models() return begin(self, "models") end

function Panel:busy() return self.pending ~= nil end

--- Collect the answer to a test or a model fetch. Call once per frame.
function Panel:update()
  local pending = self.pending
  if not pending then return end
  pending.client:update()
  local handle = pending.handle
  if not handle.done then return end
  self.pending = nil
  if not handle.ok then
    say(self, "bad", "Failed: " .. handle.error.message .. " (" .. handle.error.code .. ")")
    return
  end
  local models = handle.response
  if pending.id == self.selected then self.models = models end
  if pending.kind == "test" then
    say(self, "ok", "Connected. The server offers " .. #models .. " model" .. (#models == 1 and "" or "s") .. ".")
  else
    say(self, #models > 0 and "ok" or "warn", #models > 0 and ("Found " .. #models .. " models.") or "The server listed no models.")
  end
end

--- What the screen says about the selected provider's key: text and a tone.
function Panel:key_status()
  local config = self.selected and self.kit.providers:get(self.selected)
  if not config or not config.key_ref then return "No key. A server on your own network usually needs none.", "info" end
  local described = self.kit.credentials:describe(config.key_ref)
  local env = config.key_ref:match("^env:(.+)$")
  if env then
    return described.present and ("Key read from the environment variable " .. env .. ".")
      or ("Environment variable " .. env .. " is not set."), described.present and "ok" or "warn"
  end
  if not described.present then return "A key was expected but none is stored.", "warn" end
  if described.warning then return "Key " .. described.warning .. ".", "warn" end
  return "Key stored in the system " .. tostring(described.where) .. ".", "ok"
end

local function tone_color(theme, tone)
  local color = theme.color
  return ({ ok = color.ok, warn = color.warn, bad = color.bad })[tone] or color.ink_dim
end

--- Draw the screen into `area`. Call between `ui:begin_frame` and `ui:end_frame`.
function Panel:draw(ui, area)
  local t = ui.theme
  local gap, control = t.space.sm, t.control
  local left, right = rect.split_x(area, math.max(220, math.floor(area.w * 0.34)), t.space.lg)
  local providers = self.kit.providers
  local configs = providers:list()
  local default = providers:default()

  -- -- the list ---------------------------------------------------------------
  local y = left.y
  widgets.heading(ui, { rect = rect.new(left.x, y, left.w, control), text = "Providers" })
  y = y + control
  local add_w = widgets.button_width(ui, "Add")
  local bottom = control * 2 + gap * 2
  local list_rect = rect.new(left.x, y, left.w, math.max(control * 2, left.h - (y - left.y) - bottom))
  local selected_index = nil
  for index, config in ipairs(configs) do if config.id == self.selected then selected_index = index end end
  local picked = list.widget(ui, {
    id = ID .. "list", rect = list_rect, items = configs, selected = selected_index, row_height = t.row + 4,
    label = "Providers", label_of = function(config) return config.label end,
    empty = { text = "No providers yet", hint = "Pick a kind below and press Add" },
    trailing_width = function(config) return default and config.id == default.id and widgets.badge_size(ui, "default") or 0 end,
    trailing = function(_, strip) widgets.badge(ui, { rect = strip, text = "default" }) end,
  })
  if picked and configs[picked] and configs[picked].id ~= self.selected then self:select(configs[picked].id) end
  y = list_rect.y + list_rect.h + gap

  local presets = {}
  for index, preset in ipairs(Providers.PRESETS) do presets[index] = { value = preset.id, label = preset.label } end
  self.preset = select.widget(ui, { id = ID .. "preset", rect = rect.new(left.x, y, left.w - add_w - gap, control),
    value = self.preset, options = presets, label = "Kind of provider to add" })
  if widgets.button(ui, { id = ID .. "add", rect = rect.new(left.x + left.w - add_w, y, add_w, control), label = "Add", kind = "primary" }) then
    self:add()
  end
  y = y + control + gap
  local armed = self.selected ~= nil and self.confirm_remove == self.selected
  if widgets.button(ui, { id = ID .. "remove", rect = rect.new(left.x, y, left.w, control),
    label = armed and "Remove: press again to confirm" or "Remove", kind = armed and "danger" or "ghost",
    enabled = self.selected ~= nil }) then
    self:remove()
  end

  -- -- the details ------------------------------------------------------------
  if not self.selected or not self.form then
    widgets.label(ui, { id = ID .. "status", zone = true, rect = rect.new(right.x, right.y, right.w, control),
      text = self.status.text ~= "" and self.status.text or "Add a provider to begin.", color = tone_color(t, self.status.tone) })
    return
  end
  local config = providers:get(self.selected)
  local label_h = t.row
  local ry = right.y
  local function caption(text)
    widgets.label(ui, { rect = rect.new(right.x, ry, right.w, label_h), text = text, color = t.color.ink_dim, font = t.font.small })
    ry = ry + label_h
  end
  local busy = self.pending ~= nil

  local preset = config.preset and Providers.preset(config.preset)
  local kind = preset and preset.label or (config.dialect .. " dialect")
  widgets.heading(ui, { rect = rect.new(right.x, ry, right.w, control),
    text = config.label == kind and kind or (config.label .. "  ·  " .. kind) })
  ry = ry + control

  caption("Name")
  self.form.label = field.widget(ui, { id = ID .. "label", rect = rect.new(right.x, ry, right.w, control),
    value = self.form.label, zone_label = "Name" })
  ry = ry + control + gap

  caption("Address (the API's base URL)")
  self.form.base_url = field.widget(ui, { id = ID .. "url", rect = rect.new(right.x, ry, right.w, control),
    value = self.form.base_url, zone_label = "Address", placeholder = "http://192.168.1.20:8080/v1" })
  ry = ry + control + gap

  caption("Model")
  local fetch_w = widgets.button_width(ui, "Fetch models")
  self.form.model = field.widget(ui, { id = ID .. "model", rect = rect.new(right.x, ry, right.w - fetch_w - gap, control),
    value = self.form.model, zone_label = "Model", placeholder = "the model's id on that server" })
  if widgets.button(ui, { id = ID .. "fetch", rect = rect.new(right.x + right.w - fetch_w, ry, fetch_w, control),
    label = "Fetch models", enabled = not busy }) then
    self:fetch_models()
  end
  ry = ry + control + gap
  if #self.models > 0 then
    local options = {}
    for index, model in ipairs(self.models) do options[index] = { value = model, label = model } end
    local chosen, changed = select.widget(ui, { id = ID .. "models", rect = rect.new(right.x, ry, right.w, control),
      value = self.form.model, options = options, label = "Models on this server" })
    if changed then self.form.model = chosen end
    ry = ry + control + gap
  end

  caption("API key")
  local save_w, forget_w = widgets.button_width(ui, "Save key"), widgets.button_width(ui, "Forget key")
  self.key_input = field.widget(ui, { id = ID .. "key", rect = rect.new(right.x, ry, right.w - save_w - forget_w - gap * 2, control),
    value = self.key_input, password = true, zone_label = "API key", placeholder = "paste a key, then Save key" })
  if widgets.button(ui, { id = ID .. "save_key", rect = rect.new(right.x + right.w - save_w - forget_w - gap, ry, save_w, control),
    label = "Save key", enabled = self.key_input ~= "" }) then
    self:save_key()
  end
  if widgets.button(ui, { id = ID .. "forget_key", rect = rect.new(right.x + right.w - forget_w, ry, forget_w, control),
    label = "Forget key", kind = "ghost", enabled = config.key_ref ~= nil }) then
    self:forget_key()
  end
  ry = ry + control + gap

  local use_w = widgets.button_width(ui, "Use variable")
  self.env_input = field.widget(ui, { id = ID .. "env", rect = rect.new(right.x, ry, right.w - use_w - gap, control),
    value = self.env_input, zone_label = "Environment variable holding the key", placeholder = "or an environment variable: OPENAI_API_KEY" })
  if widgets.button(ui, { id = ID .. "use_env", rect = rect.new(right.x + right.w - use_w, ry, use_w, control),
    label = "Use variable", enabled = self.env_input ~= "" }) then
    self:use_env()
  end
  ry = ry + control + gap

  local key_text, key_tone = self:key_status()
  widgets.label(ui, { id = ID .. "key_status", zone = true, rect = rect.new(right.x, ry, right.w, label_h),
    text = key_text, color = tone_color(t, key_tone), font = t.font.small })
  ry = ry + label_h + gap

  local is_default = default ~= nil and default.id == self.selected
  local buttons = rect.cols(rect.new(right.x, ry, right.w, control), { 1 / 3, 1 / 3, 1 / 3 }, gap)
  if widgets.button(ui, { id = ID .. "save", rect = buttons[1], label = "Save", kind = "primary" }) then self:save() end
  if widgets.button(ui, { id = ID .. "test", rect = buttons[2], label = busy and "Testing..." or "Test connection", enabled = not busy }) then
    self:test()
  end
  if widgets.button(ui, { id = ID .. "default", rect = buttons[3], label = is_default and "Default" or "Make default",
    enabled = not is_default }) then
    providers:set_default(self.selected)
    persist(self)
    say(self, "ok", config.label .. " is now the default.")
  end
  ry = ry + control + gap

  widgets.label(ui, { id = ID .. "status", zone = true, wrap = true, rect = rect.new(right.x, ry, right.w, label_h * 3),
    text = self.status.text, color = tone_color(t, self.status.tone) })
end

return Panel
