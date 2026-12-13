---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")

describe("Directory changes with unsaved edits", function()
  it("preserves modified buffers and protects the incoming session from autosave", function()
    TL.clearSessionFilesAndBuffers()
    local completed = 0
    session.setup({
      cwd_change_handling = true,
      post_cwd_changed_cmds = {
        function()
          completed = completed + 1
        end,
      },
    })
    vim.cmd.edit(TL.test_file)
    assert.True(session.save_session())
    local original = vim.fn.readfile(TL.default_session_path, "b")
    vim.cmd("cd tests")
    assert.True(vim.wait(1000, function()
      return completed == 1
    end))

    vim.cmd.edit("test_files/other.txt")
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved text" })
    vim.cmd("cd ..")
    assert.True(vim.wait(1000, function()
      return completed == 2
    end))

    assert.True(vim.api.nvim_buf_is_valid(buf))
    assert.same({ "unsaved text" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.True(vim.bo[buf].modified)
    assert.False(config.auto_save)
    assert.False(session.auto_save_session())
    assert.same(original, vim.fn.readfile(TL.default_session_path, "b"))
    vim.cmd("silent %bw!")
  end)
end)
