-- sfx.mix: places sounds on a timeline and writes the result as a WAV. Pure.
--
--   local buffer = Mix.render({
--     { at = 0.2, sound = "beep", freq = 1200, gain = 0.5 },
--     { at = 0,   sound = "hum", length = 30, gain = 0.15, fade_in = 1, fade_out = 2 },
--   }, 30)
--   file:write(Mix.wav(buffer))
--
-- A cue is { at, sound, gain (1), fade_in, fade_out } plus that sound's own options. For a looping sound (hum)
-- `length` is how long it goes on. Loud overlaps are rounded off,
-- never wrapped or hard-clipped.
local Synth = require("modules.sfx.synth")

local Mix = {}

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

-- straight up to 0.8, then eases toward 1
local function soften(v)
  local a = abs(v)
  if a <= 0.8 then return v end
  local out = 0.8 + 0.2 * (1 - math.exp(-(a - 0.8) / 0.2))
  return v < 0 and -out or out
end

local function key(cue)
  local parts = {}
  for k, v in pairs(cue) do
    if k ~= "at" and k ~= "gain" and k ~= "fade_in" and k ~= "fade_out" then parts[#parts + 1] = k .. "=" .. tostring(v) end
  end
  table.sort(parts)
  return table.concat(parts, ";")
end

--- A buffer `duration` seconds long. Returns nil and why for a cue naming no sound.
function Mix.render(cues, duration)
  local rate = Synth.RATE
  local total = max(1, floor(duration * rate + 0.5))
  local out = { rate = rate }
  for i = 1, total do out[i] = 0 end
  local made = {}
  for index, cue in ipairs(cues) do
    local options = cue
    local loops = Synth.LOOPS[cue.sound]
    if loops then                                  -- one loop is made, however long the cue
      options = {}
      for name, value in pairs(cue) do if name ~= "length" then options[name] = value end end
    end
    local k = key(options)
    if not made[k] then
      local buffer, why = Synth.make(cue.sound, options)
      if not buffer then return nil, "cue " .. index .. ": " .. why end
      made[k] = buffer
    end
    local sound = made[k]
    local start = floor((cue.at or 0) * rate + 0.5)
    local gain, fade_in, fade_out = cue.gain or 1, (cue.fade_in or 0) * rate, (cue.fade_out or 0) * rate
    local size = #sound
    local n = size
    if loops then n = cue.length and floor(cue.length * rate + 0.5) or (total - start) end
    for i = max(1, 1 - start), min(n, total - start) do
      local g = gain
      if fade_in > 0 then g = g * min(1, (i - 1) / fade_in) end
      if fade_out > 0 then g = g * min(1, (n - i) / fade_out) end
      out[start + i] = out[start + i] + sound[(i - 1) % size + 1] * g
    end
  end
  for i = 1, total do out[i] = soften(out[i]) end
  return out
end

local function le(value, bytes)
  local out = {}
  for i = 1, bytes do out[i] = string.char(value % 256); value = floor(value / 256) end
  return table.concat(out)
end

--- 16-bit mono PCM, as the bytes of a .wav file.
function Mix.wav(buffer)
  local n = #buffer
  local chunks = { "RIFF", le(36 + n * 2, 4), "WAVEfmt ", le(16, 4), le(1, 2), le(1, 2), le(buffer.rate, 4),
    le(buffer.rate * 2, 4), le(2, 2), le(16, 2), "data", le(n * 2, 4) }
  local char, block = string.char, {}
  for i = 1, n do
    local v = floor(max(-1, min(1, buffer[i])) * 32767 + 0.5)
    if v < 0 then v = v + 65536 end
    block[#block + 1] = char(v % 256, floor(v / 256))
    if #block == 4096 or i == n then chunks[#chunks + 1] = table.concat(block); block = {} end
  end
  return table.concat(chunks)
end

return Mix
