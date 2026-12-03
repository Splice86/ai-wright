-- modules.web: talk to web services from a program, a tool or an editor. Optional, and a
-- sibling of `modules/core`, not part of it: a program that calls an HTTP API or follows a
-- WebSocket feed copies `modules/web` beside `core`; one that does not carries nothing.
-- `modules/llm` is built on it.
--
--   local Web = require("modules.web")
--   local http = Web.Http.new({ jobs = jobs })
--   local ws = Web.ws.Client.new({ jobs = jobs, url = "ws://192.168.1.10:8123/api/websocket" })
--
-- The pieces (see docs/WEB.md):
--   Http, Transport                                  HTTP requests on a worker thread
--   Update                                           "is there a newer version?" over Http
--   OAuth                                            OAuth 2 sign-in (PKCE loopback, device code) over Http
--   ws.Frame, ws.Handshake, ws.Session               pure Lua
--   ws.Link, ws.Client                               the host edge (socket, worker thread)
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state.
local Web = {}

local MODULES = {
  Http = "modules.web.http", Transport = "modules.web.transport", Update = "modules.web.update",
  OAuth = "modules.web.oauth",
}

local WS = {
  Frame = "modules.web.ws.frame", Handshake = "modules.web.ws.handshake", Session = "modules.web.ws.session",
  Link = "modules.web.ws.link", Client = "modules.web.ws.client",
}

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
local function lazy(paths)
  return { __index = function(self, name)
    local path = paths[name]
    if not path then return nil end
    local module = require(path)
    rawset(self, name, module)
    return module
  end }
end

Web.ws = setmetatable({}, lazy(WS))
setmetatable(Web, lazy(MODULES))

return Web
