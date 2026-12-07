-- The command line, frame-size math, redaction and reading ffmpeg's messages. Pure: no process.
local Ffmpeg = require("modules.video.ffmpeg")

local function joined(argv) return table.concat(argv, " ") end

return function(t)
  t.test("an rtsp camera: tcp, low latency, a socket timeout, scaled rgba to stdout", function()
    local argv = Ffmpeg.args({ url = "rtsp://cam/stream1", width = 640, height = 360, fps = 15 })
    t.eq(argv[1], "ffmpeg")
    local line = joined(argv)
    t.contains(line, "-rtsp_transport tcp")
    t.contains(line, "-fflags nobuffer")
    t.contains(line, "-timeout 5000000")
    t.contains(line, "-i rtsp://cam/stream1 -an -sn -dn -vf fps=15,scale=640:360 -f rawvideo -pix_fmt rgba -")
    t.ok(not line:find("-re ", 1, true), "a live source is not paced")
  end)

  t.test("each kind of source gets its own input options", function()
    t.contains(joined(Ffmpeg.args({ url = "http://cam/video.mjpg", width = 4, height = 4 })), "-rw_timeout 5000000 -i http://cam/video.mjpg")
    t.contains(joined(Ffmpeg.args({ url = "/dev/video0", width = 4, height = 4 })), "-f v4l2 -i /dev/video0")
    t.contains(joined(Ffmpeg.args({ url = "clips/door.mp4", width = 4, height = 4 })), "-re -i clips/door.mp4")
    t.contains(joined(Ffmpeg.args({ url = "rtsp://c/x", transport = "udp", width = 4, height = 4 })), "-rtsp_transport udp")
    t.eq(Ffmpeg.kind("RTSP://c/x"), "rtsp"); t.eq(Ffmpeg.kind("https://c/x"), "http"); t.eq(Ffmpeg.kind("srt://c:1"), "other")
  end)

  t.test("raw input arguments are used verbatim, and the rest still follows", function()
    local argv = Ffmpeg.args({ input = { "-f", "lavfi", "-i", "testsrc=size=160x120:rate=15" }, width = 80, height = 60 })
    t.contains(joined(argv), "-loglevel info -f lavfi -i testsrc=size=160x120:rate=15 -an -sn -dn -vf scale=80:60 -f rawvideo")
    t.contains(joined(Ffmpeg.args({ input = { "-i", "x" }, width = 2, height = 2, frame_limit = 1 })), "-frames:v 1 -f rawvideo")
    t.eq(Ffmpeg.args({ url = "x", width = 2, height = 2, ffmpeg = "/opt/ffmpeg/bin/ffmpeg" })[1], "/opt/ffmpeg/bin/ffmpeg")
  end)

  t.test("frame size is width x height x 4, and bad sizes are refused", function()
    t.eq(Ffmpeg.frame_bytes(640, 360), 921600)
    t.eq(Ffmpeg.frame_bytes(1, 1), 4)
    t.eq(Ffmpeg.frame_bytes(0, 10), nil)
    t.eq(Ffmpeg.frame_bytes(10.5, 10), nil)
    t.eq(Ffmpeg.frame_bytes(9000, 10), nil)
    t.eq(Ffmpeg.check({ url = "x", width = 4, height = 4 }), true)
    t.contains(select(2, Ffmpeg.check({ width = 4, height = 4 })), "url")
    t.contains(select(2, Ffmpeg.check({ url = "x", width = 4, height = 4, fps = 0 })), "fps")
    t.contains(select(2, Ffmpeg.check({ url = "x", width = 4 })), "width and height")
  end)

  t.test("credentials are hidden in URLs, query strings and ffmpeg's messages", function()
    t.eq(Ffmpeg.redact("rtsp://admin:s3cret@192.168.1.64:554/Streaming/Channels/101"),
      "rtsp://***@192.168.1.64:554/Streaming/Channels/101")
    t.eq(Ffmpeg.redact("rtsp://admin:p@ss@cam/x"), "rtsp://***@cam/x", "an @ in the password")
    t.eq(Ffmpeg.redact("rtsp://cam/x"), "rtsp://cam/x")
    t.eq(Ffmpeg.redact("http://cam/cgi-bin/api.cgi?cmd=Snap&channel=0&user=admin&password=hunter2"),
      "http://cam/cgi-bin/api.cgi?cmd=Snap&channel=0&user=admin&password=***")
    t.eq(Ffmpeg.redact("http://cam/s?token=abc&x=1"), "http://cam/s?token=***&x=1")
    t.eq(Ffmpeg.redact("[rtsp @ 0x55] method DESCRIBE failed: 401 Unauthorized rtsp://u:pw@10.0.0.2/a"),
      "[rtsp @ 0x55] method DESCRIBE failed: 401 Unauthorized rtsp://***@10.0.0.2/a")
    local line = Ffmpeg.describe(Ffmpeg.args({ url = "rtsp://u:pw@cam/x", width = 2, height = 2 }))
    t.ok(not line:find("pw", 1, true), "the described command line has no password")
  end)

  t.test("the shell command prints the pid, then becomes ffmpeg, stderr to a private file", function()
    local cmd = Ffmpeg.command({ "ffmpeg", "-i", "it's" }, "/tmp/log")
    t.eq(cmd, "umask 077; exec 2>>'/tmp/log'; echo $$; exec 'ffmpeg' '-i' 'it'\\''s'")
  end)

  t.test("stderr goes to a new file in a fresh private directory, removed with it", function()
    if package.config:sub(1, 1) == "\\" or not io.popen then return t.skip("POSIX only") end
    local Process = require("modules.video.process")
    local proc = assert(Process.spawn({ "sh", "-c", "echo 'rtsp://u:secret@cam' >&2; exec sleep 5" }, { name = "sleep" }))
    local dir = proc.log_path:match("^(.*)/[^/]+$")
    t.ok(dir:match("/ai%-wright%-video%.%w+$"), "a mktemp -d directory: " .. proc.log_path)
    local pipe = io.popen("ls -ld '" .. dir .. "' | cut -c1-10")
    local mode = pipe:read("*l")
    pipe:close()
    t.eq(mode, "drwx------", "only this user can enter it")
    local deadline = os.time() + 3
    while not proc:log():find("secret", 1, true) and os.time() < deadline do end
    t.contains(proc:log(), "rtsp://u:secret@cam")
    proc:close()
    t.eq(io.open(proc.log_path, "rb"), nil, "the log is removed")
    t.eq(os.rename(dir, dir), nil, "and its directory")
  end)

  t.test("ffmpeg's messages become a short reason and a kind", function()
    local r = Ffmpeg.reason("[tcp @ 0x1] Connection to tcp://127.0.0.1:1?timeout=0 failed: Connection refused\nrtsp://127.0.0.1:1/x: Connection refused\n")
    t.eq(r.kind, "unreachable"); t.eq(r.reason, "connection refused")
    t.eq(Ffmpeg.reason("sh: 1: exec: ffmpeg: not found\n").kind, "missing")
    r = Ffmpeg.reason("[rtsp @ 0x5] method DESCRIBE failed: 401 Unauthorized\nrtsp://a:b@c/x: Server returned 401 Unauthorized (authorization failed)")
    t.eq(r.kind, "unauthorized")
    r = Ffmpeg.reason("clips/x.mp4: No such file or directory\n")
    t.eq(r.kind, "unreachable"); t.eq(r.reason, "clips/x.mp4: No such file or directory")
    r = Ffmpeg.reason("[foo @ 0x1] Something failed badly for rtsp://u:p@h/x\n")
    t.eq(r.kind, "error"); t.eq(r.reason, "Something failed badly for rtsp://***@h/x")
    t.eq(Ffmpeg.reason("frame=  10\n").kind, "ended")
  end)

  t.test("the source's size, rate and codec are read from the stream description", function()
    local text = table.concat({
      "Input #0, rtsp, from 'rtsp://***@cam/x':",
      "  Duration: N/A, start: 0.000000, bitrate: N/A",
      "  Stream #0:0: Video: h264 (Main), yuvj420p(pc, bt709, progressive), 1920x1080, 25 fps, 25 tbr, 90k tbn",
      "Output #0, rawvideo, to 'pipe:':",
      "  Stream #0:0: Video: rawvideo (RGBA / 0x41424752), rgba(pc, gbr/bt709/bt709, progressive), 640x360, q=2-31, 15 fps",
    }, "\n")
    local info = Ffmpeg.source_info(text)
    t.eq(info.width, 1920); t.eq(info.height, 1080); t.eq(info.fps, 25); t.eq(info.codec, "h264")
    t.eq(Ffmpeg.source_info("nothing yet"), nil)
  end)
end
