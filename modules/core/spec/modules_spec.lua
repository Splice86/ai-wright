-- Every module in the tree loads, returns a value, and does so without a host.
-- This catches a syntax error or a require cycle at the same place a user would: on start.

return function(t)
  local MODULES = {
    "ai-wright", "rect", "utf8x", "text", "textedit", "textlayout", "input", "router", "focus",
    "state", "clipboard", "inspect", "keyboard", "gameinput", "touch", "actions", "keys", "geometry", "theme", "backend", "backend.love", "loop", "syntax", "widgets", "field",
    "events", "commands", "rng", "time", "ecs", "store", "persist", "manifest",
    "pool", "spatial", "dirty", "fsm", "double_buffer",
    "mathx", "tween", "grid", "heap", "pathfind", "collide", "camera", "anim", "content", "scenes",
    "fs", "assets", "audio", "jobs", "notify",
    "replay", "profile", "reactions", "drawlist", "i18n", "settings", "steer", "behavior", "gen", "tilemap", "lockstep",
    "net", "render", "batch", "imagediff", "saves", "physics", "settings_view",
    "list", "tree", "menu", "dialog", "select", "spinner", "scroll", "tooltip", "feed", "transition", "cache", "image",
    "icons", "json", "dragdrop", "automation", "audit", "drive", "filedialog", "datepicker",
    "colorpicker", "rich", "tabbar", "bidi", "shaping", "bidilayout", "dock", "propertygrid", "desktop", "a11y", "gio", "procwindow", "windows",
    "fileio", "remote", "host", "view", "session", "crash", "log", "shots",
    "dev", "dev.bridge", "dev.capture", "dev.context", "dev.ledger", "dev.overlay",
    "dev.protocol", "dev.reload", "dev.testing", "dev.testkit", "dev.testrun", "dev.watchdog", "guard",
  }

  t.test("every module loads headlessly", function()
    for _, name in ipairs(MODULES) do
      local module_name = name == "ai-wright" and "modules.core" or ("modules.core." .. name)
      local ok, module = pcall(require, module_name)
      t.ok(ok, name .. ": " .. tostring(module))
      t.ok(module ~= nil, name .. " returned nil")
    end
  end)
end
