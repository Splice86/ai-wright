-- What each browsed mDNS / DNS-SD service tells about a device. Data only.
--
--   url      the key in device.urls, and `scheme` the URL's scheme (no URL when absent)
--   path     the TXT key holding the URL path, when the service has one
--   base     a TXT key holding a whole URL (preferred over host:port when present)
--   name     a TXT key holding the device's display name
--   model    a TXT key holding the model
return {
  ["_http._tcp"] = { url = "http", scheme = "http", path = "path" },
  ["_rtsp._tcp"] = { url = "rtsp", scheme = "rtsp", path = "path" },
  ["_hap._tcp"] = { model = "md" },
  ["_home-assistant._tcp"] = { url = "home_assistant", scheme = "http", base = "base_url" },
  ["_mqtt._tcp"] = { url = "mqtt", scheme = "mqtt" },
  ["_googlecast._tcp"] = { name = "fn", model = "md" },
}
