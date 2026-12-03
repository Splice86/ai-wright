-- Media: turn a file or the screen into an image part a model can look at.
--
--   local Media = require("modules.llm.media")
--   local part, why = Media.image_file("assets/images/map.png", fs)     -- fs: modules.core.fs
--   Media.capture(function(part) agent:send({ "What do you see?", part }) end)   -- the next frame
--
-- Reading and encoding a large image costs milliseconds: do it when the human asks a
-- question, not every frame, and send the smallest image that answers the question.
--
-- Boundaries: an adapter. This is the part of the message model that needs a host: a
-- filesystem, `love.data` for base64, and `love.graphics` for a screenshot. The parts it
-- returns are plain data (`modules.llm.message`).
local Message = require("modules.llm.message")

local Media = {}

local function base64(bytes)
  return love.data.encode("string", "base64", bytes)
end

--- An image part from bytes already in memory.
function Media.image_bytes(bytes, mime)
  if type(bytes) ~= "string" or bytes == "" then return nil, "no image bytes" end
  return Message.image(mime or "image/png", base64(bytes))
end

--- An image part from a file. `fs` is a `modules.core.fs` filesystem (default: LÖVE's).
--- Returns the part, or nil and why (not an image type, or unreadable).
function Media.image_file(path, fs)
  local mime = Message.mime_for(path)
  if not mime then return nil, "not an image type a model accepts: " .. tostring(path) end
  fs = fs or require("modules.core.fs").love()
  local bytes, why = fs.read(path)
  if not bytes then return nil, "cannot read " .. tostring(path) .. ": " .. tostring(why) end
  return Media.image_bytes(bytes, mime)
end

--- An image part from a `love.image` ImageData (a canvas readback, a screenshot).
function Media.image_data(image_data)
  local file_data = image_data:encode("png")
  return Media.image_bytes(file_data:getString(), "image/png")
end

--- Capture the next frame the player sees and hand it to `done(part)`. Main thread only:
--- it uses `love.graphics`. Returns false and why when there is no window.
function Media.capture(done)
  if not (love and love.graphics and love.graphics.captureScreenshot) then return false, "no window to capture" end
  love.graphics.captureScreenshot(function(image_data) done(Media.image_data(image_data)) end)
  return true
end

return Media
