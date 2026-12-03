-- Profile: where the frame's time goes, as numbers an agent can read.
--
-- "Measure first" needs something to measure with. This keeps a rolling window of frame
-- times and of named scopes, and reports averages, percentiles and each scope's share.
--
--   local Profile = require("modules.core.profile")
--   local profile = Profile.new({ clock = love.timer.getTime })
--   world.profiler = profile          -- ecs and store time each system by name when set
--   program.profiler = profile
--
--   function love.update(dt)
--     profile:frame(dt)               -- once per frame
--     profile:begin("simulate"); world:update(dt); profile:finish("simulate")
--     profile:count("entities", world:entity_count())
--   end
--
--   -- catching a hitch: one record for every frame that took too long
--   local profile = Profile.new({ clock = love.timer.getTime, slow = 0.030,
--     on_slow = function(record) dev:log("perf", "hitch", record) end })
--
--   local report = profile:report()
--   -- report.frame = { avg, p50, p95, p99, max } in ms;  report.fps
--   -- report.scopes = { { name, avg, max, calls, share } }, slowest first
--   print(table.concat(Profile.format(report), "\n"))
--
-- Put `profile:report()` in `program_state` while tuning, so before and after are data in the
-- same place. A scope costs two clock reads; remove a scope from a hot inner loop once it
-- has told you what you needed.
--
-- Boundaries: pure Lua, no love.*. The clock is passed in (`love.timer.getTime` in a program,
-- a fake in a test); the default is `os.clock`, which measures CPU time and is good enough
-- to compare two runs. It observes and never changes behaviour.
local Profile = {}
Profile.__index = Profile

--- opts.clock (seconds, high resolution), opts.window (frames kept, default 240),
--- opts.slow (seconds) and opts.on_slow(record): called for every frame longer than `slow`
--- with what that one frame spent: { frame, ms, scopes = { name = ms }, rest (ms not in any
--- scope: the GPU, vsync, the OS), counters = { name = value } }. Averages hide a hitch;
--- this is how one is caught: log the record, reproduce the hitch, read the log.
function Profile.new(opts)
  opts = opts or {}
  return setmetatable({
    slow = opts.slow, on_slow = opts.on_slow,
    clock = opts.clock or os.clock, window = opts.window or 240,
    frames = {}, frame_at = 0, frame_count = 0,
    scopes = {}, order = {}, open = {}, counters = {}, enabled = true,
  }, Profile)
end

local function scope_of(self, name)
  local scope = self.scopes[name]
  if not scope then
    scope = { name = name, samples = {}, at = 0, current = 0, calls = 0, max = 0, total_calls = 0 }
    self.scopes[name] = scope
    self.order[#self.order + 1] = name
  end
  return scope
end

--- Open a scope. Scopes nest; the same name may be opened many times in a frame.
function Profile:begin(name)
  if not self.enabled then return end
  self.open[#self.open + 1] = name
  self.open[#self.open + 1] = self.clock()
end

--- Close the scope opened last. `name` is checked, so a missing `finish` is found at once.
function Profile:finish(name)
  if not self.enabled then return end
  local count = #self.open
  if count > 2 then scope_of(self, name).nested = true end       -- inside another scope: not counted twice
  if count < 2 or self.open[count - 1] ~= name then
    error("Profile:finish(" .. tostring(name) .. ") does not match the open scope " .. tostring(self.open[count - 1]), 2)
  end
  local started = self.open[count]
  self.open[count], self.open[count - 1] = nil, nil
  local scope = scope_of(self, name)
  scope.current = scope.current + (self.clock() - started)
  scope.calls = scope.calls + 1
end

--- Time one call: `local path = profile:measure("pathfind", Pathfind.find, opts)`.
function Profile:measure(name, fn, ...)
  self:begin(name)
  local a, b, c, d = fn(...)
  self:finish(name)
  return a, b, c, d
end

--- Record a number to show beside the timings: entity counts, pool sizes, draw calls.
function Profile:count(name, value)
  self.counters[name] = value
end

--- End one frame and start the next. `dt` is the frame's real duration in seconds.
function Profile:frame(dt)
  if not self.enabled then return end
  self.frame_at = self.frame_at % self.window + 1
  self.frames[self.frame_at] = dt or 0
  self.frame_count = self.frame_count + 1
  if self.slow and self.on_slow and (dt or 0) > self.slow then
    local record = { frame = self.frame_count, ms = dt * 1000, scopes = {}, counters = {} }
    local inside = 0
    for _, name in ipairs(self.order) do
      local spent = self.scopes[name].current
      if spent > 0 then record.scopes[name] = spent * 1000 end
      if not self.scopes[name].nested then inside = inside + spent end
    end
    record.rest = dt * 1000 - inside * 1000
    for name, value in pairs(self.counters) do record.counters[name] = value end
    self.on_slow(record)
  end
  for _, name in ipairs(self.order) do
    local scope = self.scopes[name]
    scope.at = scope.at % self.window + 1
    scope.samples[scope.at] = scope.current
    if scope.current > scope.max then scope.max = scope.current end
    scope.total_calls = scope.total_calls + scope.calls
    scope.last_calls = scope.calls
    scope.current, scope.calls = 0, 0
  end
end

--- Turn timing on or off. Off, `begin` and `finish` do nothing.
function Profile:set_enabled(enabled) self.enabled = enabled == true; if not self.enabled then self.open = {} end end

--- Forget everything measured so far (keep the scopes' names).
function Profile:reset()
  self.frames, self.frame_at, self.frame_count = {}, 0, 0
  for _, scope in pairs(self.scopes) do scope.samples, scope.at, scope.max, scope.total_calls = {}, 0, 0, 0 end
  return self
end

local function percentile(sorted, fraction)
  if #sorted == 0 then return 0 end
  return sorted[math.max(1, math.min(#sorted, math.ceil(#sorted * fraction)))]
end

--- The window as data. Times are milliseconds.
function Profile:report()
  local sorted, total, max = {}, 0, 0
  for index, value in ipairs(self.frames) do
    sorted[index] = value
    total = total + value
    if value > max then max = value end
  end
  table.sort(sorted)
  local count = #sorted
  local average = count > 0 and total / count or 0
  local report = {
    frames = self.frame_count, window = count,
    frame = { avg = average * 1000, p50 = percentile(sorted, 0.5) * 1000, p95 = percentile(sorted, 0.95) * 1000,
      p99 = percentile(sorted, 0.99) * 1000, max = max * 1000 },
    fps = average > 0 and 1 / average or 0,
    memory_kb = collectgarbage("count"),
    scopes = {}, counters = {},
  }
  for _, name in ipairs(self.order) do
    local scope = self.scopes[name]
    local sum = 0
    for _, value in ipairs(scope.samples) do sum = sum + value end
    local scope_average = #scope.samples > 0 and sum / #scope.samples or 0
    report.scopes[#report.scopes + 1] = {
      name = name, avg = scope_average * 1000, max = scope.max * 1000, calls = scope.last_calls or 0,
      share = average > 0 and scope_average / average or 0,
    }
  end
  table.sort(report.scopes, function(a, b)
    if a.avg ~= b.avg then return a.avg > b.avg end
    return a.name < b.name
  end)
  for name, value in pairs(self.counters) do report.counters[name] = value end
  return report
end

--- A report as lines of text, slowest scope first.
function Profile.format(report)
  local lines = { string.format("frame %.2f ms avg, %.2f p95, %.2f p99, %.2f max (%.0f fps, %d frames, %.0f KB)",
    report.frame.avg, report.frame.p95, report.frame.p99, report.frame.max, report.fps, report.window, report.memory_kb) }
  for _, scope in ipairs(report.scopes) do
    lines[#lines + 1] = string.format("  %-24s %7.3f ms avg  %7.3f max  %3.0f%%  x%d", scope.name, scope.avg, scope.max, scope.share * 100, scope.calls)
  end
  local names = {}
  for name in pairs(report.counters) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do lines[#lines + 1] = string.format("  %-24s %s", name, tostring(report.counters[name])) end
  return lines
end

return Profile
