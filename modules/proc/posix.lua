-- The Linux half of modules/proc: starting a program with posix_spawn, moving bytes through its three
-- standard streams with poll, and reaping it, all through LuaJIT's FFI to the C library. Nothing to
-- compile. `modules/proc` is the interface; nothing else should require this file.
--
-- How a child is set up:
--   * the arguments go to the program as a list: no shell reads them;
--   * it leads a process group of its own, so that it and everything it starts can be signalled at once;
--   * every signal is back at its default and none is blocked, whatever the host set;
--   * stdin is a socket, not a pipe: writing to a child that has stopped reading then returns an error
--     (MSG_NOSIGNAL) instead of raising SIGPIPE in this process;
--   * stdout and stderr are pipes; all our ends are close-on-exec and non-blocking, so a program
--     started at the same moment by another thread cannot hold them open;
--   * other descriptors of this process are closed in the child where the C library can do it
--     (glibc 2.34 or newer).
--
-- Every declaration has an `ai_proc_` name bound to the real symbol with `__asm__`, so it cannot
-- collide with another module's declaration of the same function in the same Lua state. The opaque C
-- types (posix_spawn attributes and file actions, sigset_t) are given buffers larger than any Linux C
-- library's, and are only ever handled through the library's own functions.
--
-- Boundaries: an adapter over the C library. Linux only, and only on the architectures listed in
-- ARCHES, whose kernels and C libraries share every constant below.
local ffi = require("ffi")
local bit = require("bit")

local posix = {}

local CDEF = [[
  typedef struct { int fd; short events; short revents; } ai_proc_pollfd;
  typedef struct { long sec; long nsec; } ai_proc_timespec;

  int ai_proc_pipe2(int *fds, int flags) __asm__("pipe2");
  int ai_proc_socketpair(int domain, int type, int protocol, int *fds) __asm__("socketpair");
  int ai_proc_fcntl(int fd, int command, ...) __asm__("fcntl");
  int ai_proc_close(int fd) __asm__("close");
  long ai_proc_read(int fd, void *buffer, size_t count) __asm__("read");
  long ai_proc_send(int fd, const void *buffer, size_t count, int flags) __asm__("send");
  int ai_proc_poll(ai_proc_pollfd *fds, unsigned long count, int timeout) __asm__("poll");
  int ai_proc_waitpid(int pid, int *status, int options) __asm__("waitpid");
  int ai_proc_kill(int pid, int signal) __asm__("kill");
  int ai_proc_clock_gettime(int clock, ai_proc_timespec *out) __asm__("clock_gettime");
  char *ai_proc_strerror(int number) __asm__("strerror");

  int ai_proc_actions_init(void *actions) __asm__("posix_spawn_file_actions_init");
  int ai_proc_actions_destroy(void *actions) __asm__("posix_spawn_file_actions_destroy");
  int ai_proc_actions_dup2(void *actions, int from, int to) __asm__("posix_spawn_file_actions_adddup2");
  int ai_proc_actions_chdir(void *actions, const char *path) __asm__("posix_spawn_file_actions_addchdir_np");
  int ai_proc_actions_closefrom(void *actions, int from) __asm__("posix_spawn_file_actions_addclosefrom_np");
  int ai_proc_attr_init(void *attr) __asm__("posix_spawnattr_init");
  int ai_proc_attr_destroy(void *attr) __asm__("posix_spawnattr_destroy");
  int ai_proc_attr_setflags(void *attr, short flags) __asm__("posix_spawnattr_setflags");
  int ai_proc_attr_setpgroup(void *attr, int group) __asm__("posix_spawnattr_setpgroup");
  int ai_proc_attr_setsigdefault(void *attr, const void *set) __asm__("posix_spawnattr_setsigdefault");
  int ai_proc_attr_setsigmask(void *attr, const void *set) __asm__("posix_spawnattr_setsigmask");
  int ai_proc_sigemptyset(void *set) __asm__("sigemptyset");
  int ai_proc_sigfillset(void *set) __asm__("sigfillset");
  int ai_proc_spawnp(int *pid, const char *file, const void *actions, const void *attr,
    const char *const *argv, const char *const *envp) __asm__("posix_spawnp");

  extern char **ai_proc_environ __asm__("environ");
]]

local O_NONBLOCK, O_CLOEXEC = 0x800, 0x80000
local F_SETFL, F_GETFL, F_DUPFD_CLOEXEC = 4, 3, 1030
local AF_UNIX, SOCK_STREAM, SOCK_CLOEXEC = 1, 1, 0x80000
local MSG_NOSIGNAL = 0x4000
local POLLIN, POLLOUT = 0x1, 0x4
local WNOHANG = 1
local EINTR, EAGAIN, ECHILD = 4, 11, 10
local SPAWN_SETPGROUP, SPAWN_SETSIGDEF, SPAWN_SETSIGMASK = 0x02, 0x04, 0x08
local CLOCK_MONOTONIC = 1

posix.SIGTERM, posix.SIGKILL, posix.SIGCONT = 15, 9, 18

-- Checked against the kernel's and glibc's headers for these; MIPS, SPARC, Alpha and PA-RISC use
-- other values for some of them.
local ARCHES = { x64 = true, x86 = true, arm = true, arm64 = true }

local C, loaded, failure

--- Declare the C functions, once. Returns true, or false and why this system cannot be used.
function posix.load()
  if loaded ~= nil then return loaded, failure end
  if ffi.os ~= "Linux" then
    loaded, failure = false, "modules/proc runs on Linux only, not on " .. ffi.os
    return loaded, failure
  end
  if not ARCHES[ffi.arch] then
    loaded, failure = false, "modules/proc has not been checked on " .. ffi.arch .. " Linux"
    return loaded, failure
  end
  local ok, why = pcall(function()
    ffi.cdef(CDEF)
    C = ffi.C
    assert(C.ai_proc_spawnp and C.ai_proc_pipe2)
  end)
  loaded, failure = ok, not ok and ("the C library lacks a function this needs: " .. tostring(why)) or nil
  return loaded, failure
end

local function describe(number)
  return ffi.string(C.ai_proc_strerror(number))
end

--- Whether the C library can close this process's other descriptors in a child.
function posix.closes_descriptors()
  return (pcall(function() return C.ai_proc_actions_closefrom end))
end

--- Milliseconds on a clock that never jumps.
function posix.now()
  local at = ffi.new("ai_proc_timespec[1]")
  C.ai_proc_clock_gettime(CLOCK_MONOTONIC, at)
  return tonumber(at[0].sec) * 1000 + tonumber(at[0].nsec) / 1e6
end

--- Close a descriptor.
function posix.close(fd)
  C.ai_proc_close(fd)
end

-- Move a descriptor above the three standard ones, which the child's are about to be copied onto.
local function above_standard(fd)
  if fd > 2 then return fd end
  local copy = C.ai_proc_fcntl(fd, F_DUPFD_CLOEXEC, ffi.cast("int", 3))
  C.ai_proc_close(fd)
  return copy
end

local function nonblocking(fd)
  local flags = C.ai_proc_fcntl(fd, F_GETFL)
  C.ai_proc_fcntl(fd, F_SETFL, ffi.cast("int", bit.bor(flags, O_NONBLOCK)))
end

-- A connected pair: { ours, theirs }. stdin gets a socket pair, the outputs get pipes.
local function pair(kind)
  local fds = ffi.new("int[2]")
  local result
  if kind == "stdin" then
    result = C.ai_proc_socketpair(AF_UNIX, bit.bor(SOCK_STREAM, SOCK_CLOEXEC), 0, fds)
  else
    result = C.ai_proc_pipe2(fds, O_CLOEXEC)
  end
  if result ~= 0 then return nil, describe(ffi.errno()) end
  local ours, theirs = fds[0], fds[1]
  if kind == "stdin" then ours, theirs = fds[1], fds[0] end
  ours, theirs = above_standard(ours), above_standard(theirs)
  if ours < 0 or theirs < 0 then
    if ours >= 0 then C.ai_proc_close(ours) end
    if theirs >= 0 then C.ai_proc_close(theirs) end
    return nil, "no descriptor to spare"
  end
  nonblocking(ours)
  return { ours, theirs }
end

-- A NULL-terminated array of C strings. The strings are anchored by `list`, which the caller keeps.
local function strings(list)
  local array = ffi.new("const char *[?]", #list + 1)
  for index, value in ipairs(list) do array[index - 1] = value end
  array[#list] = nil
  return array
end

--- The environment of this process, as a list of "NAME=value".
function posix.environment()
  local out = {}
  local entry = C.ai_proc_environ
  local index = 0
  while entry ~= nil and entry[index] ~= nil do
    out[#out + 1] = ffi.string(entry[index])
    index = index + 1
  end
  return out
end

--- Start `argv` (the program first, looked up on this process's PATH when it has no slash) with the
--- environment `env` (a list of "NAME=value") in directory `cwd` (optional). Returns
--- { pid, stdin, stdout, stderr } (our descriptors), or nil and why nothing was started.
function posix.spawn(argv, env, cwd)
  local open = {}
  local function fail(why)
    for _, fd in ipairs(open) do C.ai_proc_close(fd) end
    return nil, why
  end
  local ends = {}
  for _, name in ipairs({ "stdin", "stdout", "stderr" }) do
    local made, why = pair(name)
    if not made then return fail("could not make a " .. name .. " channel: " .. why) end
    ends[name] = made
    open[#open + 1], open[#open + 2] = made[1], made[2]
  end

  local actions, attr = ffi.new("uint64_t[128]"), ffi.new("uint64_t[128]")
  local defaults, mask = ffi.new("uint64_t[32]"), ffi.new("uint64_t[32]")
  C.ai_proc_actions_init(actions)
  C.ai_proc_attr_init(attr)
  local function release()
    C.ai_proc_actions_destroy(actions)
    C.ai_proc_attr_destroy(attr)
  end

  local problem
  local function check(result, what)
    if result ~= 0 and not problem then problem = what .. ": " .. describe(result) end
  end
  check(C.ai_proc_actions_dup2(actions, ends.stdin[2], 0), "stdin")
  check(C.ai_proc_actions_dup2(actions, ends.stdout[2], 1), "stdout")
  check(C.ai_proc_actions_dup2(actions, ends.stderr[2], 2), "stderr")
  if cwd then
    local ok, result = pcall(function() return C.ai_proc_actions_chdir(actions, cwd) end)
    if ok then check(result, "working directory") else problem = "this C library cannot set a working directory" end
  end
  -- Not in every C library; without it, descriptors that are not close-on-exec reach the child.
  pcall(function() check(C.ai_proc_actions_closefrom(actions, 3), "closing descriptors") end)

  C.ai_proc_sigfillset(defaults)
  C.ai_proc_sigemptyset(mask)
  check(C.ai_proc_attr_setsigdefault(attr, defaults), "signal defaults")
  check(C.ai_proc_attr_setsigmask(attr, mask), "signal mask")
  check(C.ai_proc_attr_setpgroup(attr, 0), "process group")
  check(C.ai_proc_attr_setflags(attr, bit.bor(SPAWN_SETPGROUP, SPAWN_SETSIGDEF, SPAWN_SETSIGMASK)), "flags")
  if problem then
    release()
    return fail(problem)
  end

  local pid = ffi.new("int[1]")
  local arguments, environment = strings(argv), strings(env)
  local result = C.ai_proc_spawnp(pid, argv[1], actions, attr, arguments, environment)
  release()
  if result ~= 0 then
    local where = cwd and (" (in " .. cwd .. ")") or ""
    return fail("could not start " .. argv[1] .. where .. ": " .. describe(result))
  end
  for _, made in pairs(ends) do C.ai_proc_close(made[2]) end
  return { pid = pid[0], stdin = ends.stdin[1], stdout = ends.stdout[1], stderr = ends.stderr[1] }
end

--- Wait up to `timeout_ms` for any of `watch` (a list of { fd, "read" | "write" }) to be ready.
--- Returns a set of ready descriptors (which includes closed and broken ones). With nothing to watch
--- it only sleeps.
function posix.wait(watch, timeout_ms)
  local count = #watch
  local fds = ffi.new("ai_proc_pollfd[?]", math.max(1, count))
  for index, item in ipairs(watch) do
    fds[index - 1].fd = item[1]
    fds[index - 1].events = item[2] == "write" and POLLOUT or POLLIN
  end
  local ready = {}
  local result = C.ai_proc_poll(fds, count, math.max(0, math.ceil(timeout_ms)))
  if result <= 0 then return ready end          -- nothing, or interrupted: the caller asks again
  for index = 0, count - 1 do
    if fds[index].revents ~= 0 then ready[fds[index].fd] = true end
  end
  return ready
end

local CHUNK = 65536
local buffer

--- What can be read from `fd` now: a string; "" when nothing is waiting; nil at end of file (or
--- on an error, after which there is nothing more to get).
function posix.read(fd)
  buffer = buffer or ffi.new("char[?]", CHUNK)
  local got = tonumber(C.ai_proc_read(fd, buffer, CHUNK))
  if got > 0 then return ffi.string(buffer, got) end
  if got < 0 then
    local number = ffi.errno()
    if number == EAGAIN or number == EINTR then return "" end
  end
  return nil
end

--- Write `data` from byte `offset` (0-based) to the child's stdin. Returns the number of bytes
--- taken (0 when it is full for now), or nil when the child will take no more.
function posix.send(fd, data, offset)
  local pointer = ffi.cast("const char *", data) + offset
  local sent = tonumber(C.ai_proc_send(fd, pointer, math.min(#data - offset, CHUNK), MSG_NOSIGNAL))
  if sent >= 0 then return sent end
  local number = ffi.errno()
  if number == EAGAIN or number == EINTR then return 0 end
  return nil
end

--- Ask whether `pid` has ended, without waiting: nil while it runs, else { code } or { signal }.
--- { lost = why } when it cannot be known (something else in the process reaped it).
function posix.reap(pid)
  local status = ffi.new("int[1]")
  local result = C.ai_proc_waitpid(pid, status, WNOHANG)
  if result == 0 then return nil end
  if result < 0 then
    local number = ffi.errno()
    if number == EINTR then return nil end
    return { lost = number == ECHILD and "the exit status was collected elsewhere" or describe(number) }
  end
  local value = status[0]
  if bit.band(value, 0x7f) == 0 then return { code = bit.band(bit.rshift(value, 8), 0xff) } end
  return { signal = bit.band(value, 0x7f) }
end

--- Signal every process in the group `pid` leads. True when there was one to signal.
function posix.signal_group(pid, signal)
  return C.ai_proc_kill(-pid, signal) == 0
end

-- Programs that were killed but had not ended when we stopped waiting for them. They are
-- collected by `sweep`, so none stays a zombie for longer than it must; until then their numbers
-- cannot be given to another process.
local orphans = {}

--- Leave `pid` (killed, not yet collected) to be collected later by `sweep`.
function posix.adopt(pid)
  orphans[#orphans + 1] = pid
end

--- Collect what has ended among the adopted programs, without waiting. Returns how many are left.
function posix.sweep()
  for index = #orphans, 1, -1 do
    if posix.reap(orphans[index]) then table.remove(orphans, index) end
  end
  return #orphans
end

--- Kill the group `pid` leads and collect `pid`, waiting at most `within_ms` (default 100) for
--- it: a process stuck in the kernel (in a driver, on a dead mount) does not end even on SIGKILL,
--- and this runs from a finalizer, so it must not wait for one. What has not ended by then is
--- adopted. For a handle thrown away while its program was still running.
function posix.destroy(pid, within_ms)
  posix.signal_group(pid, posix.SIGKILL)
  local deadline = posix.now() + (within_ms or 100)
  while not posix.reap(pid) do
    if posix.now() >= deadline then return posix.adopt(pid) end
    posix.wait({}, 2)
  end
end

return posix
