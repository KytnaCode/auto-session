---@diagnostic disable: undefined-field
local api = vim.api
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")

describe("A nofile panel in the final window", function()
  local panel
  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.opt.sessionoptions:append({ "blank", "buffers", "localoptions" })
    vim.cmd.edit(TL.test_file)
    vim.cmd.enew()
    panel = api.nvim_get_current_buf()
    vim.bo.buftype = "nofile"
    vim.bo.bufhidden = "wipe"
    vim.bo.filetype = "example-panel"
    api.nvim_buf_set_name(panel, "Example panel [1]")
    api.nvim_buf_set_lines(panel, 0, -1, false, { "transient contents", "selection" })
    api.nvim_win_set_cursor(0, { 2, 0 })
    session.setup({ atomic_save = true })
  end)

  after_each(function()
    config.auto_save = false
    vim.cmd("silent %bwipeout!")
  end)

  local function intact()
    assert.equals(panel, api.nvim_get_current_buf())
    assert.equals("wipe", vim.bo.bufhidden)
    assert.equals("selection", api.nvim_get_current_line())
    assert.equals(2, #api.nvim_list_bufs())
  end

  for _, atomic in ipairs({ false, true }) do
    for _, listed in ipairs({ false, true }) do
      it(("omits the panel and keeps the hidden file (atomic=%s listed=%s)"):format(atomic, listed), function()
        config.atomic_save = atomic
        vim.bo.buflisted = listed
        assert.True(session.auto_save_session())
        intact()
        assert.equals(listed, vim.bo.buflisted)
        local path = vim.v.this_session
        TL.assertSessionHasFile(path, TL.test_file)
        assert.False(TL.fileHasString(path, "Example"))
        assert.False(TL.fileHasString(path, "example-panel"))
        vim.cmd("silent %bwipeout!")
        assert.True(session.restore_session())
        local fresh = api.nvim_create_buf(false, true)
        api.nvim_buf_set_name(fresh, "Example panel [1]") -- E95 if a ghost survived
      end)
    end
  end

  it("recovers on veto and after companion failure", function()
    config.pre_save_cmds = {
      function()
        return false
      end,
    }
    assert.False(session.auto_save_session())
    intact()
    config.pre_save_cmds = {}
    config.save_extra_cmds = {
      function()
        error("collector failed")
      end,
    }
    assert.False(session.auto_save_session())
    intact()
    assert.False(TL.fileHasString(vim.v.this_session, "Example"))
  end)

  it("keeps the previous layout when a fixed window refuses the switch", function()
    assert.True(session.save_session("existing"))
    local path = vim.v.this_session
    local lines = vim.fn.readfile(path, "b")
    vim.wo.winfixbuf = true
    local saved = session.auto_save_session()
    vim.wo.winfixbuf = false
    assert.False(saved)
    assert.same(lines, vim.fn.readfile(path, "b"))
    assert.equals(path, vim.v.this_session)
    assert.True(vim.bo.buflisted)
    intact()
  end)

  it("respects preservation and manual saves", function()
    config.close_unsupported_windows = {
      preserve_window = function()
        return true
      end,
    }
    assert.True(session.auto_save_session())
    assert.True(TL.fileHasString(vim.v.this_session, "example-panel"))
    config.close_unsupported_windows = true
    assert.True(session.save_session())
    assert.True(TL.fileHasString(vim.v.this_session, "example-panel"))
    intact()
  end)

  it("does not discard a new draft created during preparation", function()
    config.pre_save_cmds = {
      function()
        api.nvim_buf_set_lines(0, 0, -1, false, { "keep this draft" })
        return false
      end,
    }
    assert.False(session.auto_save_session())
    assert.not_equals(panel, api.nvim_get_current_buf())
    assert.True(vim.bo.modified)
    assert.equals("keep this draft", api.nvim_get_current_line())
    assert.True(vim.bo[panel].buflisted)
  end)
end)
