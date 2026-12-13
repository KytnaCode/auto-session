---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")

describe("Save completion", function()
  local order, results, old
  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.cmd.edit(TL.test_file)
    old = TL.makeSessionPath("previous")
    vim.v.this_session = old
    session.manually_named_session = false
    order, results = {}, {}
    session.setup({
      post_save_cmds = {
        function()
          table.insert(order, "post")
        end,
      },
      save_failed_cmds = {
        function(event)
          table.insert(order, "failed")
          event.reason = "changed by legacy listener"
        end,
      },
      save_complete_cmds = {
        function(event)
          table.insert(order, "complete")
          table.insert(results, event)
        end,
      },
    })
  end)

  for _, atomic in ipairs({ false, true }) do
    it("reports every outcome once after the existing hooks with atomic_save=" .. tostring(atomic), function()
      config.atomic_save = atomic
      local name = "my work"
      local path = TL.makeSessionPath(name)
      local function check(index, reason, published, automatic)
        assert.equals(index, #results)
        local event = results[index]
        assert.equals(reason, event.reason)
        assert.equals(reason == "success", event.success)
        assert.equals(published, event.published)
        assert.equals(automatic, event.is_autosave)
        assert.equals(name, event.name)
        assert.equals(path, event.path)
        assert.equals(published and path or old, vim.v.this_session)
        assert.equals(reason == "error", event.error ~= nil)
      end

      config.pre_autosave_cmds = {
        function()
          return false
        end,
      }
      assert.False(session.save_session(name, { is_autosave = true }))
      check(1, "veto", false, true)

      config.pre_save_cmds = {
        function()
          error("preparation error")
        end,
      }
      assert.False(session.save_session(name))
      check(2, "error", false, false)
      assert.matches("preparation error", results[2].error)
      assert.is_nil(vim.uv.fs_stat(path))

      config.pre_save_cmds = nil
      config.save_extra_cmds = {
        function()
          error("collection error")
        end,
      }
      assert.False(session.save_session(name))
      check(3, "error", true, false)
      assert.matches("collection error", results[3].error)

      config.pre_autosave_cmds = nil
      config.save_extra_cmds = nil
      assert.True(session.save_session(name, { is_autosave = true }))
      check(4, "success", true, true)
      assert.same({ "failed", "complete", "failed", "complete", "failed", "complete", "post", "complete" }, order)
    end)

    it("stops a throwing pre-save hook before the writer with atomic_save=" .. tostring(atomic), function()
      config.atomic_save = atomic
      local later = false
      config.pre_save_cmds = {
        function()
          error("stop")
        end,
        function()
          later = true
        end,
      }
      assert.False(session.save_session("unsafe"))
      assert.False(later)
      assert.is_nil(vim.uv.fs_stat(TL.makeSessionPath("unsafe")))
      assert.equals(old, vim.v.this_session)
    end)
  end

  it("isolates listener errors and excludes filtered and recursive requests", function()
    local nested
    table.insert(config.save_complete_cmds, 1, function()
      if nested == nil then
        nested = "running"
        nested = session.save_session("recursive")
      end
      error("listener error")
    end)
    config.auto_save = false
    assert.False(session.auto_save_session())
    assert.same({}, results)
    assert.True(session.save_session("first"))
    assert.False(nested)
    assert.equals(1, #results)
    assert.True(results[1].success)
    assert.is_nil(vim.uv.fs_stat(TL.makeSessionPath("recursive")))
    assert.True(session.save_session("second"))
    assert.equals(2, #results)
  end)
end)
