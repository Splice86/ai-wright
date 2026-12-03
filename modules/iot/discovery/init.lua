-- Discovery: list the devices on the LAN without anyone typing an address. IP cameras
-- (ONVIF, WS-Discovery), UPnP devices (SSDP: hubs, TVs, routers, many cameras) and
-- advertised services (mDNS / DNS-SD: Chromecast, HomeKit, Home Assistant, MQTT, web UIs).
--
--   local Discovery = require("modules.iot.discovery")
--   local scan = Discovery.scan({ jobs = jobs, timeout = 3 })      -- returns at once
--
--   -- every frame
--   scan:update()
--   for _, device in ipairs(scan.devices) do ... end               -- grows as answers arrive
--   if scan.done then ... end                                       -- scan.error when it failed
--
--   scan:cancel()                                                   -- the screen closed
--
-- A device is plain data, one per IP (see `devices.lua`):
--   { ip, name?, manufacturer?, model?, kinds = { "mdns:_http._tcp", "onvif", "upnp" },
--     urls = { onvif?, description?, web?, http?, rtsp?, mqtt?, home_assistant? },
--     rtsp_guess? = { guess = true, vendor, main, sub, note? }, onvif?, upnp?, mdns? }
--
-- The multicasts are sent and heard on a worker thread (`scan.lua`); the UPnP description
-- XML behind each LOCATION is fetched with `modules.web.http` when `modules/web` is present
-- (opts.describe = false skips it), so `scan.done` waits for those too.
--
-- For tools and tests only, never during play: `Discovery.scan_blocking(opts)` returns the
-- devices and the handle once the scan is over (opts.jobs optional: inline by default).
--
-- Boundaries: main-thread glue. It merges and fetches; it decides nothing about devices.
local Devices = require("modules.iot.discovery.devices")
local Ssdp = require("modules.iot.discovery.ssdp")

local Discovery = {}

local PIECES = {
  Dns = "modules.iot.discovery.dns", Xml = "modules.iot.discovery.xml", Wsd = "modules.iot.discovery.wsd",
  Ssdp = "modules.iot.discovery.ssdp", Mdns = "modules.iot.discovery.mdns",
  Devices = "modules.iot.discovery.devices", Scan = "modules.iot.discovery.scan",
  Cameras = "modules.iot.discovery.cameras", Services = "modules.iot.discovery.services",
}

local Handle = {}
Handle.__index = Handle

local MAX_DESCRIPTIONS = 64

local function describe(self, location, ip)
  if not self.http or self.described[location] or not location:match("^http://") then return end
  if self.description_count >= MAX_DESCRIPTIONS then return end
  self.described[location] = true
  self.description_count = self.description_count + 1
  self.fetches[#self.fetches + 1] = { ip = ip, location = location,
    handle = self.http:get(location, { timeout = self.describe_timeout }) }
end

--- Take one observation from the worker (the job's on_progress).
function Handle:observe(obs)
  if self.set:add(obs) then self.changed = true end
  -- Fetched from `update`, not here: an inline scan must not wait on HTTP mid-listen.
  if obs.protocol == "upnp" and obs.location then self.to_describe[#self.to_describe + 1] = obs end
end

local function refresh(self)
  if self.changed then
    self.devices = self.set:list()
    self.version = self.version + 1
    self.changed = false
  end
end

--- Collect what has arrived. Call once per frame. Returns true when the device list changed.
function Handle:update()
  if self.done then return false end
  local before = self.version
  local queued = self.to_describe
  self.to_describe = {}
  for _, obs in ipairs(queued) do describe(self, obs.location, obs.ip) end
  if self.http then self.http:update() elseif self.jobs then self.jobs:update() end
  if self.http and self.jobs and self.http.jobs ~= self.jobs then self.jobs:update() end
  local still = {}
  for _, f in ipairs(self.fetches) do
    local h = f.handle
    if h.done then
      -- A device's description must not be able to raise on the main thread.
      local read, about = false, nil
      if h.ok then read, about = pcall(Ssdp.description, h.body, f.location) end
      if read then
        about.protocol, about.ip, about.location = "upnp_description", f.ip, f.location
        if self.set:add(about) then self.changed = true end
      elseif h.ok then
        self.failed_descriptions[#self.failed_descriptions + 1] = { location = f.location,
          error = "unreadable description: " .. tostring(about) }
      else
        self.failed_descriptions[#self.failed_descriptions + 1] = { location = f.location, error = h.error }
      end
    else
      still[#still + 1] = f
    end
  end
  self.fetches = still
  local job = self.job
  if job and job.done and not self.summary then
    if job.ok then self.summary = job.result or {} else self.summary = {}; self.error = job.error end
  end
  refresh(self)
  if self.summary and #self.fetches == 0 and #self.to_describe == 0 then
    self.done = true
    self.seconds = self.clock() - self.started
  end
  return self.version ~= before
end

--- Stop: the scan job and any description fetches. The devices found so far stay.
function Handle:cancel()
  if self.done then return false end
  if self.job and self.jobs then self.jobs:cancel(self.job) end
  for _, f in ipairs(self.fetches) do self.http:cancel(f.handle) end
  self.fetches = {}
  refresh(self)
  self.done, self.error = true, self.error or "cancelled"
  return true
end

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime end
  return os.clock
end

--- Start a scan. opts: jobs (a `modules.core.jobs`, required), timeout (seconds to listen,
--- default 3), protocols ({ "onvif", "upnp", "mdns" } by default), services (mDNS types),
--- describe (fetch UPnP descriptions, default true when modules/web is present), http (a
--- `modules.web.http` to fetch with; default one on `jobs`), describe_timeout (seconds,
--- default 3), and `targets`, `st`, `mx`, `listen_mdns`, `resend` for the worker (scan.lua).
--- Returns the handle: devices, version, done, error, summary, seconds; or nil and why.
function Discovery.scan(opts)
  opts = opts or {}
  if not opts.jobs then return nil, "Discovery.scan needs jobs (a modules.core.jobs)" end
  local clock = opts.clock or default_clock()
  local self = setmetatable({
    jobs = opts.jobs, devices = {}, version = 0, done = false, set = Devices.new(),
    fetches = {}, to_describe = {}, described = {}, description_count = 0, failed_descriptions = {},
    describe_timeout = opts.describe_timeout or 3, clock = clock, started = clock(), changed = false,
  }, Handle)
  if opts.describe ~= false then
    self.http = opts.http
    if not self.http then
      local ok, Http = pcall(require, "modules.web.http")
      if ok then self.http = Http.new({ jobs = opts.jobs, timeout = self.describe_timeout }) end
    end
  end
  local timeout = opts.timeout or 3
  local args = { timeout = timeout, protocols = opts.protocols, services = opts.services, targets = opts.targets,
    st = opts.st, mx = opts.mx, listen_mdns = opts.listen_mdns, resend = opts.resend, seed = opts.seed }
  self.job = opts.jobs:run("modules.iot.discovery.scan", "run", args, {
    timeout = timeout + 5, on_progress = function(obs) self:observe(obs) end,
  })
  return self
end

local function sleep(seconds)
  if love and love.timer and love.timer.sleep then return love.timer.sleep(seconds) end
  local ok, socket = pcall(require, "socket")
  if ok then socket.sleep(seconds) end
end

--- Scan and wait for the end. FOR TOOLS AND TESTS ONLY: it blocks for the whole timeout.
--- opts as `scan`; opts.jobs defaults to an inline `modules.core.jobs`. Returns the device
--- list and the finished handle, or nil and why.
function Discovery.scan_blocking(opts)
  opts = opts or {}
  local copy = {}
  for k, v in pairs(opts) do copy[k] = v end
  copy.jobs = copy.jobs or require("modules.core.jobs").new({ threads = false })
  local handle, why = Discovery.scan(copy)
  if not handle then return nil, why end
  local limit = (copy.timeout or 3) + (copy.describe_timeout or 3) + 10
  local clock = handle.clock
  local deadline = clock() + limit
  while not handle.done do
    handle:update()
    if handle.done then break end
    if clock() > deadline then handle:cancel(); break end
    sleep(0.005)
  end
  return handle.devices, handle
end

setmetatable(Discovery, { __index = function(self, name)
  local path = PIECES[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })

return Discovery
