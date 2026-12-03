-- The slot: switching add-ons in a running host. The lifecycle and its order, the state handoff to a newer
-- version, and containment: an add-on that fails or hangs while loading, building, entering or running is
-- stopped and reported, and the slot keeps or goes back to what it showed before.
local Slot = require("modules.addons.slot")
local Loader = require("modules.addons.loader")

-- An add-on whose every lifecycle call is written to `log` as "<name>@<version>:<call>".
local function addon(log, name, version, behaviour)
  behaviour = behaviour or {}
  local function note(what) log[#log + 1] = name .. "@" .. version .. ":" .. what end
  return {
    name = name, version = version,
    module = {
      title = name,
      new = function(ctx)
        note("new")
        if behaviour.new then behaviour.new(ctx) end
        local object = { ctx = ctx, count = ctx.handoff and ctx.handoff.count or 0 }
        function object:enter() note("enter"); if behaviour.enter then behaviour.enter(self) end end
        function object:leave() note("leave") end
        function object:unload() note("unload") end
        function object:update(dt)
          self.count = self.count + 1
          if behaviour.update then behaviour.update(self, dt) end
        end
        function object:draw() if behaviour.draw then behaviour.draw(self) end end
        function object:snapshot()
          if behaviour.snapshot then return behaviour.snapshot(self) end
          return { count = self.count }
        end
        function object:status() return { count = self.count } end
        return object
      end,
    },
  }
end

local function catalog(entries)
  return function(name)
    local source = entries[name]
    if not source then return nil, "there is no add-on called " .. name end
    return source
  end
end

local function joined(log) return table.concat(log, " ") end

local function files(tree)
  return function(path) return tree[path] end
end

return function(t)
  t.test("switch: build the new one while the old is in front, then leave, enter, unload", function()
    local log = {}
    local slot = Slot.new({ load = catalog({ a = addon(log, "a", "1.0.0"), b = addon(log, "b", "1.0.0") }) })
    t.ok(slot:switch("a", { room = "hall" }))
    t.eq(joined(log), "a@1.0.0:new a@1.0.0:enter")
    t.eq(slot:current().name, "a"); t.eq(slot:current().params.room, "hall"); t.eq(slot:current().title, "a")
    for k in pairs(log) do log[k] = nil end
    t.ok(slot:switch("b"))
    t.eq(joined(log), "b@1.0.0:new a@1.0.0:leave b@1.0.0:enter a@1.0.0:unload")
    t.eq(slot:current().name, "b"); t.eq(slot.switches, 2)
  end)

  t.test("ctx: the host's context, the params, the add-on's name and version", function()
    local seen
    local slot = Slot.new({
      load = catalog({ a = addon({}, "a", "1.2.0", { new = function(ctx) seen = ctx end }) }),
      context = function(info) return { ui = "the ui", asked = info.name .. " " .. info.version } end,
    })
    t.ok(slot:switch("a", { x = 1 }))
    t.eq(seen.ui, "the ui"); t.eq(seen.asked, "a 1.2.0"); t.eq(seen.params.x, 1)
    t.eq(seen.addon.name, "a"); t.eq(seen.addon.version, "1.2.0"); t.eq(seen.handoff, nil)
    t.eq(slot:ctx(), seen, "the host can find the ctx it gave the add-on in front")
  end)

  t.test("a newer version of the one in front gets its snapshot: the state survives the swap", function()
    local log = {}
    local entries = { a = addon(log, "a", "1.0.0") }
    local slot = Slot.new({ load = catalog(entries) })
    slot:switch("a")
    for _ = 1, 3 do slot:update(0.1) end
    local seen
    entries.a = addon(log, "a", "1.1.0", { new = function(ctx) seen = ctx end })
    t.ok(slot:reload())
    t.eq(seen.handoff.count, 3); t.eq(seen.handoff_from, "1.0.0")
    t.eq(slot:object().count, 3); t.eq(slot:current().version, "1.1.0")
    local _, status = slot:status()
    t.eq(status.count, 3)
  end)

  t.test("a different add-on gets no handoff", function()
    local seen = "unset"
    local slot = Slot.new({ load = catalog({ a = addon({}, "a", "1.0.0"),
                                             b = addon({}, "b", "1.0.0", { new = function(ctx) seen = ctx.handoff end }) }) })
    slot:switch("a"); slot:update(0); slot:switch("b")
    t.eq(seen, nil)
  end)

  t.test("a snapshot that is not plain data is not handed over, and the swap still happens", function()
    local log = {}
    local entries = { a = addon(log, "a", "1.0.0", { snapshot = function() return { f = print } end }) }
    local slot = Slot.new({ load = catalog(entries) })
    slot:switch("a")
    local seen = "unset"
    entries.a = addon(log, "a", "2.0.0", { new = function(ctx) seen = ctx.handoff end })
    t.ok(slot:reload())
    t.eq(seen, nil); t.eq(slot:current().version, "2.0.0")
    t.eq(slot:faults()[1].phase, "snapshot"); t.contains(slot:faults()[1].message, "only tables, text")
  end)

  t.test("a load or build that fails leaves the current add-on in front, untouched", function()
    local log, faults = {}, {}
    local entries = {
      a = addon(log, "a", "1.0.0"),
      boom = addon(log, "boom", "1.0.0", { new = function() error("no lights found") end }),
      notable = { name = "notable", module = { new = function() return 42 end } },
      nomodule = { name = "nomodule", module = "text" },
    }
    local slot = Slot.new({ load = catalog(entries), on_fault = function(f) faults[#faults + 1] = f end })
    slot:switch("a"); log = {}
    local ok, failure = slot:switch("missing")
    t.eq(ok, false); t.eq(failure.phase, "load"); t.contains(failure.message, "no add-on called missing")
    ok, failure = slot:switch("boom")
    t.eq(ok, false); t.eq(failure.phase, "new"); t.contains(failure.message, "no lights found")
    t.ok(failure.traceback); t.eq(failure.name, "boom")
    t.eq(select(2, slot:switch("notable")).message, "notable: new(ctx) must return an object (a table)")
    t.contains(select(2, slot:switch("nomodule")).message, "must return { new = function(ctx)")
    t.eq(slot:current().name, "a"); t.eq(#faults, 4)
    for _, line in ipairs(log) do t.ok(not line:find("^a@"), "a was not touched: " .. line) end
  end)

  t.test("a new add-on that fails to enter is unloaded and the old one entered again", function()
    local log = {}
    local entries = { a = addon(log, "a", "1.0.0"),
                      b = addon(log, "b", "1.0.0", { enter = function() error("enter failed") end }) }
    local slot = Slot.new({ load = catalog(entries) })
    slot:switch("a"); for k in pairs(log) do log[k] = nil end
    local ok, failure = slot:switch("b")
    t.eq(ok, false); t.eq(failure.phase, "enter"); t.eq(failure.fallback, "a")
    t.eq(joined(log), "b@1.0.0:new a@1.0.0:leave b@1.0.0:enter b@1.0.0:unload a@1.0.0:enter")
    t.eq(slot:current().name, "a")
  end)

  t.test("methods: an object without what the host needs is refused", function()
    local slot = Slot.new({ load = catalog({ a = { name = "a", module = { new = function() return {} end } } }),
                            methods = { "draw" } })
    local ok, failure = slot:switch("a")
    t.eq(ok, false); t.contains(failure.message, "needs draw()")
  end)

  t.test("an add-on that errors while running falls back to the one in front before it, with its state", function()
    local log, faults = {}, {}
    local entries = { a = addon(log, "a", "1.0.0"),
                      b = addon(log, "b", "1.0.0", { update = function(self) if self.count == 2 then error("bad frame") end end }) }
    local slot = Slot.new({ load = catalog(entries), on_fault = function(f, s) faults[#faults + 1] = { f, s:current() } end })
    slot:switch("a"); slot:update(0); slot:update(0)
    slot:switch("b"); for k in pairs(log) do log[k] = nil end
    t.ok(slot:update(0))
    local ok, failure = slot:update(0)
    t.eq(ok, false); t.eq(failure.phase, "update"); t.contains(failure.message, "bad frame"); t.eq(failure.fallback, "a")
    t.eq(joined(log), "b@1.0.0:unload a@1.0.0:new a@1.0.0:enter")
    t.eq(slot:current().name, "a"); t.eq(slot:object().count, 2, "a came back with the state it left with")
    t.eq(slot:ctx().addon.name, "a", "and slot:ctx() is the one built for it")
    t.eq(faults[1][2].name, "a", "on_fault is called after the fallback")
    t.ok(slot:update(0))
  end)

  t.test("a broken new version falls back to the version it replaced, its code and its state", function()
    local log = {}
    local entries = { a = addon(log, "a", "1.0.0") }
    local slot = Slot.new({ load = catalog(entries) })
    slot:switch("a"); slot:update(0)
    entries.a = addon(log, "a", "2.0.0", { draw = function() error("2.0 draws badly") end })
    t.ok(slot:reload())
    local ok, failure = slot:draw(100, 100)
    t.eq(ok, false); t.eq(failure.phase, "draw"); t.eq(failure.version, "2.0.0")
    t.eq(slot:current().version, "1.0.0", "the old code, kept, not the file on disk")
    t.eq(slot:object().ctx.handoff.count, 1)
  end)

  t.test("with nothing before it, a failing add-on leaves the slot empty for the host's own screen", function()
    local slot = Slot.new({ load = catalog({ a = addon({}, "a", "1.0.0", { draw = function() error("x") end }) }) })
    slot:switch("a")
    local ok, failure = slot:draw()
    t.eq(ok, false); t.eq(failure.fallback, nil); t.eq(slot:current(), nil)
    t.ok(slot:update(0), "an empty slot does nothing"); t.ok(slot:draw())
  end)

  t.test("the fallback goes back one step only", function()
    local bad = { draw = function() error("x") end }
    local slot = Slot.new({ load = catalog({ a = addon({}, "a", "1.0.0", bad), b = addon({}, "b", "1.0.0", bad) }) })
    slot:switch("a"); slot:switch("b")
    slot:draw(); t.eq(slot:current().name, "a")
    slot:draw(); t.eq(slot:current(), nil, "a failing too does not bring b back")
  end)

  t.test("stop: leave and unload; the slot is empty; the stopped one is what a failure falls back to", function()
    local log = {}
    local entries = { a = addon(log, "a", "1.0.0"), b = addon(log, "b", "1.0.0", { update = function() error("x") end }) }
    local slot = Slot.new({ load = catalog(entries) })
    slot:switch("a"); for k in pairs(log) do log[k] = nil end
    t.ok(slot:stop())
    t.eq(joined(log), "a@1.0.0:leave a@1.0.0:unload"); t.eq(slot:current(), nil); t.ok(slot:stop(), "twice is fine")
    slot:switch("b"); slot:update(0)
    t.eq(slot:current().name, "a")
  end)

  t.test("release is accepted as unload", function()
    local released = false
    local slot = Slot.new({ load = catalog({ a = { name = "a", module = { new = function()
      return { release = function() released = true end }
    end } } }) })
    slot:switch("a"); slot:stop()
    t.eq(released, true)
  end)

  t.test("a hung draw is interrupted, reported as a hang, and the host carries on", function()
    local tree = {
      ["programs/spin/program.lua"] = "return { new = function() return { draw = function() while true do end end } end }",
      ["programs/calm/program.lua"] = "return { new = function() return { draw = function() end } end }",
    }
    local slot = Slot.new({ load = Loader.new({ roots = { "programs" }, read = files(tree) }),
                            hang = { load = 1, frame = 0.2 } })
    t.ok(slot:switch("calm")); t.ok(slot:switch("spin"))
    local ok, failure = slot:draw()
    t.eq(ok, false); t.eq(failure.hang, true); t.eq(failure.phase, "draw"); t.contains(failure.message, "programs/spin/program.lua")
    t.eq(slot:current().name, "calm")
  end)

  t.test("inside a development run's guard, the outer hang check interrupts and the slot still contains it", function()
    local Guard = require("modules.core.guard")
    local tree = {
      ["programs/spin/program.lua"] = "return { new = function() return { draw = function() while true do end end } end }",
    }
    local slot = Slot.new({ load = Loader.new({ roots = { "programs" }, read = files(tree) }), hang = { load = 5, frame = 5 } })
    slot:switch("spin")
    local outer = Guard.new({ hang_seconds = 0.2 })
    local inner_ok, inner_failure
    local ok = outer:call("frame", function() inner_ok, inner_failure = slot:draw() end)
    t.eq(ok, true, "the host's frame goes on")
    t.eq(inner_ok, false); t.eq(inner_failure.hang, true); t.eq(slot:current(), nil)
  end)

  t.test("a load that never ends is interrupted and the current add-on stays", function()
    local tree = {
      ["programs/calm/program.lua"] = "return { new = function() return {} end }",
      ["programs/stuck/program.lua"] = "local n = 0 while true do n = n + 1 end",
      ["programs/stucknew/program.lua"] = "return { new = function() while true do end end }",
    }
    local slot = Slot.new({ load = Loader.new({ roots = { "programs" }, read = files(tree) }),
                            hang = { load = 0.2, frame = 0.2 } })
    slot:switch("calm")
    local ok, failure = slot:switch("stuck")
    t.eq(ok, false); t.eq(failure.phase, "load"); t.eq(failure.hang, true)
    ok, failure = slot:switch("stucknew")
    t.eq(ok, false); t.eq(failure.phase, "new"); t.eq(failure.hang, true)
    t.eq(slot:current().name, "calm")
  end)

  t.test("faults are kept (the last 20); snapshot is plain data for program_state", function()
    local slot = Slot.new({ load = catalog({ a = addon({}, "a", "1.0.0") }) })
    for _ = 1, 25 do slot:switch("missing") end
    t.eq(#slot:faults(), 20)
    slot:switch("a")
    local snap = slot:snapshot()
    t.eq(snap.current.name, "a"); t.eq(#snap.faults, 5); t.eq(snap.faults[1].phase, "load"); t.eq(snap.switches, 1)
    t.eq(require("modules.core.json").decode(require("modules.core.json").encode(snap)).current.version, "1.0.0")
  end)

  t.test("a loader that raises is a load failure, not a crash", function()
    local slot = Slot.new({ load = function() error("disk on fire") end })
    local ok, failure = slot:switch("a")
    t.eq(ok, false); t.contains(failure.message, "disk on fire")
  end)
end
