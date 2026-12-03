local Scenes = require("modules.core.scenes")

local function recorder(log, name, extra)
  return function(context)
    local scene = {
      enter = function(self, args) log[#log + 1] = name .. ":enter" .. (args and (":" .. tostring(args)) or "") end,
      exit = function() log[#log + 1] = name .. ":exit" end,
      pause = function() log[#log + 1] = name .. ":pause" end,
      resume = function(self, result) log[#log + 1] = name .. ":resume" .. (result and (":" .. tostring(result)) or "") end,
      update = function() log[#log + 1] = name .. ":update" end,
      draw = function() log[#log + 1] = name .. ":draw" end,
      context = context,
    }
    for key, value in pairs(extra or {}) do scene[key] = value end
    return scene
  end
end

return function(t)
  t.test("push, pop and replace run the lifecycle in order", function()
    local log = {}
    local scenes = Scenes.new({ context = { score = 7 } })
    scenes:register("title", recorder(log, "title"))
    scenes:register("play", recorder(log, "play"))
    scenes:register("pause", recorder(log, "pause"))
    scenes:push("title")
    scenes:replace("play", "level1")
    scenes:push("pause")
    scenes:pop("resumed")
    t.eq(table.concat(log, " "), "title:enter title:exit play:enter:level1 play:pause pause:enter pause:exit play:resume:resumed")
    t.eq(table.concat(scenes:names(), ","), "play")
    local name, scene = scenes:top()
    t.eq(name, "play")
    t.eq(scene.context.score, 7, "the context is the only way services reach a scene")
    local ok, why = scenes:push("credits")
    t.eq(ok, false); t.contains(why, "credits")
    t.eq(scenes:depth(), 1, "an unknown scene changes nothing")
  end)

  t.test("a transparent scene draws over the one below; only the top updates by default", function()
    local log = {}
    local scenes = Scenes.new()
    scenes:register("play", recorder(log, "play"))
    scenes:register("pause", recorder(log, "pause", { transparent = true }))
    scenes:register("hud", recorder(log, "hud", { transparent = true, update_below = true }))
    scenes:push("play"); scenes:push("pause")
    for index = #log, 1, -1 do log[index] = nil end
    scenes:update(0.1); scenes:draw()
    t.eq(table.concat(log, " "), "pause:update play:draw pause:draw")
    scenes:replace("hud")
    for index = #log, 1, -1 do log[index] = nil end
    scenes:update(0.1)
    t.eq(table.concat(log, " "), "play:update hud:update")
  end)

  t.test("send reaches only the top scene", function()
    local scenes = Scenes.new()
    local got = {}
    scenes:register("a", function() return { keypressed = function(_, key) got[#got + 1] = "a:" .. key; return true end } end)
    scenes:register("b", function() return {} end)
    scenes:push("a")
    t.eq(scenes:send("keypressed", "x"), true)
    scenes:push("b")
    t.eq(scenes:send("keypressed", "y"), nil)
    t.eq(table.concat(got, " "), "a:x")
  end)

  t.test("reload rebuilds every scene from its new factory and keeps its state", function()
    local scenes = Scenes.new()
    local function version(n)
      return function()
        return {
          version = n, count = 0,
          enter = function(self, args) self.count = args or 0 end,
          snapshot = function(self) return { count = self.count } end,
          restore = function(self, data) self.count = data.count end,
        }
      end
    end
    scenes:register("play", version(1))
    scenes:push("play", 5)
    local _, old = scenes:top()
    old.count = 42
    scenes:register("play", version(2))
    t.eq(scenes:reload(), true)
    local _, new = scenes:top()
    t.ok(new ~= old, "a new instance, built by the new code")
    t.eq(new.version, 2)
    t.eq(new.count, 42)
  end)
end
