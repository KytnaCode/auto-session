---@diagnostic disable: undefined-field
local session = require("auto-session")
local config = require("auto-session.config")
local lib = require("auto-session.lib")
local uv = vim.uv

describe("Picker history", function()
  local root, control, history
  local function setup(dir)
    session.setup({
      root_dir = dir,
      auto_save = false,
      auto_restore = false,
      atomic_save = true,
      session_lens = { session_control = { control_dir = root .. "/history", control_filename = "last.json" } },
    })
    control = config.session_lens.session_control
  end

  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/history", "p")
    history = root .. "/history/last.json"
    setup(root .. "/sessions/")
    assert.True(session.save_session("alpha"))
    assert.True(session.save_session("beta"))
  end)

  after_each(function()
    vim.v.this_session = ""
    session.manually_named_session = false
    vim.fn.delete(root, "rf")
  end)

  it("keeps history inside a directory without a trailing slash", function()
    assert.True(session.restore_session("alpha"))
    assert.True(session.restore_session("beta"))
    assert.equals("alpha", lib.get_alternate_session_name(control))
    assert.equals(1, vim.fn.filereadable(history))
    assert.is_nil(uv.fs_lstat(root .. "/historylast.json"))
    if vim.fn.has("win32") == 0 then
      assert.equals(0, bit.band(uv.fs_stat(history).mode, 63))
    end
  end)

  it("leaves malformed or unrelated history untouched without failing a restore", function()
    control.control_dir = root .. "/history/"
    for _, text in ipairs({
      "null",
      "42",
      "[]",
      '{"alternate":2}',
      '{"current":false}',
      '{"unrelated":1}',
      "{",
      string.rep("x", 1024 * 1024 + 1),
    }) do
      assert.equals(0, vim.fn.writefile({ text }, history))
      assert.True(session.restore_session("alpha"))
      assert.is_nil(lib.get_alternate_session_name(control))
      assert.same({ text }, vim.fn.readfile(history))
    end
  end)

  it("does not overwrite a layout via the history filename", function()
    control.control_dir = session.get_root_dir()
    control.control_filename = "alpha.vim"
    local path = control.control_dir .. control.control_filename
    local before = vim.fn.readfile(path, "b")
    assert.True(session.restore_session("beta"))
    assert.same(before, vim.fn.readfile(path, "b"))
  end)

  it("keeps the last complete history after an interrupted replacement", function()
    control.control_dir = root .. "/history/"
    assert.True(session.restore_session("alpha"))
    local before = vim.fn.readfile(history)
    local rename, hit = uv.fs_rename, false
    uv.fs_rename = function(from, to)
      if vim.fs.normalize(to) == vim.fs.normalize(history) then
        hit = true
        return nil, "injected history failure"
      end
      return rename(from, to)
    end
    local ok, result = pcall(session.restore_session, "beta")
    uv.fs_rename = rename
    assert.True(ok, result)
    assert.True(result)
    assert.True(hit)
    assert.same(before, vim.fn.readfile(history))
    assert.same({ "last.json" }, vim.fn.readdir(root .. "/history"))
    assert.True(session.restore_session("beta"))
    assert.equals("alpha", lib.get_alternate_session_name(control))
  end)

  if vim.fn.has("win32") == 0 then
    it("refuses linked history even when its target contains valid JSON", function()
      control.control_dir = root .. "/history/"
      local other = root .. "/other"
      local data = { '{"current":"private"}' }
      vim.fn.writefile(data, other)
      for _, link in ipairs({ uv.fs_symlink, uv.fs_link }) do
        assert(link(other, history))
        assert.True(session.restore_session("alpha"))
        assert.same(data, vim.fn.readfile(other))
        assert(uv.fs_unlink(history))
      end
    end)
  end

  it("treats brackets literally after reconfiguration and keeps the new root", function()
    local dir = root .. "/project[1]"
    vim.fn.mkdir(root .. "/project1", "p")
    setup(dir)
    assert.True(session.save_session("name"))
    assert.equals(1, vim.fn.filereadable(dir .. "/name.vim"))
    assert.is_nil(uv.fs_stat(root .. "/project1/name.vim"))
    assert.True(session.restore_session("name"))
    assert.True(session.delete_session("name"))
  end)
end)
