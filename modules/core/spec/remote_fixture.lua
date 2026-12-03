-- A child window and a parent bot joined by the a11y bridge's two files, in one process. Shared by
-- `remote_spec` and `drive_spec`. Not a spec itself: `run.lua` lists the specs by name.
--
-- The child is what a program's `Desktop` does each frame -- poll the bridge, then draw a menubar (with a submenu),
-- a button and a field. The only thing not real is that the child's frame is run by a `pump` instead of
-- by its own event loop, which is precisely the part a process boundary replaces.

local a11y = require("modules.core.a11y")
local automation = require("modules.core.automation")
local field = require("modules.core.field")
local helpers = require("modules.core.spec.helpers")
local list = require("modules.core.list")
local menu = require("modules.core.menu")
local rect = require("modules.core.rect")
local remote = require("modules.core.remote")
local widgets = require("modules.core.widgets")

local fixture = {}

--- Remove every file a prefix can leave behind.
function fixture.clean(prefix)
  for _, suffix in ipairs({ ".json", ".json.tmp", ".actions.jsonl", ".actions.jsonl.claim" }) do
    os.remove(prefix .. suffix)
  end
end

--- The child: a `helpers.screen` behind the bridge. Returns the screen and the bridge.
function fixture.make_child(prefix, program)
  local bridge
  local child = helpers.screen(function(ui, a)
    bridge.poll()
    menu.bar(ui, {
      id = "main", rect = rect.new(0, 0, 500, 30),
      items = {
        { label = "File", items = {
          { label = "New", action = function() a.ran = "new" end },
          { label = "Theme", items = {
            { label = "Dark", action = function() a.ran = "dark" end },
            { label = "Light", action = function() a.ran = "light" end },
          } },
          { label = "Quit", action = function() a.ran = "quit" end },
        } },
        { label = "Help", items = {
          { label = "About", action = function() a.ran = "about" end },
        } },
      },
    })
    if widgets.button(ui, { id = "go", rect = rect.new(0, 40, 100, 30), label = "Go" }) then
      a.count = a.count + 1
    end
    a.name = field.widget(ui, { id = "name", rect = rect.new(0, 80, 200, 30), value = a.name,
      label = "Name" })
    -- Below the fold of the original fixture: a multi-select list (a modifier click shows up in its
    -- selection) and a slider (a drag shows up in its value).
    a.picked = list.widget(ui, { id = "rows", rect = rect.new(0, 120, 200, 90), items = { "a", "b", "c" },
      row_height = 30, multi = true, selected = a.picked })
    a.level = widgets.slider(ui, { id = "level", rect = rect.new(0, 220, 200, 24), value = a.level })
  end, { program = program })
  bridge = a11y.install(child.ui, a11y.paths(prefix))
  return child, bridge
end

--- A running child, a parent bot, and a `Remote` joining them. `opts.deaf` makes the child never run a frame.
--- `pair.pump` and `pair.now` are what `drive.run` takes, for a plan that declares the same window.
function fixture.make_pair(name, opts)
  opts = opts or {}
  local prefix = helpers.tmp_path("remote-" .. name)
  fixture.clean(prefix)
  local program = { count = 0, name = "", picked = {}, level = 0 }
  local child, bridge = fixture.make_child(prefix, program)
  child:frame()
  local parent = helpers.screen(function() end)
  local bot = automation.new({ ui = parent.ui, build = function() end })
  local ticks = 0
  local pair = { program = program, child = child, bridge = bridge, bot = bot, prefix = prefix }
  -- A clock that moves with each wait, so a timeout is arithmetic rather than a real wait.
  pair.now = function() return ticks end
  pair.pump = function()
    ticks = ticks + 0.1
    if not opts.deaf then child:frame() end
  end
  pair.window = remote.new({ bot = bot, name = "child", prefix = prefix, timeout = opts.timeout,
    now = pair.now, pump = pair.pump })
  return pair
end

return fixture
