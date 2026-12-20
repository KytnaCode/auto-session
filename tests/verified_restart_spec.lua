---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")
local restart = require("auto-session.restart")
local api = vim.api

describe("Verified restart", function()
  local original, payload, calls, active
  before_each(function()
    TL.clearSessionFilesAndBuffers()
    session.setup({ atomic_save = true, companion_files = { { suffix = ".panel" } } })
    vim.cmd.edit(TL.test_file)
    assert.True(session.save_session("my review"))
    active = vim.v.this_session
    -- Refuse only the final native transition. All session operations,
    -- file checks, completion hooks and command dispatch remain real.
    original, payload, calls = vim.cmd, nil, 0
    vim.cmd = setmetatable({}, {
      __index = original,
      __call = function(_, cmd)
        if cmd == "restart!" then
          calls = calls + 1
          payload = vim.env.NVIM_AUTO_SESSION_RESTART
          error("native restart refused")
        end
        return original(cmd)
      end,
    })
  end)
  after_each(function()
    vim.cmd = original
    config.auto_save = false
    vim.cmd("silent %bwipeout!")
    assert.is_nil(vim.env.NVIM_AUTO_SESSION_RESTART)
    assert.False(restart.outgoing)
  end)

  it("rejects arguments and preserves the active layout on unsupported builds", function()
    local before = vim.uv.fs_stat(active)
    assert.has_error(function()
      vim.cmd("AutoSession restart unexpected")
    end)
    if not restart.supported() then
      assert.False(session.restart())
    end
    assert.equals(0, calls)
    assert.True(require("auto-session.storage").same_version(before, vim.uv.fs_stat(active)))
  end)

  if not restart.supported() then
    return
  end

  it("protects hidden drafts, policy exclusions and vetoes", function()
    local before = vim.uv.fs_stat(active)
    local draft = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(draft, 0, -1, false, { "unsaved work" })
    assert.False(session.restart())
    assert.True(vim.bo[draft].modified)
    assert.equals("unsaved work", api.nvim_buf_get_lines(draft, 0, -1, false)[1])
    api.nvim_buf_delete(draft, { force = true })
    config.should_autosave = function()
      return false
    end
    assert.False(session.restart())
    config.should_autosave = nil
    config.pre_save_cmds = {
      function()
        return false
      end,
    }
    assert.False(session.restart())
    assert.equals(0, calls)
    assert.True(require("auto-session.storage").same_version(before, vim.uv.fs_stat(active)))
    assert.equals(active, vim.v.this_session)
    assert.True(session.manually_named_session)
    assert.True(config.auto_save)
  end)

  it("does not delete the current layout when the editor is empty", function()
    vim.cmd("silent %bwipeout!")
    assert.False(session.restart())
    assert.equals(0, calls)
    assert.equals(1, vim.fn.filereadable(active))
  end)

  it("stops on save failure on either side of publication", function()
    local completions = {}
    config.save_complete_cmds = {
      function(result)
        table.insert(completions, result)
      end,
    }
    config.pre_save_cmds = {
      function()
        error("failed preparation")
      end,
    }
    assert.False(session.restart())
    config.pre_save_cmds = nil
    config.save_extra_cmds = {
      function()
        error("failed collection")
      end,
    }
    assert.False(session.restart())
    assert.False(completions[1].published)
    assert.True(completions[2].published)
    assert.True(completions[2].is_restart)
    assert.equals(0, calls)
    assert.equals(active, vim.v.this_session)
    assert.True(session.manually_named_session)
  end)

  it("keeps the editor open on a throwing completion observer", function()
    config.save_complete_cmds = {
      function()
        error("observer failure")
      end,
    }
    assert.False(session.restart())
    assert.equals(0, calls)
    assert.True(config.auto_save)
    assert.equals(active, vim.v.this_session)
  end)

  it("rechecks the layout and unsaved edits after callbacks", function()
    config.post_save_cmds = {
      function()
        vim.fn.writefile({ "changed" }, active .. ".panel")
      end,
    }
    assert.False(session.restart())
    config.post_save_cmds = {
      function()
        api.nvim_set_current_line("new draft")
      end,
    }
    assert.False(session.restart())
    assert.equals(0, calls)
    assert.True(vim.bo.modified)
    assert.equals("new draft", api.nvim_get_current_line())
  end)

  it("clears the handoff if native restart fails and refuses a stale companion", function()
    vim.cmd("AutoSession restart")
    assert.equals(1, calls)
    assert.is_string(payload)
    assert.is_nil(vim.env.NVIM_AUTO_SESSION_RESTART)
    assert.True(config.auto_save)
    config.pre_restore_cmds = {
      function()
        vim.fn.writefile({ "replacement" }, active .. ".panel")
      end,
    }
    assert.False(restart.restore(payload, session))
    assert.equals(active, vim.v.this_session)
    assert.True(session.manually_named_session)
    assert.True(session.auto_save_session())
    vim.fn.delete(active .. ".panel")
  end)

  it("rejects paths and never falls back to another session", function()
    assert.False(session.restart())
    local data = vim.json.decode(payload)
    data.file = "../unrelated.vim"
    assert.has_error(function()
      restart.restore(vim.json.encode(data), session)
    end)
    assert.True(session.save_session("another"))
    local previous = vim.v.this_session
    vim.fn.delete(active)
    assert.False(restart.restore(payload, session))
    assert.equals(previous, vim.v.this_session)
    assert.True(session.manually_named_session)
  end)
end)
