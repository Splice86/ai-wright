-- Deterministic random numbers without love.math, math.random or bitwise operators.
--
-- Park-Miller (MINSTD) is small, pure Lua 5.1, and identical on every Lua build. The
-- product stays below 2^53, so double precision is exact. Streams let one subsystem vary
-- without shifting another's sequence.
--
--   local RNG = require("modules.core.rng")
--   local rng = RNG.new(seed)
--   local loot = rng:stream("loot")
--   local n = loot:int(1, 6)
--   local item = loot:pick(items)
--   local save = rng:save()      -- restore later for a replay
local RNG = {}
RNG.__index = RNG

local MOD = 2147483647
local MUL = 16807

local function normalize(seed)
  seed = math.floor(tonumber(seed) or 1)
  seed = math.abs(seed) % MOD
  if seed == 0 then seed = 1 end
  return seed
end

--- Park-Miller's first outputs are proportional to the seed, so seeds 1, 2, 3 would all
--- open with a roll near zero. Scatter the seed before it becomes the state.
local function scramble(seed)
  local state = seed
  for _ = 1, 4 do state = (state * 48271 + 11) % MOD end
  if state == 0 then state = 1 end
  return state
end

function RNG.new(seed)
  seed = normalize(seed)
  return setmetatable({ state = scramble(seed), seed = seed, streams = {} }, RNG)
end

--- A stable 31-bit hash for a stream name.
local function hash(text)
  local value = 5381
  for index = 1, #text do
    value = (value * 33 + text:byte(index)) % MOD
  end
  return value
end

function RNG:stream(name)
  name = tostring(name or "default")
  if not self.streams[name] then
    self.streams[name] = RNG.new((self.seed + hash(name) * 7919) % MOD)
  end
  return self.streams[name]
end

--- The raw 1..MOD-1 integer.
function RNG:next_int()
  self.state = (self.state * MUL) % MOD
  return self.state
end

--- Uniform [0, 1).
function RNG:float()
  return (self:next_int() - 1) / (MOD - 1)
end

--- Integer in [a, b], inclusive. With one argument, [1, a].
function RNG:int(a, b)
  a = math.floor(tonumber(a) or 1)
  if b == nil then b = a; a = 1 end
  b = math.floor(tonumber(b) or 1)
  if b < a then a, b = b, a end
  return a + math.floor(self:float() * (b - a + 1))
end

--- Uniform float in [a, b).
function RNG:range(a, b)
  return a + self:float() * (b - a)
end

--- Normally distributed float (Box-Muller). Defaults: mean 0, deviation 1.
function RNG:normal(mean, deviation)
  local u = 1 - self:float()            -- (0, 1], so the logarithm is finite
  local v = self:float()
  return (mean or 0) + (deviation or 1) * math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v)
end

--- True with probability `p` (0..1; a non-number is 0).
function RNG:chance(p)
  return self:float() < (tonumber(p) or 0)
end

function RNG:pick(list)
  if not list or #list == 0 then return nil end
  return list[self:int(1, #list)]
end

local function weight_for(item, weight_of)
  local weight
  if type(weight_of) == "function" then
    weight = weight_of(item)
  elseif type(weight_of) == "string" then
    weight = item[weight_of]
  else
    weight = item.weight or 1
  end
  return math.max(0, tonumber(weight) or 0)
end

--- Pick by weight. `weight_of` is a function or a field name; without it each item's
--- `weight` field is used (1 when missing). Once `weight_of` is given, whatever it yields
--- is the weight: nil, false, a missing field or a non-number counts as 0, and a negative
--- weight as 0. An item of weight 0 is never picked. Returns nil for an empty list and
--- when every weight is 0.
function RNG:weighted(list, weight_of)
  if not list or #list == 0 then return nil end
  local total = 0
  for _, item in ipairs(list) do total = total + weight_for(item, weight_of) end
  if total <= 0 then return nil end
  local roll = self:float() * total
  local chosen
  for _, item in ipairs(list) do
    local weight = weight_for(item, weight_of)
    if weight > 0 then
      chosen = item
      roll = roll - weight
      if roll <= 0 then return item end
    end
  end
  return chosen
end

--- In-place Fisher-Yates. Returns the same list.
function RNG:shuffle(list)
  for index = #list, 2, -1 do
    local other = self:int(1, index)
    list[index], list[other] = list[other], list[index]
  end
  return list
end

--- `count` distinct items in random order, without changing `list`.
function RNG:sample(list, count)
  local copy = {}
  for index, item in ipairs(list or {}) do copy[index] = item end
  count = math.max(0, math.min(math.floor(tonumber(count) or 1), #copy))
  for index = 1, count do
    local other = self:int(index, #copy)
    copy[index], copy[other] = copy[other], copy[index]
  end
  for index = #copy, count + 1, -1 do copy[index] = nil end
  return copy
end

--- `sign`: 1 or -1, evenly. `angle`: a uniform angle in [0, 2*pi) radians.
function RNG:sign() return self:chance(0.5) and 1 or -1 end
function RNG:angle() return self:float() * math.pi * 2 end

function RNG:save()
  local streams = {}
  for name, stream in pairs(self.streams) do streams[name] = stream:save() end
  return { state = self.state, seed = self.seed, streams = streams }
end

--- Load a table from `save`: the state, the seed and every stream in it (streams not in the
--- table are dropped). Returns false when `data` is not a table, else true.
function RNG:restore(data)
  if type(data) ~= "table" then return false end
  self.state = tonumber(data.state) or self.state
  self.seed = tonumber(data.seed) or self.seed
  self.streams = {}
  for name, child in pairs(data.streams or {}) do
    local stream = RNG.new(child.seed)
    stream:restore(child)
    self.streams[name] = stream
  end
  return true
end

--- An independent generator at exactly this one's position, streams included.
function RNG:clone()
  local copy = RNG.new(self.seed)
  copy:restore(self:save())
  return copy
end

return RNG
