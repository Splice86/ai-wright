-- Scenes: the stack of screens a program is in (title, play, pause, inventory, program over).
--
--   local Scenes = require("modules.core.scenes")
--   local scenes = Scenes.new({ context = { program = program, ui = ui } })
--   scenes:register("title", require("modules.program.scenes.title"))    -- a factory
--   scenes:register("play",  require("modules.program.scenes.play"))
--   scenes:register("pause", require("modules.program.scenes.pause"))
--   scenes:push("title")
--
--   -- host adapter: three thin calls
--   scenes:update(dt)
--   scenes:draw()
--   scenes:send("keypressed", key)        -- the top scene's `keypressed(self, key)`, if it has one
--
-- A scene module returns a factory: `function(context) return { ... } end`. The scene is a
-- table of optional methods, all called with the scene itself first:
--   enter(self, args)   exit(self)        pushed / removed
--   pause(self)         resume(self, result)   covered by another scene / uncovered again
--   update(self, dt)    draw(self, ...)
--   snapshot(self) -> data,  restore(self, data)   to survive a reload
-- and two flags: `transparent = true` draws the scene underneath first (a pause menu over
-- the program); `update_below = true` keeps the scene underneath updating.
--
-- Scenes do not require each other. One asks the stack for another by name
-- (`self.scenes:push("pause")`), so any scene can be replaced or tested alone, and
-- `context` is the only way shared services reach a scene.
--
-- Boundaries: pure Lua, no love.*. It dispatches; it does not draw or read input. Because
-- instances come from factories, `scenes:reload()` after a live reload rebuilds every scene
-- on the stack from the new code and hands each its `snapshot`.
local Scenes = {}
Scenes.__index = Scenes

--- opts.context: the one table handed to every factory (services, never globals).
function Scenes.new(opts)
  opts = opts or {}
  return setmetatable({ context = opts.context or {}, factories = {}, stack = {} }, Scenes)
end

--- Register (or replace) a scene factory: function(context) -> scene table.
function Scenes:register(name, factory)
  assert(type(name) == "string" and name ~= "", "Scenes:register needs a name")
  assert(type(factory) == "function", "scene " .. name .. " must be registered as a factory function")
  self.factories[name] = factory
  return self
end

local function call(entry, method, ...)
  local fn = entry and entry.scene[method]
  if fn then return fn(entry.scene, ...) end
  return nil
end

local function build(self, name)
  local factory = self.factories[name]
  if not factory then return nil, "unknown scene: " .. tostring(name) end
  local scene = factory(self.context)
  if type(scene) ~= "table" then return nil, "scene factory " .. name .. " did not return a table" end
  scene.scenes = self
  scene.name = name
  return scene
end

--- Put a scene on top. The one underneath is paused. Returns true, or false and why.
function Scenes:push(name, args)
  local scene, why = build(self, name)
  if not scene then return false, why end
  call(self.stack[#self.stack], "pause")
  self.stack[#self.stack + 1] = { name = name, args = args, scene = scene }
  call(self.stack[#self.stack], "enter", args)
  return true
end

--- Remove the top scene. `result` is handed to the scene underneath as it resumes.
function Scenes:pop(result)
  local entry = table.remove(self.stack)
  if not entry then return false, "no scene to pop" end
  call(entry, "exit")
  call(self.stack[#self.stack], "resume", result)
  return true
end

--- Swap the top scene for another (title -> play): exit one, enter the other.
function Scenes:replace(name, args)
  local scene, why = build(self, name)
  if not scene then return false, why end
  local old = table.remove(self.stack)
  call(old, "exit")
  self.stack[#self.stack + 1] = { name = name, args = args, scene = scene }
  call(self.stack[#self.stack], "enter", args)
  return true
end

--- Exit every scene, top first.
function Scenes:clear()
  for index = #self.stack, 1, -1 do call(self.stack[index], "exit") end
  self.stack = {}
  return self
end

--- The scene on top of the stack: name, scene. nil when the stack is empty.
function Scenes:top()
  local entry = self.stack[#self.stack]
  return entry and entry.name or nil, entry and entry.scene or nil
end

--- How many scenes are on the stack.
function Scenes:depth() return #self.stack end

--- The stack as names, bottom first: what an agent reads to know where the program is.
function Scenes:names()
  local out = {}
  for index, entry in ipairs(self.stack) do out[index] = entry.name end
  return out
end

--- Update the top scene, and the ones under it for as long as each says `update_below`.
function Scenes:update(dt)
  local first = #self.stack
  while first > 1 and self.stack[first].scene.update_below do first = first - 1 end
  for index = first, #self.stack do
    local entry = self.stack[index]
    if entry then call(entry, "update", dt) end
  end
  return self
end

--- Draw from the lowest visible scene up: everything above the topmost opaque scene.
function Scenes:draw(...)
  local first = #self.stack
  while first > 1 and self.stack[first].scene.transparent do first = first - 1 end
  for index = first, #self.stack do call(self.stack[index], "draw", ...) end
  return self
end

--- Call a method on the top scene only (input, resize, a command). Returns what it
--- returned, or nil when the scene has no such method.
function Scenes:send(method, ...)
  return call(self.stack[#self.stack], method, ...)
end

--- Rebuild every scene on the stack from its (possibly re-registered) factory, carrying
--- state across through `snapshot`/`restore`. Call it from the reload `rebuild` step.
--- A scene without `snapshot` is entered again with the arguments it was pushed with.
function Scenes:reload()
  for _, entry in ipairs(self.stack) do
    local data = call(entry, "snapshot")
    local scene, why = build(self, entry.name)
    if not scene then return false, why end
    entry.scene = scene
    if data ~= nil and scene.restore then
      scene:restore(data)
    else
      call(entry, "enter", entry.args)
    end
  end
  return true
end

return Scenes
