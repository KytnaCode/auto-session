-- Filesystem rules shared by saves, picker copies, deletion and expiry.
-- This module knows the native x.vim convention but treats extra metadata
-- as opaque files. Its callers own hooks, messages and editor state.
local uv = vim.uv
local Config = require("auto-session.config")
local Lib = require("auto-session.lib")
local M = {}

-- The same lookup can succeed for two spellings on a folding volume.
-- Probe a case variant of the actual file, independent of 'fileignorecase'.
-- Most filesystems either miss it or return the stored spelling directly.
-- Inspect directory entries only when the filesystem cannot tell us (or
-- resolving a symlink would give the target's spelling instead).
local function exact_spelling(path, stat)
  local name = vim.fs.basename(path)
  local alternate = name:gsub("%a", function(c)
    return c == c:lower() and c:upper() or c:lower()
  end)
  if name == alternate then
    return true
  end
  local dir = vim.fs.dirname(path)
  local probe = vim.fs.joinpath(dir, alternate)
  local other, _, code = uv.fs_lstat(probe)
  if not other then
    return code == "ENOENT"
  end
  if other.dev ~= stat.dev or other.ino ~= stat.ino then
    return true
  end
  if stat.type == "file" and stat.nlink == 1 then
    local actual = uv.fs_realpath(probe)
    if actual and actual == uv.fs_realpath(path) then
      return vim.fs.basename(actual) == name
    end
  end
  local scan = assert(uv.fs_scandir(dir))
  while true do
    local entry = uv.fs_scandir_next(scan)
    if not entry or entry == name then
      return entry ~= nil
    end
  end
end

-- ENOENT is the only lookup failure that means a name is free.
function M.entry(path)
  local stat, err, code = uv.fs_lstat(path)
  if not stat then
    assert(code == "ENOENT", err)
  else
    assert(exact_spelling(path, stat), "Session filename differs in case: " .. path)
  end
  return stat
end

function M.same_version(a, b)
  if not a or not b then
    return a == b
  end
  return a.dev == b.dev
    and a.ino == b.ino
    and a.size == b.size
    and a.mtime.sec == b.mtime.sec
    and a.mtime.nsec == b.mtime.nsec
    and a.ctime.sec == b.ctime.sec
    and a.ctime.nsec == b.ctime.nsec
end

-- Read only the generation we inspected. Avoid opening devices and
-- pipes, including a FIFO substituted between stat and open.
function M.read_regular(path, version, limit)
  if not version or version.type ~= "file" or version.size > limit then
    return nil
  end
  local flags = bit.bor(uv.constants.O_RDONLY, uv.constants.O_NONBLOCK or 0)
  local fd = uv.fs_open(path, flags, 0)
  if not fd then
    return nil
  end
  local same = M.same_version(version, uv.fs_fstat(fd))
  local data = same and uv.fs_read(fd, version.size, 0)
  uv.fs_close(fd)
  if data and #data == version.size then
    return data
  end
end

-- Neovim automatically sources <stem>x.vim after <stem>.vim. A second
-- layout in that slot would overwrite the first layout during restore.
function M.extra_path(path)
  return (path:gsub("%.vim$", "x.vim"))
end

function M.is_command_file(path)
  return Lib.has_extra_suffix(path) and uv.fs_lstat(path) ~= nil and not Lib.is_native_session(path)
end

function M.conflicting_layout(path)
  local extra = M.extra_path(path)
  local entry, _, code = uv.fs_lstat(extra)
  if not entry and code ~= "ENOENT" then
    return true
  end
  if entry and (entry.type ~= "file" or not Lib.is_extra_commands(extra)) then
    return true
  end
  if Lib.has_extra_suffix(path) then
    return M.is_command_file(path) or Lib.is_session_file(path:gsub("[xX]%.vim$", ".vim"))
  end
  return false
end

-- Adjacent x.vim names share a lock. Stage outside it, then recheck and
-- mutate under it. Never guess whether a lock belongs to a dead process.
local held = {}
local function lock_path(path)
  local stem = vim.fs.basename(path):lower():gsub("x*%.vim$", "")
  return vim.fs.joinpath(vim.fs.dirname(path), ".save-" .. vim.fn.sha256(stem):sub(1, 16) .. ".lock")
end

function M.locked(path, fn, try_once)
  local lock = lock_path(path)
  local attempts = try_once and 1 or 100
  for i = 1, attempts do
    local acquired, err, code = uv.fs_mkdir(lock, 448)
    if acquired then
      held[lock] = true
      local ok, result = pcall(fn)
      held[lock] = nil
      local released, failure = uv.fs_rmdir(lock)
      if not released then
        Lib.logger.warn("Failed to release session lock: " .. failure)
      end
      if not ok then
        error(result, 0)
      end
      return result
    end
    if code ~= "EEXIST" or held[lock] or i == attempts then
      error("Cannot acquire session lock: " .. err)
    end
    uv.sleep(5)
  end
end

-- A legacy delete must also exclude publication at the modern name.
-- Migrations take these same two locks in a deterministic order.
local function locked_names(first, second, fn)
  if not second or lock_path(first) == lock_path(second) then
    return M.locked(first, fn)
  end
  if lock_path(first) > lock_path(second) then
    first, second = second, first
  end
  return M.locked(first, function()
    return M.locked(second, fn)
  end)
end

---Snapshot before calling delete hooks. Only the exact files present
---at that time may be removed. A neighboring native layout is never ours.
local function snapshot(path)
  local files = {}
  local function add(file)
    local info = M.entry(file)
    if info and info.type == "file" then
      files[file] = info
    end
  end
  add(path .. ".shada")
  for _, item in ipairs(Config.companion_files or {}) do
    add(path .. item.suffix)
  end
  local extra = M.extra_path(path)
  add(extra)
  if files[extra] and not Lib.is_extra_commands(extra) then
    files[extra] = nil
  end
  return files
end

local function remove_files(path, version, files, unlink)
  if not M.same_version(version, M.entry(path)) or not unlink(path) then
    return false
  end
  -- Once the primary is gone, cleanup is best effort. A failed companion
  -- unlink must never suppress the state reset or the post-delete hook.
  for file, expected in pairs(files) do
    local ok, err = pcall(function()
      if not M.entry(path) and M.same_version(expected, M.entry(file)) then
        assert(unlink(file), "Could not delete session companion: " .. file)
      end
    end)
    if not ok then
      Lib.logger.warn(tostring(err))
    end
  end
  return true
end

function M.delete(path, before_delete, expected, modern)
  local version = M.entry(path)
  if expected and not M.same_version(expected, version) then
    return false
  end
  if not version or M.is_command_file(path) then
    return false
  end
  local files = snapshot(path)
  before_delete()
  return locked_names(path, modern, function()
    if modern and M.entry(modern) then
      return false
    end
    if expected and not modern and not M.is_active(path) then
      return false
    end
    return remove_files(path, version, files, function(file)
      return vim.fn.delete(file) == 0
    end)
  end)
end

function M.is_active(path)
  local active = vim.v.this_session
  return active ~= ""
    and vim.fs.normalize(active, { expand_env = false }) == vim.fs.normalize(path, { expand_env = false })
end

-- A scan is only a hint. Check age again before reading the header (which
-- can update atime). Skip busy sessions instead of delaying startup.
function M.expire(path, cutoff)
  if M.is_active(path) then
    return false
  end
  return M.locked(path, function()
    local stat = M.entry(path)
    if stat and stat.type == "file" and stat.atime.sec < cutoff and Lib.is_native_session(path) then
      return remove_files(path, stat, snapshot(path), uv.fs_unlink)
    end
    return false
  end, true)
end

-- The layout comes last. Neovim can immediately source its x.vim file
-- once the new script becomes visible.
local function session_files(path)
  local files = { M.extra_path(path), path .. ".shada" }
  for _, item in ipairs(Config.companion_files or {}) do
    table.insert(files, path .. item.suffix)
  end
  table.insert(files, path)
  return files
end

-- Compare the same metadata as same_version across a process boundary.
-- Keep missing slots, the logical root and the target of any primary link.
-- This is a change detector for cooperating editors, not authentication.
function M.layout_stamp(path)
  local entries = { path }
  local function add(file, stat)
    entries[#entries + 1] = file
    entries[#entries + 1] = stat
        and {
          stat.dev,
          stat.ino,
          stat.size,
          stat.mtime.sec,
          stat.mtime.nsec,
          stat.ctime.sec,
          stat.ctime.nsec,
        }
      or false
  end
  for _, file in ipairs(session_files(path)) do
    add(file, M.entry(file))
  end
  add(path, assert(uv.fs_stat(path)))
  return vim.fn.sha256(vim.base64.encode(vim.mpack.encode(entries)))
end

-- Check the whole layout, including metadata that an integration may
-- access directly from a SessionLoadPost or SessionWritePost callback.
function M.check_spelling(path)
  for _, file in ipairs(session_files(path)) do
    M.entry(file)
  end
end

local function free_destination(dest)
  local files = session_files(dest)
  assert(not M.conflicting_layout(dest), "Overlapping session files: " .. dest)
  for _, file in ipairs(files) do
    assert(not M.entry(file), "Existing session or companion: " .. file)
  end
  return files
end

function M.copy(source, dest)
  return M.locked(dest, function()
    free_destination(dest)
    assert(M.entry(source) and Lib.is_session_file(source), "Invalid copy source: " .. source)
    assert(uv.fs_copyfile(source, dest, { excl = true }))
    return true
  end)
end

-- Link first so a concurrent creation cannot be overwritten and every
-- original remains available until the complete destination exists. On a
-- filesystem without hard links, leave the old names for manual recovery.
local function migrate_locked(source, dest, files, versions)
  local targets = free_destination(dest)
  assert(not M.conflicting_layout(source), "Overlapping legacy layout: " .. source)
  local linked = {}
  local ok, err = pcall(function()
    for i, file in ipairs(files) do
      assert(M.same_version(versions[i], M.entry(file)), "Legacy file changed: " .. file)
      if versions[i] then
        assert(uv.fs_link(file, targets[i]))
        -- Creating a link updates ctime. Snapshot again for cleanup.
        local current = assert(M.entry(file))
        assert(current.dev == versions[i].dev and current.ino == versions[i].ino, "Replaced legacy file: " .. file)
        linked[i] = current
      end
    end
    for i, target in ipairs(targets) do
      assert(M.same_version(linked[i], M.entry(target)), "Migration destination changed: " .. target)
      assert(M.same_version(linked[i], M.entry(files[i])), "Legacy file changed: " .. files[i])
    end
    assert(uv.fs_unlink(source))
  end)

  -- On success retire the old companions. On failure remove only the
  -- links we created, starting with the new primary if it was published.
  for i = ok and #files - 1 or #files, 1, -1 do
    if linked[i] then
      local file = ok and files[i] or targets[i]
      if M.same_version(linked[i], uv.fs_lstat(file)) then
        local removed, failure = uv.fs_unlink(file)
        if not removed then
          Lib.logger.warn("Could not remove migration link: " .. tostring(failure))
        end
      end
    end
  end
  if not ok then
    error(err, 0)
  end
end

-- Preflight all slots before user hooks. Commit only after a restore
-- veto is no longer possible. Revalidate both names under the locks.
function M.prepare_migration(source, dest, expected)
  free_destination(dest)
  local files, versions = session_files(source), {}
  for i, file in ipairs(files) do
    local stat = M.entry(file)
    assert(not stat or (stat.type == "file" and stat.nlink == 1), "Unsafe legacy file: " .. file)
    versions[i] = stat
  end
  assert(M.same_version(expected, versions[#files]), "Legacy session changed: " .. source)
  return function()
    locked_names(source, dest, function()
      migrate_locked(source, dest, files, versions)
    end)
  end
end

return M
