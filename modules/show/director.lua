-- show.director: auto mode. Listens to the music's features and says which scene to show. Guide: docs/SHOW.md.
--
--   local Director = require("modules.show.director")
--   local d = Director.new({ rng = rng })
--   local id, cut = d:update(dt, heard, entries, current_id, { drop = 1 })   -- nil to stay; cut = true on a drop (switch hard on the beat); drop = sensitivity, 0 = ignore drops
--   d.features                                                   -- { intensity, wobble, fast, groove, calm } smoothed 0..1
--
-- entries: { { id, traits = { calm, groove, wobble, fast, intense } }, ... }. Each effect scores by how well its traits match
-- the features. It only changes when: the current effect has been up at least MIN_HOLD s and a rival has led by MARGIN for
-- LEAD s (or MAX_HOLD passed); or on a drop (fast energy leaps over the slow average after a quiet stretch) -> a cut;
-- or after a long gap with no kick (breakdown) it goes to a calm effect. Never changes during a build-up (level rising with
-- no kicks) until the drop or BUILD_TIMEOUT. Half-time is folded in: the kick rate is brought into 90..180 before "fast".
--
-- Boundaries: pure Lua.
local Director = {}
Director.__index = Director

Director.MIN_HOLD, Director.MAX_HOLD, Director.MARGIN, Director.LEAD = 12, 60, 0.15, 4
Director.BUILD_TIMEOUT, Director.REFRACTORY, Director.BREAKDOWN = 16, 6, 4
Director.DROP_WAIT = 0.6      -- after a drop is spotted, wait at most this long for the next kick to land the cut on

local function clamp(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end
local function ema(old, new, dt, tau) local k = 1 - math.exp(-dt / tau); return old + (new - old) * k end

function Director.fold(bpm)
  if not bpm or bpm <= 0 then return nil end
  while bpm < 90 do bpm = bpm * 2 end
  while bpm > 180 do bpm = bpm / 2 end
  return bpm
end

function Director.new(opts)
  return setmetatable({
    rng = opts and opts.rng, held = 0, shown_at = {}, ever = {}, lvl_fast = 0, lvl_slow = 0, pending = nil, lead = 0, rival = nil, quiet = 0, build = 0, refractory = 0,
    fast_e = 0, slow_e = 0, level_slow = 0, level_prev = 0, rate = 0, kicks = {},
    features = { intensity = 0, wobble = 0, fast = 0.5, groove = 0, calm = 1 },
  }, Director)
end

function Director:score(entry)
  local f, tr = self.features, entry.traits or {}
  local s = (tr.calm or 0.5) * f.calm + (tr.groove or 0.5) * f.groove + (tr.wobble or 0.2) * f.wobble
    + (tr.fast or 0.5) * f.fast + (tr.intense or 0.5) * f.intensity
  -- penalise a trait that is high where the music has none of it
  s = s - math.abs((tr.intense or 0.5) - f.intensity) * 0.6 - math.abs((tr.wobble or 0.2) - f.wobble) * 0.6
  -- variety: an effect not seen for a while (or never) is worth more, one just seen is worth less, and the one on screen
  -- gets steadily more boring the longer it stays; so over a set the whole library gets its turn
  local since = self.shown_at[entry.id]
  if since == nil then s = s + math.min(1.2, self.now / 240 * 1.2)      -- the longer the set, the more an unseen effect is worth
  else s = s + math.min(1, (self.now - since) / 300) * 0.8 - (self.now - since < 60 and 0.5 or 0) end
  if entry.id == self.current_id then s = s - math.min(0.8, self.held / Director.MAX_HOLD * 0.8) end
  return s + (entry.novelty or 0)
end

function Director:observe(dt, heard)
  local f = self.features
  local level, energy = heard.level or 0, heard.energy or 0
  f.intensity = ema(f.intensity, clamp(level * 3, 0, 1), dt, 5)
  f.wobble = ema(f.wobble, clamp(heard.wobble or 0, 0, 1), dt, 4)
  local bpm = Director.fold(heard.bpm)
  f.fast = ema(f.fast, bpm and clamp((bpm - 110) / 70, 0, 1) or 0.3, dt, 6)
  self.fast_e, self.slow_e = ema(self.fast_e, energy, dt, 0.25), ema(self.slow_e, energy, dt, 5)
  self.lvl_fast, self.lvl_slow = ema(self.lvl_fast, level, dt, 0.35), ema(self.lvl_slow, level, dt, 6)
  -- kicks per second over the last 6 s
  local now = (self.now or 0) + dt
  self.now = now
  self.gap_age = (self.gap_age or 9) + dt
  if heard.beat then
    if self.quiet > 1 then self.gap, self.gap_age = self.quiet, 0 end    -- how long it was quiet before this kick
    self.kicks[#self.kicks + 1] = now; self.quiet = 0
  else self.quiet = self.quiet + dt end
  while self.kicks[1] and now - self.kicks[1] > 6 do table.remove(self.kicks, 1) end
  self.rate = #self.kicks / 6
  f.groove = ema(f.groove, clamp(self.rate / 2.5, 0, 1) * (1 - f.wobble), dt, 3)
  f.calm = clamp(1 - self.rate / 1.5, 0, 1) * 0.6 + (1 - f.intensity) * 0.4
  -- a build-up: level rising for a while with no kicks
  local rising = level > self.level_slow * 1.15 and self.quiet > 0.6
  self.build = rising and self.build + dt or math.max(0, self.build - dt * 2)
  self.level_slow = ema(self.level_slow, level, dt, 3)
end

function Director:update(dt, heard, entries, current, opts)
  heard = heard or {}
  if current and self.current_id ~= current then self.current_id = current; self.shown_at[current] = self.now or 0 end
  self:observe(dt, heard)
  self.held, self.refractory = self.held + dt, math.max(0, self.refractory - dt)
  if #entries < 2 then return nil end
  local building = self.build > 4 and self.build < Director.BUILD_TIMEOUT
  -- a drop: the bass comes back hard. Two ways to spot it: the kick returning after a quiet stretch, or the bass level surging
  -- well past its recent average (the usual drop after a build-up, which is also when the build-up lock ends).
  -- It then waits for the next kick (up to DROP_WAIT) so the cut lands on the beat.
  local sens = (opts and opts.drop) or 1
  if sens > 0 and not self.pending and self.refractory <= 0 and self.held > 3 and (self.now or 0) > 10 and self.lvl_slow > 0.04 then
    local after_quiet = self.level_slow > 0.02 and self.fast_e > 0.3 and (self.gap or 0) > 1.2 and (self.gap_age or 9) < 1.5
    local surge = self.lvl_fast > 0.06 and self.lvl_fast > math.max(self.lvl_slow, 0.03) * (1 + 0.8 / sens)
      and self.fast_e > 0.25
    if after_quiet or surge then self.pending, self.pending_age, self.gap = true, 0, 0 end
  end
  if self.pending then
    self.pending_age = self.pending_age + dt
    if heard.beat or self.pending_age >= Director.DROP_WAIT then
      self.pending = nil
      self.build = 0
      return self:pick(entries, current, true), true
    end
  end
  if building then return nil end
  -- a breakdown: no kicks for a while -> a calm effect
  if self.quiet > Director.BREAKDOWN and self.held > 6 then
    local best, top = nil, -1e9
    for _, e in ipairs(entries) do
      local c = (e.traits and e.traits.calm or 0.5) - (e.traits and e.traits.intense or 0.5) * 0.5
      if e.id ~= current and c > top then best, top = e.id, c end
    end
    if best then return self:chosen(best, entries) end
  end
  if self.held < Director.MIN_HOLD then return nil end
  local now_score, best, top = 0, nil, -1e9
  for _, e in ipairs(entries) do
    local s = self:score(e)
    if e.id == current then now_score = s elseif s > top then best, top = e.id, s end
  end
  if best and top > now_score + Director.MARGIN then
    if self.rival == best then self.lead = self.lead + dt else self.rival, self.lead = best, 0 end
    if self.lead >= Director.LEAD then return self:chosen(best, entries) end
  else
    self.rival, self.lead = nil, 0
  end
  if self.held > Director.MAX_HOLD then return self:pick(entries, current, false) end
  return nil
end

function Director:chosen(id)
  self.held, self.rival, self.lead = 0, nil, 0
  self.shown_at[id], self.current_id = self.now or 0, id
  return id
end

--- The best-scoring effect other than the current one (random among the top two for variety).
function Director:pick(entries, current, drop)
  local ranked = {}
  for _, e in ipairs(entries) do
    if e.id ~= current then
      local tr = e.traits or {}
      -- the features lag a drop (they are averages), so a drop picks by how hard the effect hits
      local s = (drop and ((tr.intense or 0.5) + (tr.fast or 0.5) * 0.3) or self:score(e)) + (self.rng and self.rng:range(0, 0.25) or 0)
      ranked[#ranked + 1] = { id = e.id, s = s }
    end
  end
  table.sort(ranked, function(a, b) return a.s > b.s end)
  if drop then self.refractory = Director.REFRACTORY end
  -- a weighted pick among the best three, so it is not always the same winner
  local top = math.min(3, #ranked)
  local pick = ranked[1]
  if top > 1 and self.rng then
    local weights, total = {}, 0
    for i = 1, top do weights[i] = math.max(0.05, ranked[i].s - ranked[top].s + 0.3); total = total + weights[i] end
    local r = self.rng:float() * total
    for i = 1, top do r = r - weights[i]; if r <= 0 then pick = ranked[i]; break end end
  end
  return self:chosen(pick and pick.id or current)
end

return Director
