-- recorder.format and recorder.rollup: the file format and the bucket arithmetic. No files.
local Format = require("modules.recorder.format")
local Rollup = require("modules.recorder.rollup")

return function(t)
  t.test("a header names the resolution and is refused when torn or foreign", function()
    local h = Format.header(60)
    t.eq(#h, Format.HEADER)
    t.eq(Format.read_header(h), 60)
    t.eq(Format.read_header(Format.header(Format.RAW)), Format.RAW)
    local res, why = Format.read_header(h:sub(1, 10))
    t.eq(res, nil); t.contains(why, "torn")
    t.eq(Format.read_header(("x"):rep(16)), nil, "a foreign file")
  end)

  t.test("records_in counts whole records and the torn tail", function()
    local n, torn = Format.records_in(16 + 16 * 3 + 5, Format.RAW)
    t.eq(n, 3); t.eq(torn, 5)
    n, torn = Format.records_in(16 + 40 * 2, 60)
    t.eq(n, 2); t.eq(torn, 0)
    t.eq((Format.records_in(7, Format.RAW)), 0, "a torn header holds nothing")
  end)

  t.test("raw records pack and decode exactly, across chunk boundaries", function()
    local ts, vs = {}, {}
    for i = 1, 300 do ts[i], vs[i] = 1700000000 + i * 0.1, math.sin(i) * 1e-3 + 0.1 end
    local bytes = Format.pack_raw(ts, vs)
    t.eq(#bytes, 300 * Format.RAW_SIZE)
    local out = Format.decode(love.data.newByteData(bytes), 300, Format.RAW)
    t.eq(#out.t, 300)
    for i = 1, 300 do
      if out.t[i] ~= ts[i] or out.v[i] ~= vs[i] then t.ok(false, "record " .. i .. " differs") end
    end
    local seen = 0
    Format.each(bytes, 1, 300, 2, function(time, v) seen = seen + 1; if time ~= ts[seen] or v ~= vs[seen] then t.ok(false, "each " .. seen) end end)
    t.eq(seen, 300)
    t.eq(Format.pack_raw(ts, vs, 3, 4), bytes:sub(33, 64), "a sub-range packs those records")
  end)

  t.test("rollup records decode to min, max, mean and sample counts", function()
    local r = { t = { 0, 60 }, min = { 1, 5 }, max = { 3, 9 }, sum = { 6, 14 }, count = { 3, 2 } }
    local bytes = Format.pack_rollup(r)
    t.eq(#bytes, 2 * Format.ROLLUP_SIZE)
    local out = Format.decode(love.data.newByteData(bytes), 2, 60)
    t.eq(out.t[2], 60); t.eq(out.min[2], 5); t.eq(out.max[2], 9)
    t.eq(out.mean[1], 2); t.eq(out.mean[2], 7); t.eq(out.samples[1], 3)
    t.eq(#Format.decode(nil, 0, 60).t, 0, "nothing decodes to empty arrays")
  end)

  t.test("segments and buckets start at multiples of their width, negative times too", function()
    t.eq(Format.segment(1700000123, 86400), 1699920000)
    t.eq(Format.segment(86400, 86400), 86400)
    t.eq(Format.segment(-1, 3600), -3600)
    t.eq(Format.file_name(1699920000, Format.RAW), "1699920000.raw")
    t.eq(Format.file_name(-3600, 60), "-3600.r60")
  end)

  t.test("series names become distinct, safe folder names", function()
    t.eq(Format.safe_name("room1"), "room1", "a safe name is kept as it is")
    local seen = {}
    for _, name in ipairs({ "Room1", "room1", "a/b", "a_b", "../../etc", "", "温度", ("x"):rep(200), "a b", "a:b" }) do
      local safe = Format.safe_name(name)
      t.ok(safe:match("^[%w%-_]+$") ~= nil, "only safe characters: " .. safe)
      t.ok(#safe <= 57, "short: " .. safe)
      t.eq(safe, safe:lower(), "lower case, for case-insensitive disks")
      t.eq(seen[safe], nil, "distinct: " .. name)
      seen[safe] = true
    end
    t.eq(Format.safe_name("a/b"), Format.safe_name("a/b"), "stable")
  end)

  t.test("a rollup closes a bucket when a later one starts", function()
    local r = Rollup.new(60)
    for _, s in ipairs({ { 0, 5 }, { 30, 1 }, { 59.9, 9 }, { 60, 2 }, { 200, 4 } }) do Rollup.add(r, s[1], s[2]) end
    local c = Rollup.take(r)
    t.eq(#c.t, 2)
    t.eq(c.t[1], 0); t.eq(c.min[1], 1); t.eq(c.max[1], 9); t.eq(c.sum[1], 15); t.eq(c.count[1], 3)
    t.eq(c.t[2], 60); t.eq(c.count[2], 1)
    local open = Rollup.open(r)
    t.eq(open.t, 180); t.eq(open.sum, 4)
    t.eq(#Rollup.take(r).t, 0, "take clears")
    Rollup.add(r, 250, 1)
    Rollup.restore(r, c)
    local again = Rollup.take(r)
    t.eq(#again.t, 3, "restored buckets come before the ones closed since")
    t.eq(again.t[3], 180)
  end)

  t.test("a rollup seeded with a bucket still filling continues it", function()
    local r = Rollup.new(60, { t = 60, min = 2, max = 4, sum = 6, count = 2 })
    Rollup.add(r, 70, 10)
    local open = Rollup.open(r)
    t.eq(open.max, 10); t.eq(open.count, 3); t.eq(open.sum, 16)
  end)
end
