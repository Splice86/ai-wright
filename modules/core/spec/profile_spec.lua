local ECS = require("modules.core.ecs")
local Profile = require("modules.core.profile")
local Store = require("modules.core.store")

local function fake_clock()
  local now = 0
  return function() return now end, function(seconds) now = now + seconds end
end

return function(t)
  t.test("scopes are timed per frame, nested, and summed across calls", function()
    local clock, advance = fake_clock()
    local profile = Profile.new({ clock = clock })
    for _ = 1, 10 do
      profile:begin("update")
      advance(0.002)
      for _ = 1, 3 do profile:begin("path"); advance(0.001); profile:finish("path") end
      profile:finish("update")
      profile:frame(0.016)
    end
    local report = profile:report()
    t.eq(report.frames, 10)
    t.near(report.frame.avg, 16, 1e-6)
    t.near(report.fps, 62.5, 1e-6)
    t.eq(report.scopes[1].name, "update", "the slowest scope is first")
    t.near(report.scopes[1].avg, 5, 1e-6); t.near(report.scopes[2].avg, 3, 1e-6)
    t.eq(report.scopes[2].calls, 3)
    t.near(report.scopes[1].share, 5 / 16, 1e-6)
    t.contains(table.concat(Profile.format(report), "\n"), "update")
  end)

  t.test("percentiles come from the window, and the window forgets", function()
    local profile = Profile.new({ window = 100 })
    for index = 1, 100 do profile:frame(index == 100 and 0.1 or 0.01) end
    local report = profile:report()
    t.near(report.frame.p50, 10, 1e-6); t.near(report.frame.p99, 10, 1e-6); t.near(report.frame.max, 100, 1e-6)
    for _ = 1, 100 do profile:frame(0.02) end
    t.near(profile:report().frame.max, 20, 1e-6, "the spike has left the window")
    t.eq(profile:report().frames, 200)
  end)

  t.test("a mismatched finish is an error at the call, and measure returns what it timed", function()
    local profile = Profile.new()
    profile:begin("a")
    local ok, why = pcall(profile.finish, profile, "b")
    t.eq(ok, false); t.contains(why, "does not match")
    profile:finish("a")
    local sum, extra = profile:measure("add", function(x, y) return x + y, "also" end, 2, 3)
    t.eq(sum, 5); t.eq(extra, "also")
    profile:count("entities", 42)
    profile:frame(0.01)
    t.eq(profile:report().counters.entities, 42)
    profile:set_enabled(false)
    profile:begin("ignored")
    t.eq(#profile.open, 0, "a disabled profile costs nothing")
  end)

  t.test("ecs and store time each system by name when given a profiler", function()
    local clock, advance = fake_clock()
    local profile = Profile.new({ clock = clock })
    local world = ECS.new()
    world:define("a")
    world:spawn({ a = 1 })
    world.profiler = profile
    world:add_system({ name = "slow", requires = { "a" }, each = function() advance(0.004) end })
    world:add_system({ name = "fast", update = function() advance(0.001) end })
    local store = Store.new({ defaults = {} })
    store.profiler = profile
    store:add_system({ name = "tally", update = function() advance(0.002) end })
    world:update(0.016); store:update(0.016); profile:frame(0.016)
    local by_name = {}
    for _, scope in ipairs(profile:report().scopes) do by_name[scope.name] = scope.avg end
    t.near(by_name.slow, 4, 1e-6); t.near(by_name.fast, 1, 1e-6); t.near(by_name.tally, 2, 1e-6)
  end)
end
