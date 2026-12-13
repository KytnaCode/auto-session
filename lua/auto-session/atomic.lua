-- Atomicity covers one session script. init.lua owns hook policy and writes
-- companions through the callback passed to save. See tests/atomic_save_spec.lua.
local uv = vim.uv
local M = {}

-- A rename over a symlink would replace the link. Follow it as :mksession!
-- does, while keeping the logical name for v:this_session and companions.
local function destination(path, opts)
  if opts.follow_symlinks == false then
    local entry = uv.fs_lstat(path)
    assert(not entry or entry.type ~= "link", "Refusing a session symlink: " .. path)
  end
  local target = vim.fn.resolve(path)
  local stat, err, code = uv.fs_lstat(target)
  if not stat then
    assert(code == "ENOENT", err)
    return target
  end

  -- A writable directory can allow renaming over a read-only file.
  assert(stat.type == "file" and stat.nlink == 1, "Cannot replace linked or special file: " .. target)
  -- 146 is octal 0222. A privileged process may report a file as writable
  -- even if none of its Unix write bits are set.
  assert(vim.fn.filewritable(target) == 1 and bit.band(stat.mode, 146) ~= 0, "Read-only session: " .. target)
  return target, stat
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

-- A post-write or extra-data callback may yield to another editor. Do
-- not update its companions if it replaced or deleted this session.
local function check_version(path, saved)
  local now = uv.fs_stat(path)
  assert(
    now
      and now.dev == saved.dev
      and now.ino == saved.ino
      and now.size == saved.size
      and now.mtime.sec == saved.mtime.sec
      and now.mtime.nsec == saved.mtime.nsec,
    "Session changed: " .. path
  )
end

---Stage and validate the script, then publish it with a same-filesystem rename.
---@param path string Absolute logical session path, possibly a symlink
---@param opts AutoSession.AtomicOptions
---@param companions fun(check_current: fun()): boolean Recheck ownership after hooks
---@return boolean ok True if the script and follow-up work both succeeded
---@return boolean published True once rename succeeded, even on a later error
---@return string? err
function M.save(path, opts, companions)
  local previous = vim.v.this_session
  local published = false
  local temp
  local ok, err = pcall(function()
    local target, stat = destination(path, opts)
    -- nvim_exec_autocmds would force nested events during VimLeavePre
    -- and DirChangedPre, where native :mksession suppresses them.
    local events = opts.nested_events or vim.fn.state("x") == ""
    -- SessionWritePre is absent on Neovim 0.12.0.
    if events and vim.fn.exists("##SessionWritePre") == 1 then
      vim.api.nvim_exec_autocmds("SessionWritePre", { modeline = false })
    end

    -- Stay in the session directory for 'sesdir'. Use O_EXCL and the
    -- normal umask for a new session, or start private for a replacement.
    local file = vim.fn.fnamemodify(path, ":h") .. "/.auto-session-" .. vim.fn.getpid() .. "-" .. vim.fn.rand()
    local fd = assert(uv.fs_open(file, "wx", stat and 384 or 438))
    temp = file
    assert(uv.fs_close(fd))
    serialize(file)
    -- :mksession sets v:this_session to the staging file. Keep the previous
    -- identity until rename succeeds, then expose the logical path to hooks.
    vim.v.this_session = previous

    -- A hook or another editor may have changed the destination.
    local current, existing = destination(path, opts)
    assert(current == target, "Session target changed: " .. path)
    local version = assert(uv.fs_stat(file))
    if existing and vim.fn.has("win32") == 0 then
      assert(existing.uid == version.uid and existing.gid == version.gid, "Session ownership would change: " .. path)
      assert(uv.fs_chmod(file, existing.mode % 512))
    end
    -- After this point another editor may already be using the new script.
    -- Never roll it back in response to a post event or companion failure.
    assert(uv.fs_rename(file, target))
    published = true
    vim.v.this_session = path

    if events then
      vim.api.nvim_exec_autocmds("SessionWritePost", { modeline = false })
    end
    local function check_current()
      check_version(path, version)
    end
    check_current()
    assert(companions(check_current), "Cannot update extra commands for " .. path)
  end)

  if not published then
    vim.v.this_session = previous
    if temp then
      local removed, failure, code = uv.fs_unlink(temp)
      if not removed and code ~= "ENOENT" then
        err = tostring(err) .. " (cleanup failed: " .. failure .. ")"
      end
    end
  end
  return ok, published, err
end

return M
