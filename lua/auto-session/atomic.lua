-- Each public file has its own atomic rename. A later failure must never
-- roll back an already visible script. See tests/managed_files_spec.lua.
local uv = vim.uv
local Storage = require("auto-session.storage")
local M = {}

local function writable(target)
  local stat = Storage.entry(target)
  if stat then
    assert(stat.type == "file" and stat.nlink == 1, "Cannot replace linked or special file: " .. target)
    -- A writable directory can allow renaming over a read-only file.
    -- Check Unix write bits (0222) even when running as a privileged user.
    assert(
      vim.fn.filewritable(target) == 1 and (vim.fn.has("win32") == 1 or bit.band(stat.mode, 146) ~= 0),
      "Read-only session: " .. target
    )
  end
  return stat
end

-- Follow primary links like :mksession! unless explicitly disabled.
-- Companions always use the logical name and may never be symlinks.
function M.check_destination(path, opts)
  if opts.follow_symlinks == false then
    return path, writable(path)
  end
  local target = vim.fn.resolve(path)
  if target ~= path then
    Storage.entry(path) -- resolve() can also change the spelling of an alias.
  end
  return target, writable(target)
end

local function serialize(file)
  vim.cmd("noautocmd mksession! " .. vim.fn.fnameescape(file))

  -- With 'options', :noautocmd would persist its temporary eventignore=all
  -- and disable autocommands on restore. Reproduce the native setting.
  if vim.tbl_contains(vim.opt.sessionoptions:get(), "options") then
    local lines = vim.fn.readfile(file, "b")
    for i, line in ipairs(lines) do
      if line == "set eventignore=all" or line == "set eventignore=all\r" then
        if vim.o.eventignore == "" then
          table.remove(lines, i)
        else
          lines[i] = line:gsub("=all", "=" .. vim.o.eventignore)
        end
        assert(vim.fn.writefile(lines, file, "b") == 0, "Cannot update " .. file)
        break
      end
    end
  end

  assert(require("auto-session.lib").is_complete_session(file, true), "Incomplete session: " .. file)
end

-- Stage beside the logical session for 'sesdir'. Use O_EXCL and the
-- normal umask for a new layout. Replacements and companions start private.
local function staged(path, private, write, publish)
  local file = vim.fs.joinpath(vim.fs.dirname(path), ".auto-session-" .. vim.fn.getpid() .. "-" .. vim.fn.rand())
  local fd = assert(uv.fs_open(file, "wx", private and 384 or 438))
  local ok, err = pcall(function()
    assert(uv.fs_close(fd))
    write(file)
    publish(file)
  end)
  if not ok then
    local removed, failure, code = uv.fs_unlink(file)
    if not removed and code ~= "ENOENT" then
      err = tostring(err) .. " (cleanup failed: " .. failure .. ")"
    end
    error(err, 0)
  end
end

local function replace(file, target, existing)
  local stat = assert(Storage.entry(file))
  assert(stat.type == "file" and stat.nlink == 1, "Invalid staged file: " .. file)
  if existing and vim.fn.has("win32") == 0 then
    assert(existing.uid == stat.uid and existing.gid == stat.gid, "Session ownership would change: " .. target)
    assert(uv.fs_chmod(file, existing.mode % 512))
  end
  assert(uv.fs_rename(file, target))
end

-- Metadata has no SessionWrite events. Its owner holds the lock across
-- read, update and rename. Preserve any independent replacement.
function M.write_metadata(path, expected, data)
  staged(path, true, function(file)
    assert(vim.fn.writefile({ data }, file) == 0, "Cannot stage metadata")
  end, function(file)
    local existing = writable(path)
    assert(Storage.same_version(expected, existing), "Metadata changed during update")
    replace(file, path, existing)
  end)
end

local function current(save)
  return Storage.same_version(save.version, uv.fs_stat(save.path))
end

-- Only the explicit synchronous callback runs under a lock. A listener
-- may fall back to its native behavior outside a managed post event.
local writing
function M.with_current_save(callback)
  local save = writing
  if not save then
    return nil
  end
  -- Neovim can log an autocmd error and return normally. Carry owner
  -- failures back to the writer explicitly so recovery still runs.
  local ok, ran = pcall(Storage.locked, save.path, function()
    -- A nested native write can redirect v:this_session while the old
    -- script still passes its on-disk version check. Report a skipped owner
    -- through the same failure channel as a throwing callback.
    assert(vim.v.this_session == save.path and current(save), "Lost session ownership: " .. save.path)
    callback(save.path)
    return true
  end)
  if not ok then
    save.listener_error = tostring(ran)
    return false
  end
  return ran
end

---Publish or remove a built-in companion after staging. Check both files
---inside the lock because a collector can change either independently.
function M.companion(save, target, write)
  local function publish(file)
    Storage.locked(save.path, function()
      assert(current(save), "Session changed: " .. save.path)
      local existing = writable(target)
      assert(Storage.same_version(save.previous[target], existing), "Companion changed: " .. target)
      if file then
        replace(file, target, existing)
      elseif existing then
        assert(uv.fs_unlink(target))
      end
    end)
  end
  if write then
    staged(target, true, write, publish)
  else
    publish()
  end
end

local function publish(save, file, target, opts, metadata)
  local path = save.path
  Storage.locked(path, function()
    local dest, existing = M.check_destination(path, opts)
    assert(dest == target, "Session target changed: " .. path)
    assert(not Storage.conflicting_layout(path), "Overlapping session files: " .. path)
    local extra, shada = Storage.extra_path(path), path .. ".shada"
    save.previous = { [extra] = Storage.entry(extra), [shada] = Storage.entry(shada) }
    local obsolete = {}
    for suffix, clear in pairs(metadata) do
      local companion = path .. suffix
      local info = Storage.entry(companion)
      assert(not info or (info.type == "file" and info.nlink == 1), "Unsafe session metadata: " .. companion)
      if clear then
        obsolete[companion] = writable(companion)
      end
    end

    replace(file, target, existing)
    save.published = true
    vim.v.this_session = path
    -- ctime can change during rename. Snapshot after it, still under lock.
    save.version = assert(uv.fs_stat(path))
    for companion, info in pairs(obsolete) do
      if Storage.same_version(info, Storage.entry(companion)) then
        assert(uv.fs_unlink(companion))
      end
    end
  end)
end

---Stage and validate the script, then publish it with a same-filesystem rename.
---@param path string Absolute logical session path, possibly a symlink
---@param opts AutoSession.AtomicOptions
---@param metadata table<string,boolean> Whether to retire each suffix before SessionWritePost
---@param companions fun(save: table): boolean
---@return boolean ok True if the script and follow-up work both succeeded
---@return boolean published True once rename succeeded, even on a later error
---@return string? err
function M.save(path, opts, metadata, companions)
  local previous = vim.v.this_session
  local save = { path = path, published = false }
  local ok, err = pcall(function()
    local target, stat = M.check_destination(path, opts)
    -- Native writes suppress nested events, e.g. during VimLeavePre.
    local events = opts.nested_events or vim.fn.state("x") == ""
    if events and vim.fn.exists("##SessionWritePre") == 1 then
      vim.api.nvim_exec_autocmds("SessionWritePre", { modeline = false })
    end

    staged(path, stat ~= nil, serialize, function(file)
      vim.v.this_session = previous
      publish(save, file, target, opts, metadata)
    end)
    if events then
      writing = save
      vim.api.nvim_exec_autocmds("SessionWritePost", { modeline = false })
      writing = nil
      assert(not save.listener_error, save.listener_error)
    end
    assert(current(save), "Session changed: " .. path)
    assert(companions(save), "Cannot update extra commands for " .. path)
  end)
  writing = nil
  if not save.published then
    vim.v.this_session = previous
  end
  return ok, save.published, err
end

return M
