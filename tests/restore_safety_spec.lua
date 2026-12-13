---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")
local uv = vim.uv

describe("Restore across user callbacks", function()
  local dir, path, windows, posts
  before_each(function()
    dir = vim.fn.tempname() .. "/"
    vim.fn.mkdir(dir, "p")
    posts = 0
    session.setup({
      root_dir = dir,
      post_restore_cmds = {
        function()
          posts = posts + 1
        end,
      },
    })
    vim.cmd.edit(TL.test_file)
    assert.True(session.save_session("target"))
    path = vim.v.this_session
    vim.cmd.vsplit(TL.other_file)
    windows = vim.api.nvim_list_wins()
    vim.v.this_session = ""
    session.manually_named_session = false
  end)

  after_each(function()
    config.auto_save = false
    session.restore_in_progress = false
    vim.g.SessionLoad = nil
    vim.g.unexpected_command = nil
    vim.cmd("silent %bw!")
    vim.fn.delete(dir, "rf")
  end)

  local function refused()
    assert.False(session.restore_session("target"))
    assert.is_not_true(session.restore_in_progress)
    assert.False(session.manually_named_session)
    assert.equals(0, posts)
    assert.is_nil(vim.g.unexpected_command)
  end

  it("rejects an empty replacement before LSP shutdown or buffer removal", function()
    local stopped = false
    config.lsp_stop_on_restore = function()
      stopped = true
    end
    config.pre_restore_cmds = {
      function()
        assert(uv.fs_rename(path, path .. ".old"))
        vim.fn.writefile({}, path)
      end,
    }
    refused()
    assert.False(stopped)
    assert.same(windows, vim.api.nvim_list_wins())
  end)

  it("rejects a different valid layout after LSP shutdown", function()
    config.lsp_stop_on_restore = function()
      vim.fn.writefile({ "let g:unexpected_command = 1" }, path)
    end
    refused()
    assert.same(windows, vim.api.nvim_list_wins())
  end)

  it("rejects an extra command file introduced during a hook", function()
    config.pre_restore_cmds = {
      function()
        vim.fn.writefile({ "let g:unexpected_command = 1" }, dir .. "targetx.vim")
      end,
    }
    refused()
    assert.same(windows, vim.api.nvim_list_wins())
  end)

  it("rechecks the script after buffer cleanup and disables autosave on a partial restore", function()
    config.preserve_buffer_on_restore = function()
      vim.fn.writefile({ "let g:unexpected_command = 1" }, path)
      return false
    end
    refused()
    assert.False(config.auto_save)
  end)

  it("releases the guard and permits retry after a throwing preservation predicate", function()
    config.preserve_buffer_on_restore = function()
      error("predicate failure")
    end
    refused()
    assert.False(config.auto_save)
    config.preserve_buffer_on_restore = nil
    assert.True(session.restore_session("target"))
    assert.equals(1, posts)
  end)

  it("does not leave a stuck restore or wipe windows after a corrupt ShaDa", function()
    config.save_and_restore_shada = true
    vim.fn.writefile({ "not a ShaDa file" }, path .. ".shada")
    refused()
    assert.same(windows, vim.api.nvim_list_wins())
    assert.False(config.auto_save)
    assert(uv.fs_unlink(path .. ".shada"))
    assert.True(session.restore_session("target"))
  end)

  it("releases the native loading marker if a custom error handler throws", function()
    vim.fn.writefile({ "let SessionLoad = 1", "throw 'broken'", "unlet SessionLoad" }, path)
    config.continue_restore_on_error = false
    config.restore_error_handler = function()
      error("handler failure")
    end
    refused()
    assert.is_nil(vim.g.SessionLoad)
    assert.False(config.auto_save)
  end)
end)
