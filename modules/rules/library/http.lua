-- HTTP actions: http.request, and speak (text to speech through an HTTP endpoint).
--
--   Http.install(registry, {
--     http = Http.new({ jobs = jobs }),     -- a modules.web.http, created by the program
--     headers_for = function(url) ... end,  -- headers to add (a token from modules/secrets); optional
--     speak = { url = "http://192.168.1.20:5002/api/tts", voice = "en", play = function(bytes, mime) ... end },
--     pump = true,                          -- call http:update() once a frame (false: the program does)
--   })
--
-- http.request inputs: url (required), method, headers, body (text), json (a table sent as
-- JSON; the reply is decoded), timeout. Output: { status, body, data, headers }. A reply that
-- is not 2xx fails the step (code http_<status>).
--
-- speak inputs: text (required), voice. It POSTs { text, voice } as JSON to speak.url and
-- hands the reply's bytes to speak.play (default: LÖVE's audio, when there is one). Without
-- `speak` the action is not offered. A token for either belongs in `headers_for`, never in
-- a flow: flows are data an agent and a person read.
--
-- Boundaries: an adapter over modules.web.http. Only the default `play` touches love.audio.
local Actions = require("modules.rules.actions")
local json = require("modules.core.json")

local Http = {}

local function default_play(bytes, mime)
  if not (love and love.audio and love.sound and love.filesystem) then return nil, "no audio here" end
  local ext = (mime or ""):match("mpeg") and "mp3" or (mime or ""):match("ogg") and "ogg" or "wav"
  local data = love.filesystem.newFileData(bytes, "speech." .. ext)
  local source = love.audio.newSource(data, "static")
  source:play()
  return true
end

--- Register http.request (and speak, when configured). Returns true, or false and why.
function Http.install(registry, opts)
  opts = opts or {}
  local http = opts.http
  if not http then
    local why = "no HTTP client (http = { http = Http.new({ jobs = jobs }) })"
    registry:unavailable("http.request", why)
    registry:unavailable("speak", why)
    return false, why
  end
  local live = 0
  local function pump() if live > 0 then http:update() end end
  local update = opts.pump ~= false and pump or nil

  local function send(request, on_done)
    local headers = {}
    for name, value in pairs(request.headers or {}) do headers[name] = value end
    if opts.headers_for then
      for name, value in pairs(opts.headers_for(request.url) or {}) do headers[name] = value end
    end
    request.headers = headers
    local handle = http:request(request)
    live = live + 1
    local h = Actions.handle({ request = handle })
    function h:poll()
      if not handle.done then return end
      live = live - 1
      on_done(self, handle)
    end
    function h:cancel()
      if not handle.done then http:cancel(handle); live = live - 1 end
    end
    h:poll()
    return h
  end

  registry:define("http.request", {
    description = "Make an HTTP request.", async = true, update = update,
    inputs = { url = { type = "string", required = true }, method = { type = "string", description = "default GET (POST with json)" },
      headers = { description = "a table of headers (no tokens here: see headers_for)" }, body = { type = "string" },
      json = { description = "a table sent as JSON; the reply is decoded" }, timeout = { type = "number" } },
    outputs = { status = "the HTTP status", body = "the reply's text", data = "the decoded JSON", headers = "lowercase names" },
    start = function(input)
      if type(input.url) ~= "string" or not input.url:match("^https?://") then return nil, "url is http:// or https://" end
      local request = { method = input.method, url = input.url, headers = input.headers, body = input.body,
        timeout = input.timeout, json = true }
      if input.json ~= nil then
        request.method = request.method or "POST"
        request.body = json.encode(input.json)
        request.headers = request.headers or {}
        request.headers["Content-Type"] = request.headers["Content-Type"] or "application/json"
      end
      return send(request, function(h, reply)
        if reply.ok then
          h:finish({ status = reply.status, body = reply.body, data = reply.data, headers = reply.headers })
        else
          h:fail(reply.code or "http", reply.error or ("status " .. tostring(reply.status)))
        end
      end)
    end,
  })

  local speak = opts.speak
  if speak and speak.url then
    local play = speak.play or default_play
    registry:define("speak", {
      description = "Say a text aloud (text to speech at " .. tostring(speak.url) .. ").", async = true, update = update,
      inputs = { text = { type = "string", required = true }, voice = { type = "string" } },
      outputs = { bytes = "the audio's size", mime = "its type" },
      start = function(input)
        if type(input.text) ~= "string" or input.text == "" then return nil, "text is what to say" end
        local body = json.encode({ text = input.text, voice = input.voice or speak.voice })
        return send({ method = "POST", url = speak.url, body = body, timeout = speak.timeout,
          headers = { ["Content-Type"] = "application/json" } }, function(h, reply)
          if not reply.ok then h:fail(reply.code or "http", reply.error or "no speech") return end
          local mime = reply.headers and reply.headers["content-type"] or "audio/wav"
          local ok, played, why = pcall(play, reply.body, mime)
          if not ok then h:fail("play", tostring(played)) return end
          if not played then h:fail("play", tostring(why or "could not play")) return end
          h:finish({ bytes = #(reply.body or ""), mime = mime })
        end)
      end,
    })
  else
    registry:unavailable("speak", "no speech endpoint configured (http = { speak = { url = ... } })")
  end
  return true
end

return Http
