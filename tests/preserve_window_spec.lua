---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")
local api = vim.api

describe("Window preservation on autosave", function()
  local function scratch()
    vim.cmd.vnew()
    vim.bo.buftype = "nofile"
    vim.bo.bufhidden = "wipe"
    return api.nvim_get_current_win(), api.nvim_get_current_buf()
  end
  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.cmd.edit(TL.test_file)
    session.setup({ atomic_save = true })
  end)
  after_each(function()
    config.auto_save = false
    vim.cmd("silent %bw!")
  end)

  it("distinguishes two windows with the same filetype and buftype", function()
    local keep, buf = scratch()
    local close = scratch()
    config.close_unsupported_windows = {
      preserve_window = function(win, buffer)
        return win == keep and buffer == buf
      end,
    }
    assert.True(session.auto_save_session())
    assert.True(api.nvim_win_is_valid(keep))
    assert.False(api.nvim_win_is_valid(close))
  end)

  it("keeps edited drafts even with bufhidden=wipe and an ignored filetype", function()
    local win, buf = scratch()
    vim.bo.buftype = "acwrite"
    vim.bo.filetype = "checkhealth"
    api.nvim_buf_set_lines(buf, 0, -1, false, { "local draft" })
    assert.True(vim.bo.modified)
    assert.True(session.auto_save_session())
    assert.True(api.nvim_win_is_valid(win))
    assert.same({ "local draft" }, api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.True(vim.bo[buf].modified)
  end)

  it("honors type exemptions and skips the callback for manual saves", function()
    local keep = scratch()
    vim.bo.filetype = "testpanel"
    config.close_unsupported_windows = {
      preserve_filetypes = { "testpanel" },
      preserve_window = function()
        error("unexpected callback")
      end,
    }
    assert.True(session.auto_save_session())
    assert.True(api.nvim_win_is_valid(keep))
    scratch()
    assert.True(session.save_session())
    assert.False(session.auto_save_session())
  end)

  it("leaves a replacement buffer alone when a callback changes the window", function()
    local win = scratch()
    local buf = api.nvim_create_buf(true, false)
    config.close_unsupported_windows = {
      preserve_window = function(window)
        api.nvim_win_set_buf(window, buf)
        return false
      end,
    }
    assert.True(session.auto_save_session())
    assert.equals(buf, api.nvim_win_get_buf(win))
  end)
end)
