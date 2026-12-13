---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")

describe("Save lifecycle", function()
  local failed, posts
  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.cmd.edit(TL.test_file)
    vim.v.this_session = ""
    session.manually_named_session = false
    failed, posts = {}, 0
    session.setup({
      atomic_save = true,
      save_failed_cmds = {
        function(event)
          table.insert(failed, event)
        end,
      },
      post_save_cmds = {
        function()
          posts = posts + 1
        end,
      },
    })
  end)

  it("stops on a throwing hook and allows a clean retry", function()
    local ran = false
    config.pre_save_cmds = {
      function()
        error("preparation failed")
      end,
      function()
        ran = true
      end,
    }
    assert.False(session.save_session("broken"))
    assert.False(ran)
    assert.equals(0, posts)
    assert.equals(1, #failed)
    assert.equals("broken", failed[1].name)
    assert.False(failed[1].published)
    assert.matches("preparation failed", failed[1].error)
    assert.equals("", vim.v.this_session)
    assert.False(session.manually_named_session)
    assert.equals(0, vim.fn.filereadable(TL.makeSessionPath("broken")))
    config.pre_save_cmds = nil
    assert.True(session.save_session("retry"))
    assert.equals(1, posts)
  end)

  it("runs automatic preparation before normal hooks and unwinds vetoes exactly once", function()
    local seen = {}
    config.pre_autosave_cmds = {
      function()
        table.insert(seen, "auto")
      end,
    }
    config.pre_save_cmds = {
      function()
        table.insert(seen, "pre")
        return false
      end,
    }
    assert.False(session.auto_save_session())
    assert.same({ "auto", "pre" }, seen)
    assert.equals(1, #failed)
    assert.True(failed[1].is_autosave)
    assert.equals("veto", failed[1].reason)
    assert.True(session.save_session())
    assert.same({ "auto", "pre", "pre" }, seen)
    assert.equals(1, #failed)
    assert.equals(1, posts)
  end)

  it("rejects reentry from preparation, completion and failure callbacks", function()
    local nested = {}
    local function attempt()
      if #nested > 0 and nested[#nested] == "running" then
        return
      end
      table.insert(nested, "running")
      local result = session.save_session("nested")
      nested[#nested] = result
    end
    config.pre_save_cmds = { attempt }
    config.post_save_cmds = { attempt }
    config.save_failed_cmds = { attempt }
    assert.True(session.save_session("outer"))
    config.save_extra_data = function()
      error("collector")
    end
    assert.False(session.save_session("outer"))
    assert.same({ false, false, false, false }, nested)
    assert.equals(0, vim.fn.filereadable(TL.makeSessionPath("nested")))
  end)

  it("recovers a failed follow-up without reverting the published name", function()
    config.save_extra_data = function()
      error("late error")
    end
    assert.False(session.save_session("new"))
    assert.equals(1, #failed)
    assert.True(failed[1].published)
    assert.equals(TL.makeSessionPath("new"), failed[1].path)
    assert.equals(failed[1].path, vim.v.this_session)
    assert.True(session.manually_named_session)
    assert.equals(0, posts)
  end)

  for _, atomic in ipairs({ false, true }) do
    it("recovers closed windows after a veto with atomic_save=" .. tostring(atomic), function()
      config.atomic_save = atomic
      vim.cmd.split()
      config.pre_save_cmds = {
        function()
          vim.cmd.close()
          return false
        end,
      }
      config.save_failed_cmds = {
        function()
          vim.cmd.split()
        end,
      }
      assert.False(session.auto_save_session())
      assert.equals(2, #vim.api.nvim_list_wins())
      vim.cmd.only()
    end)
  end

  if vim.fn.has("win32") == 0 then
    it("supports both the default and strict symlink policies", function()
      local path, target = TL.makeSessionPath("linked"), TL.makeSessionPath("original")
      vim.fn.writefile({ "original" }, target)
      assert(vim.uv.fs_symlink(target, path))
      config.atomic_save = { follow_symlinks = false }
      assert.False(session.save_session("linked"))
      assert.same({ "original" }, vim.fn.readfile(target))
      config.atomic_save = true
      assert.True(session.save_session("linked"))
      assert.equals("link", vim.uv.fs_lstat(path).type)
      assert.True(require("auto-session.lib").is_complete_session(target, true))
    end)
  end

  it("only forces nested write events when explicitly enabled", function()
    local group = vim.api.nvim_create_augroup("test_nested_writes", { clear = true })
    local seen = {}
    local has_pre = vim.fn.exists("##SessionWritePre") == 1
    vim.api.nvim_create_autocmd(has_pre and { "SessionWritePre", "SessionWritePost" } or "SessionWritePost", {
      group = group,
      callback = function(ev)
        table.insert(seen, ev.event)
      end,
    })
    local result
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "TestNestedSave",
      callback = function()
        result = session.save_session("nested-event")
      end,
    })
    vim.api.nvim_exec_autocmds("User", { pattern = "TestNestedSave" })
    assert.True(result)
    assert.same({}, seen)
    config.atomic_save = { nested_events = true }
    vim.api.nvim_exec_autocmds("User", { pattern = "TestNestedSave" })
    vim.api.nvim_del_augroup_by_id(group)
    assert.True(result)
    assert.same(has_pre and { "SessionWritePre", "SessionWritePost" } or { "SessionWritePost" }, seen)
  end)
end)
