-- Known RTSP stream URL shapes by camera maker. GUESSES: a camera's real stream URI comes
-- from ONVIF GetStreamUri (Media service), which needs the camera's user and password and is
-- not implemented here. These are the shapes the makers document for their own firmware;
-- an OEM rebrand, an NVR channel or a newer firmware can differ.
--
-- `match`: lowercase words looked for in what discovery learned (manufacturer, name, model,
-- the SSDP server header, ONVIF scopes). `{host}` is replaced by the device's address.
-- Credentials go in as rtsp://user:pass@host...; they are never part of a guess.
--
-- Data only: no functions, no require.
return {
  {
    vendor = "Reolink", match = { "reolink" },
    main = "rtsp://{host}:554/h264Preview_01_main", sub = "rtsp://{host}:554/h264Preview_01_sub",
    note = "4K / H.265 models may serve the main stream as h265Preview_01_main",
  },
  {
    vendor = "Hikvision", match = { "hikvision", "hik-connect", "hikconnect" },
    main = "rtsp://{host}:554/Streaming/Channels/101", sub = "rtsp://{host}:554/Streaming/Channels/102",
    note = "channel N on an NVR is N01 / N02",
  },
  {
    vendor = "Amcrest", match = { "amcrest" },
    main = "rtsp://{host}:554/cam/realmonitor?channel=1&subtype=0",
    sub = "rtsp://{host}:554/cam/realmonitor?channel=1&subtype=1",
    note = "Dahua firmware",
  },
  {
    vendor = "Dahua", match = { "dahua" },
    main = "rtsp://{host}:554/cam/realmonitor?channel=1&subtype=0",
    sub = "rtsp://{host}:554/cam/realmonitor?channel=1&subtype=1",
  },
}
