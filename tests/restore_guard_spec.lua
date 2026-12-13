---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")

describe("Restore guards", function()
  before_each(function()
    TL.clearSessionFilesAndBuffers()
    session.setup({ auto_save = false })
    vim.v.this_session = ""
    session.manually_named_session = false
    vim.cmd.edit(TL.test_file)
  end)

  it("forwards restore options through autosave_and_restore", function()
    assert.True(session.save_session("target"))
    config.pre_restore_cmds = {
      function()
        return false
      end,
    }
    assert.False(session.autosave_and_restore("target", { is_autorestore = true }))
    assert.True(session.autosave_and_restore("target"))
  end)

  for _, content in ipairs({
    "",
    "let Sess",
    "let SessionLoad = 1\nsilent only\n",
    "let SessionLoad = 1\nunlet SessionLoad",
  }) do
    it("keeps the live layout for an incomplete script of " .. #content .. " bytes", function()
      local path = TL.makeSessionPath("broken")
      vim.fn.writefile(vim.split(content, "\n", { plain = true }), path, "b")
      vim.cmd.split(TL.other_file)
      local windows = vim.api.nvim_list_wins()
      local buf = vim.api.nvim_get_current_buf()
      vim.v.this_session = TL.default_session_path
      local ok = session.restore_session("broken")
      vim.g.SessionLoad = nil
      assert.False(ok)
      assert.equals(TL.default_session_path, vim.v.this_session)
      assert.False(session.manually_named_session)
      assert.same(windows, vim.api.nvim_list_wins())
      assert.equals(buf, vim.api.nvim_get_current_buf())
    end)
  end

  it("recognizes CRLF markers and restores native and custom scripts", function()
    local path = TL.makeSessionPath("custom")
    vim.fn.writefile({ "let SessionLoad = 1\r", "let g:fixture = 42\r", "unlet SessionLoad\r" }, path)
    -- :source itself requires native line endings on some platforms.
    assert.True(require("auto-session.lib").is_complete_session(path, true))
    vim.fn.writefile({ "let SessionLoad = 1", "let g:fixture = 42", "unlet SessionLoad" }, path)
    assert.True(session.restore_session("custom"))
    assert.equals(42, vim.g.fixture)
    vim.fn.writefile({ "let g:fixture = 43" }, path)
    assert.True(session.restore_session("custom"))
    assert.equals(43, vim.g.fixture)
    vim.g.fixture = nil
  end)

  it("preserves the active naming mode when the requested session is missing", function()
    assert.True(session.save_session())
    assert.False(session.restore_session("missing"))
    assert.False(session.manually_named_session)

    assert.True(session.save_session("active"))
    assert.False(session.restore_session("missing"))
    assert.True(session.manually_named_session)
    assert.equals(TL.makeSessionPath("active"), vim.v.this_session)
  end)
end)
