-- Url: put a user name and password into a URL for a consumer that only takes a URL
-- (an RTSP camera through ffmpeg, an MJPEG feed).
--
--   Url.with_credentials("rtsp://10.0.0.5:554/stream1", "viewer", "p@ss:w/rd%")
--   --> "rtsp://viewer:p%40ss%3Aw%2Frd%25@10.0.0.5:554/stream1"
--
-- The user name and password are percent-encoded (RFC 3986): every byte that is not
-- unreserved (A-Z a-z 0-9 - . _ ~) becomes %XX, so "@", ":", "/", "%", "#" and "?" in a
-- password cannot change where the URL points. `Url.encode` is the encoding alone.
--
-- Boundaries: pure Lua, no I/O. A URL with credentials in it is a secret: do not log it.
local Url = {}

--- Percent-encode every byte of `text` except the unreserved ones.
function Url.encode(text)
  return (tostring(text):gsub("[^%w%-%._~]", function(char) return string.format("%%%02X", char:byte()) end))
end

--- `url` with "user:password@" in front of its host. `password` may be nil (user only); both
--- nil returns `url` unchanged. Returns nil and why for a URL with no "scheme://", one that
--- already carries credentials, or a password with no user.
function Url.with_credentials(url, user, password)
  if type(url) ~= "string" then return nil, "not a URL" end
  local scheme, rest = url:match("^(%a[%w+.-]*://)(.*)$")
  if not scheme then return nil, "the URL has no scheme:// part" end
  local authority = rest:match("^[^/?#]*")
  if authority:find("@", 1, true) then return nil, "the URL already carries credentials" end
  if authority == "" then return nil, "the URL has no host" end
  if user == nil and password == nil then return url end
  if type(user) ~= "string" or user == "" then return nil, "a password needs a user name" end
  local userinfo = Url.encode(user)
  if password ~= nil then
    if type(password) ~= "string" then return nil, "the password is not a string" end
    userinfo = userinfo .. ":" .. Url.encode(password)
  end
  return scheme .. userinfo .. "@" .. rest
end

return Url
