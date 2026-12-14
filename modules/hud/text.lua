-- hud.text: text that types itself, digits that spin, and filler hex. Pure and repeatable.
local Text = {}

local function hash(a, b) return (math.sin(a * 127.1 + b * 311.7) * 43758.5453) % 1 end

--- As much of `text` as has been typed after `seconds` at `rate` characters a second (60).
function Text.typed(text, seconds, rate)
  local n = math.max(0, math.floor(seconds * (rate or 60)))
  if n >= #text then return text end
  -- never cut a multi-byte character in half
  while n > 0 and (text:byte(n + 1) or 0) >= 128 and (text:byte(n + 1) or 0) < 192 do n = n - 1 end
  return text:sub(1, n)
end

--- `text` with its digits spinning; `k` 0..1 is how much has settled, left to right. At 1 it is exactly `text`,
--- so a readout only ever comes to rest on the true value. `tick` changes the spin.
function Text.scramble(text, k, tick, seed)
  if k >= 1 then return text end
  local digits, total = 0, select(2, text:gsub("%d", ""))
  return (text:gsub("%d", function(d)
    digits = digits + 1
    if digits <= k * total then return d end
    return tostring(math.floor(hash(tick + digits * 13, (seed or 0) + digits) * 10))
  end))
end

--- A line of meaningless hex. Decoration: do not let it pass for data.
function Text.hex(row, seed, groups)
  local out = {}
  for i = 1, groups or 4 do out[i] = ("%04X"):format(math.floor(hash(row + i * 7, (seed or 0) + i) * 65535)) end
  return table.concat(out, " ")
end

return Text
