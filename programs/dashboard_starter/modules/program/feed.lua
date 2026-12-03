-- The placeholder data source: a made-up reading as a pure function of time. Replace it with a real source
-- (an MQTT topic through modules/iot, an HTTP poll through modules/web) whose readings enter the program the same way.
local Feed = {}

Feed.EVERY = 1          -- seconds between readings

--- The reading at time `t` (seconds): a slow wave with a faster ripple, about 17 to 23.
function Feed.value(t)
  return 20 + 2.5 * math.sin(t / 30) + 0.5 * math.sin(t * 1.7)
end

return Feed
