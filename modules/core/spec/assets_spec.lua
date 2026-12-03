local Assets = require("modules.core.assets")
local Audio = require("modules.core.audio")
local Fs = require("modules.core.fs")

local function tree(files) return Fs.memory(files) end

return function(t)
  t.test("scan names assets by file and kind by folder", function()
    local assets = Assets.new({ loaders = {} })
    local count = assets:scan("assets", tree({
      ["assets/images/hero.png"] = true, ["assets/images/ui/button.png"] = true,
      ["assets/sounds/shot.wav"] = true, ["assets/music/theme.ogg"] = true,
      ["assets/fonts/ui.ttf"] = true, ["assets/notes.txt"] = true,
    }))
    t.eq(count, 5)
    t.eq(assets:has("image", "button"), true)
    t.eq(assets:has("music", "theme"), true, "an .ogg under music/ is music, not a sound")
    t.eq(assets:has("sound", "theme"), false)
    local hero = assets:get("image", "hero")
    t.eq(hero.placeholder, true, "with no loader, an asset is a descriptor")
    t.eq(hero.path, "assets/images/hero.png")
  end)

  t.test("two files with one id are reported, not silently merged", function()
    local assets = Assets.new({ loaders = {} })
    assets:scan("assets", tree({ ["assets/images/a/hero.png"] = true, ["assets/images/b/hero.png"] = true }))
    t.eq(#assets:errors(), 1)
    t.contains(assets:errors()[1].error, "share the id hero")
  end)

  t.test("an asset loads once, a failure is recorded once, and release starts over", function()
    local loads, released = 0, 0
    local assets = Assets.new({ loaders = {
      image = function(entry)
        loads = loads + 1
        if entry.id == "broken" then error("decode failed") end
        return { id = entry.id, release = function() released = released + 1 end }
      end,
    } })
    assets:declare({ image = { hero = "assets/images/hero.png", broken = "assets/images/broken.png" } })
    local first = assets:get("image", "hero")
    t.eq(assets:get("image", "hero"), first)
    t.eq(loads, 1)
    local handle, why = assets:get("image", "broken")
    t.eq(handle, nil); t.contains(why, "decode failed")
    assets:get("image", "broken"); assets:get("image", "broken")
    t.eq(loads, 2, "a broken file is not retried every frame")
    t.eq(#assets:errors(), 1)
    handle, why = assets:get("image", "ghost")
    t.contains(why, "undeclared image: ghost")
    assets:release()
    t.eq(released, 1)
    t.ok(assets:get("image", "hero") ~= first, "after a release the asset is loaded again")
  end)

  t.test("load_some loads a few at a time and reports progress", function()
    local assets = Assets.new({ loaders = { image = function(entry) return { id = entry.id } end } })
    assets:declare({ image = { a = "a.png", b = "b.png", c = "c.png" } })
    local done, total = assets:load_some(2)
    t.eq(done, 2); t.eq(total, 3)
    done = assets:load_some(2)
    t.eq(done, 3)
    t.eq(assets:describe()[3].loaded, true)
  end)

  t.test("audio records what was asked for, and refuses with a reason", function()
    local audio = Audio.new({ backend = Audio.null_backend() })
    audio:define("shot", { voices = 2, cooldown = 0.1 })
    t.eq(audio:play("shot"), true)
    local ok, why = audio:play("shot")
    t.eq(ok, false); t.eq(why, "cooldown")
    ok, why = audio:play("laser")
    t.eq(why, "unknown sound")
    audio:update(0.2)
    t.eq(audio:play("shot"), true)
    local log = audio:recent()
    t.eq(#log, 4)
    t.eq(log[1].name, "shot"); t.eq(log[2].reason, "cooldown"); t.eq(log[4].ok, true)
  end)

  t.test("voices are limited, volumes multiply, and music crossfades", function()
    local started = {}
    local backend = { play = function(_, settings)
      local voice = { playing = true, volume = settings.volume, name = settings.name }
      started[#started + 1] = voice
      function voice.stop() voice.playing = false end
      function voice.set_volume(_, volume) voice.volume = volume end
      function voice.is_playing() return voice.playing end
      return voice
    end }
    local audio = Audio.new({ backend = backend })
    audio:define("step", { voices = 2, volume = 0.5 })
    audio:define("calm", { kind = "music" })
    audio:define("battle", { kind = "music" })
    audio:set_volume("sfx", 0.5)
    t.eq(audio:play("step"), true); t.eq(audio:play("step"), true)
    local ok, why = audio:play("step")
    t.eq(why, "voices")
    t.eq(started[1].volume, 0.25, "sound volume times group volume times master")
    audio:set_volume("master", 0.5)
    t.eq(started[1].volume, 0.125)
    started[1]:stop(); audio:update(0)
    t.eq(audio:play("step"), true, "a finished voice frees its slot")
    audio:set_volume("master", 1)
    audio:music("calm")
    audio:music("battle", { fade = 1 })
    local calm, battle = started[4], started[5]
    t.eq(battle.volume, 0)
    audio:update(0.5)
    t.near(calm.volume, 0.5, 1e-9); t.near(battle.volume, 0.5, 1e-9)
    audio:update(0.5)
    t.eq(calm.playing, false); t.eq(battle.volume, 1)
    t.eq(audio:stats().music, "battle")
    audio:set_muted(true)
    t.eq(battle.volume, 0)
  end)

  t.test("audio finds its sources through assets by id", function()
    local assets = Assets.new({ loaders = { sound = function(entry) return { source_for = entry.id } end } })
    assets:declare({ sound = { shot = "assets/sounds/shot.wav" } })
    local got
    local audio = Audio.new({ assets = assets, backend = { play = function(source)
      got = source
      return { stop = function() end, set_volume = function() end, is_playing = function() return false end }
    end } })
    audio:define("shot"); audio:define("ghost")
    t.eq(audio:play("shot"), true)
    t.eq(got.source_for, "shot")
    local ok, why = audio:play("ghost")
    t.eq(ok, false); t.contains(why, "no asset")
  end)

  t.test("a sound can be played at a place, in 2D or 3D, and the listener follows a camera", function()
    local Audio = require("modules.core.audio")
    local Camera = require("modules.core.camera")
    local heard = {}
    local backend = Audio.null_backend()
    backend.listener = function(...) heard[#heard + 1] = { ... } end
    local voices = {}
    local play = backend.play
    backend.play = function(source, settings) voices[#voices + 1] = settings; return play(source, settings) end
    local audio = Audio.new({ backend = backend })
    audio:define("shot", { near = 2, far = 40 })
    audio:define("click")
    t.eq(audio:play("shot", { x = 12, y = 1.5, z = -4 }), true)
    t.eq(voices[1].x, 12); t.eq(voices[1].y, 1.5); t.eq(voices[1].z, -4); t.eq(voices[1].near, 2); t.eq(voices[1].far, 40)
    audio:play("shot", { x = 640, y = 200 })                       -- a 2D program gives two numbers
    t.eq(voices[2].z, 0)
    audio:play("click")                                            -- no place: heard as it is
    t.eq(voices[3].x, nil)
    local log = audio:recent()
    t.eq(log[1].x, 12); t.eq(log[1].z, -4); t.eq(log[3].x, nil, "a test can assert where a sound was asked for")
    -- a voice can move
    local handle
    audio:play("shot", { x = 0, y = 0, z = 0, loop = true, on_voice = function(voice) handle = voice end })
    handle:set_position(5, 6, 7)
    t.eq(handle.x, 5)
    -- the listener: a 3D camera (anything with forward() and up(), such as modules.3d.camera3d)
    -- gives position and facing
    local camera = { x = 1, y = 2, z = 3, forward = function() return -1, 0, 0 end, up = function() return 0, 1, 0 end }
    audio:listen(camera)
    local ears = heard[#heard]
    t.eq(ears[1], 1); t.eq(ears[2], 2); t.eq(ears[3], 3)
    t.near(ears[4], -1, 1e-9, "facing -X after a quarter turn left"); t.near(ears[8], 1, 1e-9, "up is +Y")
    -- a 2D camera gives its centre; the facing stays as it was
    audio:listen(Camera.new({ x = 300, y = 120 }))
    t.eq(heard[#heard][1], 300); t.eq(heard[#heard][2], 120); t.eq(heard[#heard][3], 0)
    t.eq(audio:listener().x, 300)
  end)
end
