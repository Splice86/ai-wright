-- Audio: play sounds and music by id, with groups, voice limits and a record of what played.
--
--   local Audio = require("modules.core.audio")
--   local audio = Audio.new({ assets = assets })          -- LÖVE's audio, when it is there
--   audio:define("shot",  { group = "sfx", volume = 0.8, pitch = { 0.95, 1.05 }, voices = 4, cooldown = 0.04 })
--   audio:define("theme", { kind = "music", group = "music" })
--
--   audio:play("shot")
--   audio:play("shot", { x = 12, y = 1.5, z = -4 })       -- at a place in the world: 3D
--   audio:play("shot", { x = 640, y = 200 })              -- or on a 2D map
--   audio:listen(camera)                                  -- where the ears are: a camera3d or a 2D camera
--   audio:music("theme", { fade = 1.5 })
--   audio:set_volume("sfx", 0.5)
--   audio:update(dt)                                      -- cooldowns, fades, finished voices
--
-- The rules never call this. A system emits a fact (`shot_fired`); the presentation layer
-- subscribes and plays the sound. That keeps the simulation silent, headless and
-- replayable, and it means sound can be changed without touching a rule.
--
-- `play` returns true, or false and why ("unknown sound", "cooldown", "voices", "no
-- asset"). Every request is recorded, so a headless test asserts that the right sound was
-- *asked for* (`audio:recent()`) without a speaker. With no `love.audio` (a test, a worker,
-- `--test`) the null backend is used and nothing else changes.
--
-- Sound in space is the same call in a 2D and a 3D game: give `play` a position and tell
-- the audio where the listener is, each frame. A sound with `near` and `far` is at full
-- volume within `near` and silent beyond `far`, in whatever units the program uses (metres in
-- 3D, pixels in 2D), and pans left and right by where it is. A sound played without a
-- position is heard as it is, wherever the listener stands (music, the UI). Note that
-- LÖVE positions only mono files; a stereo file plays unpositioned.
--
-- This is deliberately a thin layer over what LÖVE already does well: `Source:clone()` is
-- the voice pool, and distance, panning, effects and filters are `love.audio`'s own; reach
-- the Source for anything else through `opts.on_voice`.
--
-- Boundaries: an adapter. The backend is injected (`opts.backend`), sources come from
-- `modules.core.assets` by id, and the only randomness (pitch variation) uses the RNG you
-- pass, never `math.random`.
local Audio = {}
Audio.__index = Audio

--- A backend that plays nothing: for tests, worker threads and machines with no audio.
function Audio.null_backend()
  return {
    play = function(_, settings)
      local voice = { playing = true, volume = settings.volume, pitch = settings.pitch }
      function voice.stop() voice.playing = false end
      function voice.set_volume(_, volume) voice.volume = volume end
      function voice.is_playing() return voice.playing and settings.loop == true end   -- one-shots end at once
      function voice.set_position(_, x, y, z) voice.x, voice.y, voice.z = x, y, z end
      voice.x, voice.y, voice.z = settings.x, settings.y, settings.z
      return voice
    end,
    listener = function() end,
  }
end

--- LÖVE's audio: each play is a clone of the asset's Source, so one sound can overlap itself.
function Audio.love_backend()
  return {
    play = function(source, settings)
      local clone = source:clone()
      clone:setVolume(settings.volume)
      clone:setPitch(settings.pitch)
      clone:setLooping(settings.loop == true)
      -- A stereo Source cannot be positioned (LÖVE raises); it plays as it is.
      local mono = clone.getChannelCount == nil or clone:getChannelCount() == 1
      if mono then
        if settings.x then
          clone:setRelative(false)
          clone:setPosition(settings.x, settings.y or 0, settings.z or 0)
          clone:setAttenuationDistances(settings.near or 1, settings.far or 30)
        else
          clone:setRelative(true)                    -- glued to the listener: unaffected by where it is
          clone:setPosition(0, 0, 0)
        end
      end
      clone:play()
      local voice = { source = clone }
      function voice.stop() clone:stop() end
      function voice.set_volume(_, volume) clone:setVolume(volume) end
      function voice.is_playing() return clone:isPlaying() end
      function voice.set_position(_, x, y, z) if mono then clone:setPosition(x, y or 0, z or 0) end end
      return voice
    end,
    listener = function(x, y, z, fx, fy, fz, ux, uy, uz)
      love.audio.setDistanceModel("linearclamped")
      love.audio.setPosition(x, y, z)
      love.audio.setOrientation(fx, fy, fz, ux, uy, uz)
    end,
  }
end

--- opts.assets (an Assets instance; sounds are looked up as "sound"/"music" by id),
--- opts.backend (default: LÖVE's when `love.audio` exists, else the null backend),
--- opts.rng (an object with :range(a, b), for pitch variation), opts.history (default 64)
function Audio.new(opts)
  opts = opts or {}
  local backend = opts.backend
  if not backend then
    backend = (love and love.audio and love.audio.newSource) and Audio.love_backend() or Audio.null_backend()
  end
  return setmetatable({
    assets = opts.assets, backend = backend, rng = opts.rng,
    sounds = {}, voices = {}, cooldowns = {},
    volumes = { master = 1 }, muted = false,
    log = {}, history = opts.history or 64, played = 0,
    current_music = nil, fading = {},
    ears = { x = 0, y = 0, z = 0, fx = 0, fy = 0, fz = -1, ux = 0, uy = 1, uz = 0 },
  }, Audio)
end

--- Where the listener is and which way it faces. Only the position is needed for a 2D
--- program (`set_listener(x, y)`): the default facing puts +x on the right.
function Audio:set_listener(x, y, z, fx, fy, fz, ux, uy, uz)
  local ears = self.ears
  ears.x, ears.y, ears.z = x or 0, y or 0, z or 0
  if fx then ears.fx, ears.fy, ears.fz = fx, fy, fz end
  if ux then ears.ux, ears.uy, ears.uz = ux, uy, uz end
  if self.backend.listener then
    self.backend.listener(ears.x, ears.y, ears.z, ears.fx, ears.fy, ears.fz, ears.ux, ears.uy, ears.uz)
  end
  return self
end

--- Put the listener at a camera: a 3D one with forward() and up(), such as
--- `modules.3d.camera3d` (its position and facing), or
--- a 2D `modules.core.camera` (its centre). Call it each frame.
function Audio:listen(camera)
  if camera.forward and camera.up then
    local fx, fy, fz = camera:forward()
    local ux, uy, uz = camera:up()
    return self:set_listener(camera.x, camera.y, camera.z, fx, fy, fz, ux, uy, uz)
  end
  return self:set_listener(camera.x, camera.y, 0)
end

--- The listener as it was last set: { x, y, z, fx, fy, fz, ux, uy, uz }.
function Audio:listener() return self.ears end

--- Define a sound. spec.asset (asset id; default: the sound's own name),
--- spec.kind ("sound" | "music"), spec.group (default "sfx"), spec.volume (default 1),
--- spec.pitch (a number, or { low, high } to vary), spec.voices (how many may overlap,
--- default 8), spec.cooldown (seconds before it may play again), spec.near and spec.far
--- (when played at a place: full volume within `near`, silent beyond `far`; default 1 and 30)
function Audio:define(name, spec)
  assert(type(name) == "string" and name ~= "", "Audio:define needs a name")
  spec = spec or {}
  self.sounds[name] = {
    name = name, asset = spec.asset or name, kind = spec.kind or "sound",
    group = spec.group or (spec.kind == "music" and "music" or "sfx"),
    volume = spec.volume or 1, pitch = spec.pitch or 1,
    voices = spec.voices or 8, cooldown = spec.cooldown or 0,
    near = spec.near or 1, far = spec.far or 30,
  }
  return self
end

function Audio:set_volume(group, volume)
  self.volumes[group] = math.max(0, math.min(volume, 1))
  for _, voice in ipairs(self.voices) do
    if voice.group == group or group == "master" then voice.handle:set_volume(self:gain(voice.group) * voice.base * voice.fade) end
  end
  return self
end

--- A group's volume, 0..1 (1 until it is set).
function Audio:volume(group) return self.volumes[group] or 1 end

--- Silence everything, or stop silencing it. Volumes are kept.
function Audio:set_muted(muted)
  self.muted = muted == true
  for _, voice in ipairs(self.voices) do voice.handle:set_volume(self:gain(voice.group) * voice.base * voice.fade) end
  return self
end

--- The gain of a group right now: its volume times the master, or 0 when muted.
function Audio:gain(group)
  if self.muted then return 0 end
  return (self.volumes.master or 1) * (self.volumes[group] or 1)
end

local function record(self, name, ok, reason, opts)
  self.played = self.played + 1
  self.log[#self.log + 1] = { n = self.played, name = name, ok = ok, reason = reason,
    x = opts and opts.x or nil, y = opts and opts.y or nil, z = opts and opts.z or nil }
  if #self.log > self.history * 2 then
    local kept = {}
    for index = #self.log - self.history + 1, #self.log do kept[#kept + 1] = self.log[index] end
    self.log = kept
  end
  return ok, reason
end

local function count_voices(self, name)
  local count = 0
  for _, voice in ipairs(self.voices) do if voice.name == name then count = count + 1 end end
  return count
end

local function start(self, sound, opts)
  local source = nil
  if self.assets then
    local why
    source, why = self.assets:get(sound.kind, sound.asset)
    if not source then return nil, "no asset: " .. tostring(why) end
  end
  local pitch = opts.pitch or sound.pitch
  if type(pitch) == "table" then
    pitch = self.rng and self.rng:range(pitch[1], pitch[2]) or (pitch[1] + pitch[2]) / 2
  end
  local base = sound.volume * (opts.volume or 1)
  local fade = opts.fade_in and 0 or 1
  local handle = self.backend.play(source, {
    volume = self:gain(sound.group) * base * fade, pitch = pitch, loop = opts.loop == true, name = sound.name,
    x = opts.x, y = opts.x and (opts.y or 0) or nil, z = opts.x and (opts.z or 0) or nil, near = sound.near, far = sound.far,
  })
  local voice = { name = sound.name, group = sound.group, base = base, fade = fade, handle = handle, loop = opts.loop == true }
  self.voices[#self.voices + 1] = voice
  if opts.on_voice then opts.on_voice(handle) end
  return voice
end

--- Play a sound. opts.volume, opts.pitch, opts.loop, opts.on_voice(handle), and opts.x,
--- opts.y, opts.z to play it at a place (see the top of the file). Returns true, or false
--- and why. A voice from `on_voice` can be moved: `handle:set_position(x, y, z)`.
function Audio:play(name, opts)
  opts = opts or {}
  local sound = self.sounds[name]
  if not sound then return record(self, name, false, "unknown sound") end
  if (self.cooldowns[name] or 0) > 0 then return record(self, name, false, "cooldown") end
  if count_voices(self, name) >= sound.voices then return record(self, name, false, "voices") end
  local voice, why = start(self, sound, opts)
  if not voice then return record(self, name, false, why, opts) end
  self.cooldowns[name] = sound.cooldown
  return record(self, name, true, nil, opts)
end

--- Switch the music, crossfading over opts.fade seconds. Asking for the track that is
--- already playing does nothing. Returns true, or false and why.
function Audio:music(name, opts)
  opts = opts or {}
  local sound = self.sounds[name]
  if not sound then return record(self, name, false, "unknown sound") end
  if self.current_music and self.current_music.name == name then return true end
  self:stop_music(opts.fade)
  local fade = opts.fade and opts.fade > 0 and opts.fade or nil
  local voice, why = start(self, sound, { loop = opts.loop ~= false, volume = opts.volume, fade_in = fade ~= nil })
  if not voice then return record(self, name, false, why) end
  if fade then self.fading[#self.fading + 1] = { voice = voice, from = 0, to = 1, time = 0, duration = fade } end
  self.current_music = voice
  return record(self, name, true)
end

--- Stop the music, fading it out over `fade` seconds if given.
function Audio:stop_music(fade)
  local voice = self.current_music
  if not voice then return self end
  self.current_music = nil
  if fade and fade > 0 then
    self.fading[#self.fading + 1] = { voice = voice, from = voice.fade, to = 0, time = 0, duration = fade, stop = true }
  else
    voice.handle:stop()
    voice.stopped = true
  end
  return self
end

--- Stop every sound and the music at once.
function Audio:stop_all()
  for _, voice in ipairs(self.voices) do voice.handle:stop() end
  self.voices, self.fading, self.current_music = {}, {}, nil
  return self
end

--- Advance cooldowns and fades, and forget voices that finished.
function Audio:update(dt)
  for name, left in pairs(self.cooldowns) do
    self.cooldowns[name] = left > dt and left - dt or nil
  end
  local fading = {}
  for _, fade in ipairs(self.fading) do
    fade.time = fade.time + dt
    local t = math.min(1, fade.time / fade.duration)
    fade.voice.fade = fade.from + (fade.to - fade.from) * t
    fade.voice.handle:set_volume(self:gain(fade.voice.group) * fade.voice.base * fade.voice.fade)
    if t < 1 then
      fading[#fading + 1] = fade
    elseif fade.stop then
      fade.voice.handle:stop()
      fade.voice.stopped = true
    end
  end
  self.fading = fading
  local live = {}
  for _, voice in ipairs(self.voices) do
    if not voice.stopped and voice.handle:is_playing() then live[#live + 1] = voice end
  end
  self.voices = live
  return self
end

--- The last requests, oldest first: { { n, name, ok, reason } }. What a test asserts on.
function Audio:recent(count)
  local out = {}
  local first = math.max(1, #self.log - (count or self.history) + 1)
  for index = first, #self.log do out[#out + 1] = self.log[index] end
  return out
end

--- { voices, music, played, volumes }: a line for a debug readout or the agent's context.
function Audio:stats()
  return { voices = #self.voices, music = self.current_music and self.current_music.name or nil,
    played = self.played, muted = self.muted }
end

return Audio
