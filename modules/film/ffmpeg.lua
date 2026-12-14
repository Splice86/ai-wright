-- film.ffmpeg: the ffmpeg command lines the film pieces run, as argument lists. Pure.
--
-- Sounds are { file, from (s into the file), length, at (s into the video), fade (false: start and stop as cut) }.
local Ffmpeg = {}

--- One shell word.
function Ffmpeg.quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

function Ffmpeg.shell(argv)
  local out = {}
  for i, word in ipairs(argv) do out[i] = Ffmpeg.quote(word) end
  return table.concat(out, " ")
end

--- Raw RGBA frames on stdin to a video file. o: path, width, height, fps, codec ("libx264"), preset, quality.
function Ffmpeg.encode(o)
  local codec = o.codec or "libx264"
  local argv = { "ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba",
    "-s", o.width .. "x" .. o.height, "-r", tostring(o.fps), "-i", "-", "-c:v", codec,
    "-preset", o.preset or (codec == "libx264" and "medium" or "p5"),
    codec == "libx264" and "-crf" or "-cq", tostring(o.quality or 18), "-pix_fmt", "yuv420p", "-movflags", "+faststart", o.path }
  return argv
end

--- The filter graph mixing sounds given as inputs 1..n into [out].
function Ffmpeg.mix_filter(sounds)
  local parts, names = {}, {}
  for i, sound in ipairs(sounds) do
    local fade = ""
    if sound.fade ~= false then
      fade = ("afade=t=in:d=0.2,afade=t=out:st=%.3f:d=0.3,"):format(math.max(0, sound.length - 0.3))
    end
    parts[i] = ("[%d:a]%sadelay=%d:all=1[a%d]"):format(i, fade, math.floor(sound.at * 1000 + 0.5), i)
    names[i] = "[a" .. i .. "]"
  end
  -- the limiter keeps the sum from clipping; level=false leaves quiet mixes quiet
  parts[#parts + 1] = table.concat(names) .. ("amix=inputs=%d:normalize=0,alimiter=limit=0.95:level=false,apad[out]"):format(#sounds)
  return table.concat(parts, ";")
end

--- Put sounds under a finished picture.
function Ffmpeg.mix(video, sounds, duration, path)
  local argv = { "ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", video }
  for _, sound in ipairs(sounds) do
    for _, word in ipairs({ "-ss", ("%.3f"):format(sound.from or 0), "-t", ("%.3f"):format(sound.length), "-i", sound.file }) do
      argv[#argv + 1] = word
    end
  end
  for _, word in ipairs({ "-filter_complex", Ffmpeg.mix_filter(sounds), "-map", "0:v", "-map", "[out]", "-c:v", "copy",
    "-c:a", "aac", "-b:a", "192k", "-t", ("%.3f"):format(duration), "-movflags", "+faststart", path }) do
    argv[#argv + 1] = word
  end
  return argv
end

--- The frames of part of a clip as numbered JPEGs, shrunk to fit if larger, never enlarged.
function Ffmpeg.frames(file, from, length, fps, max_width, max_height, pattern)
  return { "ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-ss", ("%.3f"):format(from), "-t", ("%.3f"):format(length),
    "-i", file, "-vf", ("fps=%d,scale='min(%d,iw)':'min(%d,ih)':force_original_aspect_ratio=decrease"):format(fps, max_width, max_height),
    "-q:v", "2", pattern }
end

return Ffmpeg
