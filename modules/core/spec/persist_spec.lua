local helpers = require("modules.core.spec.helpers")
local Persist = require("modules.core.persist")
local fileio = require("modules.core.fileio")

local function dir(name)
  local path = helpers.tmp_path(name)
  fileio.ensure_dir(path)
  return path
end

return function(t)
  t.test("write and read an envelope", function()
    local path = dir("persist-basic") .. "/save.json"
    t.eq(Persist.write(path, { root = { n = 4 } }, { version = 2 }), true)
    local data, info = Persist.read(path, { version = 2 })
    t.eq(data.root.n, 4)
    t.eq(info.version, 2)
    t.eq(Persist.exists(path), true)
  end)

  t.test("migrations and newer-version rejection", function()
    local path = dir("persist-migrate") .. "/save.json"
    Persist.write(path, { n = 1 }, { version = 1 })
    local data = Persist.read(path, {
      version = 2,
      migrations = { [1] = function(old) old.n = old.n + 10; return old end },
    })
    t.eq(data.n, 11)
    Persist.write(path, { n = 1 }, { version = 9 })
    local newer, why = Persist.read(path, { version = 2 })
    t.eq(newer, nil)
    t.contains(why, "newer")
  end)

  t.test("a corrupt primary falls back to the backup", function()
    local path = dir("persist-backup") .. "/save.json"
    Persist.write(path, { value = "good" }, { version = 1 })
    Persist.write(path, { value = "new" }, { version = 1 })
    local handle = assert(io.open(path, "wb")); handle:write("not json"); handle:close()
    local data = Persist.read(path, { version = 1 })
    t.eq(data.value, "good")
    t.eq(Persist.exists(path .. ".corrupt"), true)
  end)

  t.test("validation rejects bad data", function()
    local path = dir("persist-validate") .. "/save.json"
    Persist.write(path, { root = {} }, { version = 1 })
    local data, why = Persist.read(path, {
      version = 1, validate = function(d) return type(d.root) == "table" and d.root.n ~= nil, "no n" end,
    })
    t.eq(data, nil)
    t.contains(why, "no n")
  end)

  -- A primary from a newer build must not be copied to `.corrupt` with the older `.bak` silently
  -- loaded in its place: the player's latest program would look lost.
  t.test("a newer primary is refused; the backup is not loaded and nothing is marked corrupt", function()
    local path = dir("persist-newer") .. "/save.json"
    Persist.remove(path)
    Persist.write(path, { n = 1 }, { version = 2 })
    Persist.write(path, { n = 2 }, { version = 2 })              -- the first is now the .bak
    Persist.write(path, { n = 3 }, { version = 3 })              -- a newer build saved last
    local backup_before = fileio.read_all(path .. ".bak")
    local data, why = Persist.read(path, { version = 2 })
    t.eq(data, nil, "the older backup must not stand in for the newer save")
    t.contains(tostring(why), "newer save version 3")
    t.eq(fileio.read_all(path .. ".corrupt"), nil, "a newer save is not corrupt")
    t.eq(fileio.read_all(path .. ".bak"), backup_before, "the backup is untouched")
    Persist.remove(path)
  end)
end
