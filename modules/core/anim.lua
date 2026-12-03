-- Frame animation as data and arithmetic: which frame is showing, and what just happened.
--
--   local Anim = require("modules.core.anim")
--   local clips = {                                   -- content data: lives with the entity
--     idle   = { frames = { 1, 2 }, fps = 2 },
--     walk   = { frames = { 3, 4, 5, 6 }, fps = 10 },
--     attack = { frames = { 7, 8, 9 }, durations = { 0.05, 0.05, 0.2 }, loop = false,
--                next = "idle", events = { [2] = "hit" } },
--   }
--   local anim = Anim.new(clips, "idle")
--   anim:play("attack")
--   local fired = anim:update(dt)       -- { "hit" } on the update that reaches frame 2
--   local frame = anim:frame()          -- 8: an index into the sprite sheet
--
-- A frame is whatever the clip lists: a sheet index, a quad name, an image id. This module
-- never draws and never loads. The presentation layer turns `anim:frame()` into a
-- `love.graphics` Quad; the simulation may read `fired` ("hit" lands the blow) and
-- `anim:finished()`. Clips are plain data, so they sit in the entity's content file and
-- the same module animates every kind of thing.
--
-- Boundaries: pure Lua, no love.*, driven only by `dt`. State is the clip name and a time,
-- so `to_table`/`from_table` save it.
local Anim = {}
Anim.__index = Anim

local function duration_of(clip, index)
  if clip.durations and clip.durations[index] then return clip.durations[index] end
  return 1 / (clip.fps or 10)
end

--- `clips` is a map name -> { frames, fps | durations, loop (default true), next, events }.
--- Returns the animation, or raises on a malformed clip table (a content error: validate
--- clips when content loads, with `Anim.check`).
function Anim.new(clips, start)
  local ok, why = Anim.check(clips)
  assert(ok, why)
  local self = setmetatable({ clips = clips, clip = nil, time = 0, index = 1, done = false, speed = 1 }, Anim)
  if start then self:play(start) end
  return self
end

--- Is this a usable clip table? Returns true, or false and the first problem.
function Anim.check(clips)
  if type(clips) ~= "table" then return false, "clips must be a table" end
  for name, clip in pairs(clips) do
    if type(clip) ~= "table" or type(clip.frames) ~= "table" or #clip.frames == 0 then
      return false, "clip " .. tostring(name) .. " needs a non-empty frames list"
    end
    if clip.fps and clip.fps <= 0 then return false, "clip " .. tostring(name) .. ": fps must be positive" end
    if clip.next and not clips[clip.next] then
      return false, "clip " .. tostring(name) .. ": next clip " .. tostring(clip.next) .. " does not exist"
    end
  end
  return true
end

--- Switch clips. Asking for the clip already playing does nothing unless opts.restart.
--- Returns true, or false and why (an unknown clip changes nothing).
function Anim:play(name, opts)
  if not self.clips[name] then return false, "unknown clip: " .. tostring(name) end
  if self.clip == name and not (opts and opts.restart) and not self.done then return true end
  self.clip, self.time, self.index, self.done = name, 0, 1, false
  return true
end

--- Advance by `dt` seconds. Returns the events of frames entered during this update (a
--- list of names), or nil when there were none.
function Anim:update(dt)
  local clip = self.clips[self.clip]
  if not clip or self.done then return nil end
  local fired = nil
  self.time = self.time + dt * self.speed
  local guard = 0
  while self.time >= duration_of(clip, self.index) do
    guard = guard + 1
    if guard > 1000 then self.time = 0 break end          -- a zero-length clip must not hang
    self.time = self.time - duration_of(clip, self.index)
    if self.index < #clip.frames then
      self.index = self.index + 1
    elseif clip.loop == false then
      if clip.next then
        self.clip, self.index = clip.next, 1
        clip = self.clips[self.clip]
      else
        self.done, self.time = true, 0
        break
      end
    else
      self.index = 1
    end
    local event = clip.events and clip.events[self.index]
    if event then
      fired = fired or {}
      fired[#fired + 1] = event
    end
  end
  return fired
end

--- The current frame, as the clip lists it.
function Anim:frame()
  local clip = self.clips[self.clip]
  return clip and clip.frames[self.index] or nil
end

--- True once a non-looping clip has shown its last frame for its full time.
function Anim:finished() return self.done end

--- Plain data, for a save or a reload: which clip, and where in it.
function Anim:to_table()
  return { clip = self.clip, time = self.time, index = self.index, done = self.done, speed = self.speed }
end

--- Take the values `to_table` gave. Returns true, or false and why not.
function Anim:from_table(data)
  if type(data) ~= "table" or not self.clips[data.clip] then return false, "unknown clip" end
  self.clip, self.time, self.done = data.clip, tonumber(data.time) or 0, data.done == true
  self.index = math.max(1, math.min(tonumber(data.index) or 1, #self.clips[data.clip].frames))
  self.speed = tonumber(data.speed) or 1
  return true
end

return Anim
