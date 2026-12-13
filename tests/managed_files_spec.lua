---@diagnostic disable: undefined-field
local session = require("auto-session")
local config = require("auto-session.config")
local lib = require("auto-session.lib")
local uv = vim.uv

describe("Companion ownership", function()
  local dir, path, extra, notes, events, group
  before_each(function()
    dir = vim.fn.tempname() .. "/"
    vim.fn.mkdir(dir, "p")
    path, extra = dir .. "work.vim", dir .. "workx.vim"
    notes, events = path .. ".notes.json", {}
    group = vim.api.nvim_create_augroup("test_owned_files", { clear = true })
    session.setup({
      root_dir = dir,
      atomic_save = true,
      auto_save = false,
      companion_files = { { suffix = ".notes.json" } },
      save_extra_cmds = {
        function()
          return "let g:owner = 2"
        end,
      },
      save_failed_cmds = {
        function(ev)
          table.insert(events, ev)
        end,
      },
    })
    vim.fn.writefile({ "let g:owner = 1" }, extra)
    vim.fn.writefile({ "old" }, notes)
  end)
  after_each(function()
    vim.api.nvim_del_augroup_by_id(group)
    vim.v.this_session = ""
    vim.fn.delete(dir, "rf")
  end)

  it("stages commands so an interrupted write leaves the live script intact", function()
    local write = vim.fn.writefile
    vim.fn.writefile = function(lines, file, ...)
      if lines[1] == "let g:owner = 2" then
        write({ "let g:" }, file, "b")
        return -1
      end
      return write(lines, file, ...)
    end
    local result = session.save_session("work")
    vim.fn.writefile = write
    assert.False(result)
    assert.True(events[1].published)
    assert.same({ "let g:owner = 1" }, vim.fn.readfile(extra))
    assert.same({ "work.vim", "work.vim.notes.json", "workx.vim" }, vim.fn.readdir(dir))
  end)

  it("keeps old ShaDa when its own rename fails", function()
    config.save_and_restore_shada = true
    local shada = path .. ".shada"
    assert.True(session.save_session("work"))
    local before = vim.fn.readfile(shada, "b")
    assert.True(#before > 0)
    local rename = uv.fs_rename
    uv.fs_rename = function(from, to)
      if to == shada then
        return nil, "injected ShaDa rename failure"
      end
      return rename(from, to)
    end
    local result = session.save_session("work")
    uv.fs_rename = rename
    assert.False(result)
    assert.True(events[1].published)
    assert.same(before, vim.fn.readfile(shada, "b"))
    assert.equals(4, #vim.fn.readdir(dir))
  end)

  it("preserves a new companion even if the main file is unchanged", function()
    config.save_extra_data = function()
      vim.fn.writefile({ "let g:changed = 42" }, extra)
    end
    assert.False(session.save_session("work"))
    assert.same({ "let g:changed = 42" }, vim.fn.readfile(extra))
  end)

  it("removes only registered metadata on successful deletion and expiry", function()
    local other = path .. ".other.json"
    vim.fn.writefile({ "other" }, other)
    assert.True(session.save_session("work"))
    assert.True(session.delete_session("work"))
    assert.is_nil(uv.fs_lstat(notes))
    vim.fn.writefile({ "replacement" }, notes)
    assert.True(session.save_session("work"))
    vim.v.this_session = ""
    local old = os.time() - 3600
    assert(uv.fs_utime(path, old, old))
    assert.same({ "work.vim" }, vim.json.decode(lib.purge_old_sessions(dir, 10)))
    assert.same({ "work.vim.other.json" }, vim.fn.readdir(dir))
  end)

  it("does not adopt orphan metadata when copying or delete a replacement from a hook", function()
    vim.fn.writefile({ "source" }, dir .. "src.vim")
    assert(uv.fs_unlink(extra))
    assert.False(session.copy_session_file(dir .. "src.vim", "work"))
    assert.True(session.save_session("work"))
    config.pre_delete_cmds = {
      function()
        vim.fn.writefile({ "new notes" }, notes)
      end,
    }
    assert.True(session.delete_session("work"))
    assert.same({ "new notes" }, vim.fn.readfile(notes))
  end)

  it("clears opted-in metadata after publication and guards synchronous post listeners", function()
    local owner, seen, managed
    config.companion_files[1].clear_on_save = function(name)
      owner = name
      return true
    end
    vim.api.nvim_create_autocmd("SessionWritePost", {
      group = group,
      callback = function()
        seen = vim.fn.filereadable(notes)
        managed = session.with_current_save(function(current)
          vim.fn.writefile({ current }, notes)
        end)
      end,
    })
    assert.True(session.save_session("work"))
    assert.equals("work", owner)
    assert.equals(0, seen)
    assert.True(managed)
    assert.same({ path }, vim.fn.readfile(notes))
    assert.is_nil(session.with_current_save(function()
      error("not a post event")
    end))
  end)

  it("reports a lost listener when a native write changes only the session identity", function()
    local managed, completed
    local native = dir .. "other.vim"
    config.save_complete_cmds = {
      function(result)
        completed = result
      end,
    }
    vim.api.nvim_create_autocmd("SessionWritePost", {
      group = group,
      callback = function()
        vim.cmd("noautocmd mksession! " .. vim.fn.fnameescape(native))
      end,
    })
    vim.api.nvim_create_autocmd("SessionWritePost", {
      group = group,
      callback = function()
        managed = session.with_current_save(function()
          vim.fn.writefile({ "wrong" }, notes)
        end)
      end,
    })
    assert.False(session.save_session("work"))
    assert.False(managed)
    assert.True(completed.published)
    assert.False(completed.success)
    assert.equals("error", completed.reason)
    assert.equals(native, vim.v.this_session)
    assert.same({ "old" }, vim.fn.readfile(notes))
    assert.same({ "let g:owner = 1" }, vim.fn.readfile(extra))
    assert.equals(1, vim.fn.filereadable(path))
  end)

  it("refuses a stale post listener after another writer replaces the script", function()
    local ran, managed = false
    vim.api.nvim_create_autocmd("SessionWritePost", {
      group = group,
      callback = function()
        vim.fn.writefile({ "new" }, path .. ".next")
        assert(uv.fs_rename(path .. ".next", path))
        managed = session.with_current_save(function()
          ran = true
        end)
      end,
    })
    assert.False(session.save_session("work"))
    assert.False(ran)
    assert.False(managed)
    assert.same({ "old" }, vim.fn.readfile(notes))
    assert.same({ "let g:owner = 1" }, vim.fn.readfile(extra))
  end)

  it("refuses to retire metadata when the primary rename fails", function()
    config.companion_files[1].clear_on_save = true
    local rename = uv.fs_rename
    uv.fs_rename = function(from, to)
      if to == path then
        return nil, "injected rename failure"
      end
      return rename(from, to)
    end
    local result = session.save_session("work")
    uv.fs_rename = rename
    assert.False(result)
    assert.False(events[1].published)
    assert.same({ "old" }, vim.fn.readfile(notes))
    assert.same({ "let g:owner = 1" }, vim.fn.readfile(extra))
    assert.True(session.save_session("work"))
    assert.is_nil(uv.fs_lstat(notes))
  end)

  it("skips active, busy and recently accessed files from a stale expiry scan", function()
    assert.True(session.save_session("work"))
    local old = os.time() - 3600
    assert(uv.fs_utime(path, old, old))
    local candidates = vim.json.decode(lib.scan_expired(dir, 10))
    assert.same({ "work.vim" }, candidates)
    assert.same({}, lib.purge_candidates(dir, 10, candidates))
    vim.v.this_session = ""
    local storage = require("auto-session.storage")
    storage.locked(dir .. "workxx.vim", function()
      assert.same({}, lib.purge_candidates(dir, 10, candidates))
    end)
    assert(uv.fs_utime(path, os.time(), os.time()))
    assert.same({}, lib.purge_candidates(dir, 10, candidates))
    assert.same({ "old" }, vim.fn.readfile(notes))
    assert.True(lib.is_complete_session(path, true))
  end)

  if vim.fn.has("win32") == 0 then
    it("checks the primary before closing UI and respects companion modes", function()
      assert.True(session.save_session("work"))
      assert(uv.fs_chmod(path, 292))
      local prepared = false
      config.pre_save_cmds = {
        function()
          prepared = true
        end,
      }
      assert.False(session.save_session("work"))
      assert.False(prepared)
      assert(uv.fs_chmod(path, 384))
      assert(uv.fs_chmod(extra, 384))
      assert.True(session.save_session("work"))
      assert.equals(384, uv.fs_lstat(extra).mode % 512)
      assert(uv.fs_chmod(extra, 256))
      config.save_extra_cmds = {}
      assert.False(session.save_session("work"))
      assert.True(events[2].published)
      assert.same({ "let g:owner = 2" }, vim.fn.readfile(extra))
    end)
  end

  it("unwinds a throwing post listener and releases its lock for a retry", function()
    local managed
    vim.api.nvim_create_autocmd("SessionWritePost", {
      group = group,
      once = true,
      callback = function()
        managed = session.with_current_save(function()
          error("owner write failed")
        end)
      end,
    })
    assert.False(session.save_session("work"))
    assert.False(managed)
    assert.True(events[1].published)
    assert.matches("owner write failed", events[1].error)
    assert.same({ "let g:owner = 1" }, vim.fn.readfile(extra))
    assert.True(session.save_session("work"))
  end)

  if vim.fn.has("win32") == 0 then
    it("refuses linked metadata before notifying its owner", function()
      local target = dir .. "outside"
      assert(uv.fs_rename(notes, target))
      assert(uv.fs_symlink(target, notes))
      local seen = false
      vim.api.nvim_create_autocmd("SessionWritePost", {
        group = group,
        callback = function()
          seen = true
        end,
      })
      assert.False(session.save_session("work"))
      assert.False(seen)
      assert.False(events[1].published)
      assert.same({ "old" }, vim.fn.readfile(target))
      assert.equals("link", uv.fs_lstat(notes).type)
    end)
  end

  it("rejects unsafe and reserved suffixes at setup", function()
    for _, suffix in ipairs({ "", ".a/b", ".a\\b", ".a.vim", ".SHADA", "../x", ".txt:stream" }) do
      assert.has_error(function()
        config.setup({ companion_files = { { suffix = suffix } } })
      end)
    end
  end)
end)
