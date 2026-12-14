-- sfx.play: a synthesised buffer as a LÖVE source.
--
--   local source = Play.source(Synth.make("beep")); source:play()
local Play = {}

function Play.data(buffer)
  local data = love.sound.newSoundData(#buffer, buffer.rate, 16, 1)
  for i = 1, #buffer do data:setSample(i - 1, math.max(-1, math.min(1, buffer[i]))) end
  return data
end

function Play.source(buffer)
  return love.audio.newSource(Play.data(buffer), "static")
end

return Play
