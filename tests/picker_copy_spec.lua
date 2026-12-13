---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local actions = require("auto-session.pickers.telescope_actions")
local state = require("telescope.actions.state")

describe("Picker copies", function()
  local original_input, original_entry = vim.fn.input, state.get_selected_entry
  local function copy(name)
    vim.fn.input = function()
      return name
    end
    actions.copy_session()
  end

  before_each(function()
    TL.clearSessionFilesAndBuffers()
    session.setup({
      auto_save = false,
      save_extra_cmds = {
        function()
          return "let g:example = 1"
        end,
      },
    })
    vim.cmd.edit(TL.test_file)
    assert.True(session.save_session("source"))
    state.get_selected_entry = function()
      return { path = TL.makeSessionPath("source"), session_name = "source" }
    end
  end)

  after_each(function()
    vim.fn.input = original_input
    state.get_selected_entry = original_entry
  end)

  it("never overwrites another layout or its commands", function()
    vim.cmd.edit(TL.other_file)
    assert.True(session.save_session("other"))
    for _, name in ipairs({ "other", "otherx" }) do
      local path = TL.makeSessionPath(name)
      local contents = vim.fn.readfile(path, "b")
      copy(name)
      assert.same(contents, vim.fn.readfile(path, "b"))
    end
  end)

  it("does not adopt leftover commands or ShaDa from a previous session", function()
    vim.fn.writefile({ "let g:stale = 1" }, TL.makeSessionPath("oldx"))
    vim.fn.writefile({ "history" }, TL.makeSessionPath("prior") .. ".shada")
    for _, name in ipairs({ "old", "prior" }) do
      copy(name)
      assert.equals(0, vim.fn.filereadable(TL.makeSessionPath(name)))
    end
  end)

  it("keeps the original active and copies only the layout", function()
    local source = vim.v.this_session
    copy("new")
    assert.equals(source, vim.v.this_session)
    assert.same(vim.fn.readfile(source, "b"), vim.fn.readfile(TL.makeSessionPath("new"), "b"))
    assert.equals(0, vim.fn.filereadable(TL.makeSessionPath("newx")))
  end)

  it("ignores a missing selection", function()
    state.get_selected_entry = function() end
    copy("none")
    assert.equals(0, vim.fn.filereadable(TL.makeSessionPath("none")))
  end)
end)
