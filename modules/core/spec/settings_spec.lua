local GameInput = require("modules.core.gameinput")
local Settings = require("modules.core.settings")
local SettingsView = require("modules.core.settings_view")
local Testkit = require("modules.core.dev.testkit")
local json = require("modules.core.json")

local SCHEMA = {
  { id = "audio.master", label = "Master volume", type = "number", min = 0, max = 1, step = 0.1, default = 1 },
  { id = "audio.music", label = "Music", type = "number", min = 0, max = 1, default = 0.7 },
  { id = "video.fullscreen", label = "Fullscreen", type = "boolean", default = false },
  { id = "program.difficulty", label = "Difficulty", type = "choice", options = { "easy", "normal", "hard" }, default = "normal" },
}

local function memory_store()
  local saved
  return { read = function() return saved and json.decode(saved) or nil end, write = function(data) saved = json.encode(data) return true end }
end

return function(t)
  t.test("values start at their defaults, are validated, and announce real changes only", function()
    local settings = Settings.new({ schema = SCHEMA })
    local heard = {}
    settings:on_change(function(id, value) heard[#heard + 1] = id .. "=" .. tostring(value) end)
    t.eq(settings:get("audio.master"), 1)
    t.eq(settings:set("audio.master", 0.4), true)
    t.eq(settings:set("audio.master", 0.4), true)
    local ok, why = settings:set("audio.master", 3)
    t.eq(ok, false); t.contains(why, "at most 1")
    ok, why = settings:set("program.difficulty", "nightmare")
    t.eq(ok, false); t.contains(why, "not one of the options")
    ok, why = settings:set("video.vsync", true)
    t.contains(why, "unknown setting")
    t.eq(table.concat(heard, " "), "audio.master=0.4", "the repeat and the refusals were not announced")
    settings:reset()
    t.eq(settings:get("audio.master"), 1)
    t.eq(table.concat(settings:sections(), ","), "audio,video,program")
    t.eq(#settings:in_section("audio"), 2)
  end)

  t.test("apply pushes every value to the host; save and load round trip; a stale file cannot break startup", function()
    local store = memory_store()
    local settings = Settings.new({ schema = SCHEMA, store = store })
    settings:set("program.difficulty", "hard"); settings:set("video.fullscreen", true)
    t.eq(settings:save(), true)
    local later = Settings.new({ schema = SCHEMA, store = store })
    local applied = {}
    later:on_change(function(id, value) applied[id] = value end)
    t.eq(later:load(), true)
    later:apply()
    t.eq(applied["program.difficulty"], "hard"); t.eq(applied["audio.music"], 0.7); t.eq(applied["video.fullscreen"], true)
    local ok, problems = later:from_table({ values = { ["audio.master"] = 9, ["old.option"] = 1, ["audio.music"] = 0.2 } })
    t.eq(ok, false); t.eq(#problems, 2)
    t.eq(later:get("audio.music"), 0.2, "the values that still fit were taken")
    t.eq(Settings.new({ schema = SCHEMA, store = memory_store() }):load(), true, "no file yet is not an error")
  end)

  t.test("a schema with a bad default or a duplicate id is refused when it is declared", function()
    t.eq(pcall(Settings.new, { schema = { { id = "a", type = "number", min = 0, max = 1, default = 5 } } }), false)
    t.eq(pcall(Settings.new, { schema = { { id = "a", type = "boolean", default = true }, { id = "a", type = "boolean", default = true } } }), false)
    t.eq(pcall(Settings.new, { schema = { { id = "a", type = "colour", default = "red" } } }), false)
  end)

  t.test("nothing on the settings screen can crash it: every action on every control", function()
    local settings = Settings.new({ schema = SCHEMA })
    local keys = GameInput.new({ platform = "linux" })
    keys:bind("jump", "space")
    local view = SettingsView.new({ settings = settings, input = keys })
    local screen = Testkit.screen(function(ui) view:draw(ui, { x = 20, y = 20, w = 600, h = 560 }) end)
    local result = Testkit.exercise(screen, { rounds = 3 })
    t.ok(result.ok, result.message)
    for _, spec in ipairs(SCHEMA) do
      local ok, why = settings:set(spec.id, settings:get(spec.id))
      t.ok(ok, "after being pressed all over, " .. spec.id .. " holds a value its own schema refuses: " .. tostring(why))
    end
  end)

  t.test("the screen is built from the schema and drives the same settings", function()
    local settings = Settings.new({ schema = SCHEMA })
    local keys = GameInput.new({ platform = "linux" })
    keys:bind("jump", "space", { help = "Jump" })
    keys:bind("fire", { "f", "mouse:1" })
    local saves = 0
    local view = SettingsView.new({ settings = settings, input = keys, on_changed = function() saves = saves + 1 end })
    local screen = Testkit.screen(function(ui) view:draw(ui, { x = 20, y = 20, w = 600, h = 560 }) end).frame()
    for _, id in ipairs({ "settings:audio.master", "settings:audio.music", "settings:video.fullscreen", "settings:program.difficulty",
      "settings:bind:jump", "settings:bind:fire", "settings:reset" }) do
      t.ok(screen.bot:find("#" .. id), "missing " .. id)
    end
    screen.bot:click("#settings:video.fullscreen")
    t.eq(settings:get("video.fullscreen"), true)
    t.eq(saves, 1)
    screen.bot:click("#settings:bind:jump")
    t.eq(view:waiting(), "jump")
    screen.frame()
    t.ok(screen.bot:check("#settings:bind:jump", { label = "Press a key (Esc cancels)" }))
    t.eq(view:keypressed("w"), true, "the key was taken for the rebind")
    t.eq(keys:binding("jump").key_texts[1], "w"); t.eq(keys:binding("jump").help, "Jump")
    t.eq(view:keypressed("x"), false, "nothing is waiting any more")
    screen.bot:click("#settings:bind:fire")
    view:keypressed("escape")
    t.eq(keys:binding("fire").key_texts[1], "f", "escape cancels and changes nothing")
    screen.bot:click("#settings:reset")
    t.eq(settings:get("video.fullscreen"), false)
  end)

  -- A listener that stops listening while it is called must not make the next one miss the change.
  t.test("a listener may stop listening while it is called; the others still hear", function()
    local settings = Settings.new({ schema = { { id = "audio.volume", type = "number", default = 1, min = 0, max = 1 } } })
    local heard, stop = {}, nil
    stop = settings:on_change(function() heard[#heard + 1] = "A"; stop() end)
    settings:on_change(function() heard[#heard + 1] = "B" end)
    settings:set("audio.volume", 0.5)
    t.eq(table.concat(heard, ","), "A,B")
    heard = {}
    settings:apply()
    t.eq(table.concat(heard, ","), "B")
  end)
end
