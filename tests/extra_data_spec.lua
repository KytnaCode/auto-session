require("plenary")
local TL = require("tests/test_lib")

describe("extra data", function()
  local as = require("auto-session")
  local c = require("auto-session.config")

  as.setup({
    -- log_level = "debug",
  })

  it("can be saved and restored", function()
    vim.cmd("e " .. TL.test_file)

    local test_data = "{ a = 'test', b = { c = 'junx' } }"
    local restore_extra_data_called = false

    c.save_extra_data = function(_)
      return test_data
    end

    c.restore_extra_data = function(_, extra_data)
      restore_extra_data_called = true
      assert.equals(test_data, extra_data)
    end

    assert.True(as.save_session())
    assert.True(as.restore_session())
    assert.True(restore_extra_data_called)
  end)

  it("escapes correctly", function()
    vim.cmd("e " .. TL.test_file)

    local test_data = "{ a = 'test', b = { c = 'j]]unx' } }"
    local restore_extra_data_called = false

    c.save_extra_data = function(_)
      return test_data
    end

    c.restore_extra_data = function(_, extra_data)
      restore_extra_data_called = true
      assert.equals(test_data, extra_data)
    end

    assert.True(as.save_session())
    as.restore_session()
    assert.True(restore_extra_data_called)
  end)
end)

describe("Companion data integrity", function()
  local session = require("auto-session")
  local config = require("auto-session.config")
  local path = TL.makeSessionPath("examplex")

  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.cmd.edit(TL.test_file)
    session.setup({ auto_save = false })
  end)

  for _, atomic in ipairs({ false, true }) do
    it("keeps prior commands if one hook fails with atomic_save=" .. tostring(atomic), function()
      local saved = 0
      config.atomic_save = atomic
      config.post_save_cmds = {
        function()
          saved = saved + 1
        end,
      }
      config.save_extra_cmds = {
        function(name)
          return "let g:example = '" .. tostring(name) .. "'"
        end,
      }
      assert.True(session.save_session("example"))
      local original = vim.fn.readfile(path)
      config.save_extra_cmds = {
        function()
          return "let g:example = 'partial'"
        end,
        function()
          error("cannot collect data")
        end,
      }
      assert.False(session.save_session("example"))
      assert.same(original, vim.fn.readfile(path))
      assert.same({ "let g:example = 'example'" }, original)
      assert.equals(1, saved)
    end)
  end

  it("round-trips multiline data as a single command", function()
    local payload = "\nline one ]]\r\nline two ]=] | ' \" \\ end]"
    local restored
    config.save_extra_data = function()
      return payload
    end
    config.restore_extra_data = function(_, data)
      restored = data
    end
    assert.True(session.save_session("example"))
    assert.True(session.restore_session("example"))
    assert.equals(payload, restored)
  end)
end)
