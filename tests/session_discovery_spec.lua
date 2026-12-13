---@diagnostic disable: undefined-field
local lib = require("auto-session.lib")
local uv = vim.uv

describe("Session discovery and cleanup", function()
  local root
  before_each(function()
    root = vim.fn.tempname() .. "/"
    vim.fn.mkdir(root, "p")
  end)

  after_each(function()
    vim.fn.delete(root, "rf")
  end)

  local function put(name, line, age)
    local path = root .. name
    vim.fn.writefile({ line }, path)
    local time = os.time() - (age or 0)
    assert(uv.fs_utime(path, time, time))
    return path
  end

  it("completes literal names and ignores unrelated files, staging files and companions", function()
    put("test.vim.vim", "let SessionLoad = 1")
    put("test.vimx.vim", "let g:extra = 1")
    put("test.vim.vim.shada", "history")
    put("test.vim.vim.diffview.json", "{}")
    put(".auto-session-10-20", "partial")
    put("a[1].vim", "let SessionLoad = 1")
    assert.same({ "a[1]", "test.vim" }, lib.complete_session_for_dir(root, ""))
    assert.same({ "a[1]" }, lib.complete_session_for_dir(root, "a["))
    assert.equals(2, #lib.get_session_list(root))
  end)

  it("never picks a newer companion or metadata file as the last session", function()
    put("project.vim", "let SessionLoad = 1", 100)
    put("projectx.vim", "let g:extra = 1")
    put("project.vim.diffview.json", "{}")
    assert.equals("project", lib.get_latest_session(root))
  end)

  it("purges by the primary script's age and leaves foreign files and live companions alone", function()
    local old = 3600
    put("expired.vim", "let SessionLoad = 1", old)
    put("expired.vim.shada", "register")
    put("expiredx.vim", "let g:expired = 1")
    put("active.vim", "let SessionLoad = 1")
    put("activex.vim", "let g:active = 1", old)
    put("active.vim.shada", "register", old)
    put("notes.txt", "notes", old)
    put("custom.vim", "echo 'custom'", old)
    put(".auto-session-10-20", "partial", old)
    local removed = vim.json.decode(lib.purge_old_sessions(root, 10))
    assert.same({ "expired.vim" }, removed)
    assert.same({
      ".auto-session-10-20",
      "active.vim",
      "active.vim.shada",
      "activex.vim",
      "custom.vim",
      "notes.txt",
    }, vim.fn.readdir(root))
  end)

  it("keeps companions when a primary unlink fails and continues the scan", function()
    local path = put("failed.vim", "let SessionLoad = 1", 3600)
    put("failedx.vim", "let g:extra = 1", 3600)
    put("failed.vim.shada", "register", 3600)
    put("stale.vim", "let SessionLoad = 1", 3600)
    local unlink = uv.fs_unlink
    uv.fs_unlink = function(file)
      if file == path then
        return nil, "injected failure"
      end
      return unlink(file)
    end
    local ok, result = pcall(lib.purge_old_sessions, root, 10)
    uv.fs_unlink = unlink
    assert.True(ok)
    assert.same({ "stale.vim" }, vim.json.decode(result))
    assert.same({ "failed.vim", "failed.vim.shada", "failedx.vim" }, vim.fn.readdir(root))
  end)

  it("does not purge a directory, broken link or a neighboring native x.vim layout", function()
    put("work.vim", "let SessionLoad = 1", 3600)
    put("workx.vim", "let SessionLoad = 1")
    vim.fn.mkdir(root .. "folder.vim")
    if vim.fn.has("win32") == 0 then
      assert(uv.fs_symlink("missing", root .. "broken.vim"))
    end
    assert.same({ "work.vim" }, vim.json.decode(lib.purge_old_sessions(root, 10)))
    assert.equals(1, vim.fn.filereadable(root .. "workx.vim"))
    assert.equals(1, vim.fn.isdirectory(root .. "folder.vim"))
  end)
end)
