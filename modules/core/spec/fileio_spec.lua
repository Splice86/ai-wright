local fileio = require("modules.core.fileio")
local helpers = require("modules.core.spec.helpers")

return function(t)
  local function clean(path)
    os.remove(path)
    os.remove(path .. ".tmp")
    os.remove(path .. ".claim")
  end

  t.test("write_atomic replaces a file and leaves no temporary behind", function()
    local path = helpers.tmp_path("atomic")
    clean(path)
    t.eq(fileio.write_atomic(path, "one"), true)
    t.eq(fileio.write_atomic(path, "two"), true, "replacing an existing file works")
    t.eq(fileio.read_all(path), "two")
    t.eq(fileio.read_all(path .. ".tmp"), nil, "the temporary is gone")
    clean(path)
  end)

  -- Two concurrent writers of one file (two worker threads saving the slot index) must not
  -- write into the same temporary.
  t.test("write_atomic gives each write its own temporary and leaves none behind", function()
    local path = helpers.tmp_path("atomic-unique")
    clean(path)
    local saved_open, names = io.open, {}
    io.open = function(name, mode, ...)
      if mode == "wb" then names[#names + 1] = name end
      return saved_open(name, mode, ...)
    end
    local first, second = fileio.write_atomic(path, "a"), fileio.write_atomic(path, "b")
    io.open = saved_open
    t.eq(first, true); t.eq(second, true)
    t.eq(#names, 2)
    t.ok(names[1] ~= names[2], "two writes, two temporaries: " .. tostring(names[1]))
    t.ok(names[1] ~= path .. ".tmp", "not the fixed shared name")
    for _, name in ipairs(names) do t.eq(fileio.read_all(name), nil, "the temporary is gone") end
    t.eq(fileio.read_all(path), "b")
    clean(path)
  end)

  -- On POSIX a failed rename must not fall through to `os.remove(path)`, which removes an empty
  -- directory, and then rename over it.
  t.test("on POSIX a rename that fails is reported, and the target is not removed", function()
    if package.config:sub(1, 1) == "\\" then t.skip("POSIX only") end
    local path = helpers.tmp_path("atomic-dir-target")
    os.remove(path)
    t.ok(fileio.ensure_dir(path))
    t.eq(fileio.write_atomic(path, "x"), false, "a directory is in the way")
    t.eq(fileio.writable_dir(path), true, "and it is still there")
    os.remove(path)
  end)

  t.test("write_atomic reports a path it cannot write", function()
    t.eq(fileio.write_atomic(helpers.tmp_path("no-such-dir") .. "/x/y", "z"), false)
  end)

  -- Removing the target and then renaming would let a reader in between find no file at all.
  -- The target must never be removed to make way for the new one.
  t.test("write_atomic never removes the file it replaces", function()
    t.eq(fileio.atomic, true, "this platform should get a real atomic replace")
    local path = helpers.tmp_path("atomic-no-gap")
    clean(path)
    t.eq(fileio.write_atomic(path, "old"), true)
    local saved_remove = os.remove
    local removed_target = false
    os.remove = function(name, ...)
      if name == path then removed_target = true end
      return saved_remove(name, ...)
    end
    local ok = fileio.write_atomic(path, "new")
    os.remove = saved_remove
    t.eq(ok, true)
    t.eq(removed_target, false, "a reader between remove and rename would find nothing")
    t.eq(fileio.read_all(path), "new")
    clean(path)
  end)

  -- On Windows a scanner or indexer can hold the target open for a moment right after a write, and an
  -- unretried MoveFileExW then fails with access denied. Back-to-back replaces of one file must all land.
  t.test("write_atomic survives back-to-back replaces of one file", function()
    local path = helpers.tmp_path("atomic-stress")
    clean(path)
    t.eq(fileio.write_atomic(path, "0"), true)
    local failed = 0
    for n = 1, 400 do
      if not fileio.write_atomic(path, tostring(n)) then failed = failed + 1 end
    end
    t.eq(failed, 0, "replaces that failed")
    t.eq(fileio.read_all(path), "400")
    clean(path)
  end)

  t.test("write_atomic replaces a path with non-ASCII characters", function()
    local path = helpers.tmp_path("atomic-\u{e9}t\u{e9}")
    clean(path)
    t.eq(fileio.write_atomic(path, "one"), true)
    t.eq(fileio.write_atomic(path, "two"), true)
    t.eq(fileio.read_all(path), "two")
    clean(path)
  end)

  t.test("take_lines returns each queued line once and leaves nothing", function()
    local path = helpers.tmp_path("queue")
    clean(path)
    t.eq(#fileio.take_lines(path), 0, "no file is an empty queue")
    t.ok(fileio.append_line(path, "a"))
    t.ok(fileio.append_line(path, "b"))
    local lines = fileio.take_lines(path)
    t.eq(#lines, 2)
    t.eq(lines[1], "a")
    t.eq(lines[2], "b")
    t.eq(#fileio.take_lines(path), 0, "taken lines are not delivered again")
    t.eq(fileio.read_all(path), nil, "the queue file is gone")
    t.eq(fileio.read_all(path .. ".claim"), nil, "so is the claim")
    clean(path)
  end)

  t.test("a line appended after a take is kept for the next one", function()
    -- Read-then-remove would lose this line: it is appended between the two.
    local path = helpers.tmp_path("race")
    clean(path)
    fileio.append_line(path, "first")
    local lines = fileio.take_lines(path)
    t.eq(#lines, 1)
    fileio.append_line(path, "second")
    local next_lines = fileio.take_lines(path)
    t.eq(#next_lines, 1)
    t.eq(next_lines[1], "second")
    clean(path)
  end)

  t.test("a claim left by a reader that died is delivered, not lost", function()
    local path = helpers.tmp_path("orphan")
    clean(path)
    local handle = io.open(path .. ".claim", "wb")
    handle:write("orphaned\n")
    handle:close()
    fileio.append_line(path, "fresh")
    local lines = fileio.take_lines(path)
    t.eq(#lines, 2)
    t.eq(lines[1], "orphaned", "the older line first")
    t.eq(lines[2], "fresh")
    clean(path)
  end)

  t.test("has_content is true only for a non-empty file", function()
    local path = helpers.tmp_path("content")
    clean(path)
    t.eq(fileio.has_content(path), false)
    local handle = io.open(path, "wb")
    handle:close()
    t.eq(fileio.has_content(path), false, "an empty file is not a waiting request")
    fileio.append_line(path, "x")
    t.eq(fileio.has_content(path), true)
    t.eq(fileio.has_content(nil), false)
    clean(path)
  end)

  t.test("is_absolute names the paths that survive a change of directory", function()
    t.eq(fileio.is_absolute("/tmp/x.png"), true)
    t.eq(fileio.is_absolute("C:\\x\\y.png"), true)
    t.eq(fileio.is_absolute("C:/x/y.png"), true)
    t.eq(fileio.is_absolute("\\\\host\\share\\y.png"), true)
    t.eq(fileio.is_absolute("x.png"), false)
    t.eq(fileio.is_absolute("./x.png"), false)
    t.eq(fileio.is_absolute(""), false)
    t.eq(fileio.is_absolute(nil), false)
  end)
end
