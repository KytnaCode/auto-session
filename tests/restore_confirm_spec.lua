---@diagnostic disable: undefined-field
local session = require("auto-session")

describe("Restore with 'confirm'", function()
  it("never silently accepts a write of a preserved draft, including on retry", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    session.setup({
      root_dir = dir,
      auto_save = false,
      continue_restore_on_error = true,
      preserve_buffer_on_restore = function(buf)
        return vim.bo[buf].modified
      end,
    })
    local file = dir .. "/draft.txt"
    vim.fn.writefile({ "saved" }, file)
    vim.cmd.edit(file)
    assert.True(session.save_session("draft"))
    vim.o.confirm = true
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local edit" })
    session.restore_session("draft")
    assert.True(vim.o.confirm)
    assert.same({ "saved" }, vim.fn.readfile(file))
    assert.True(vim.bo[buf].modified)
    assert.same({ "local edit" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.cmd("bwipeout!")
    vim.fn.delete(dir, "rf")
  end)
end)
