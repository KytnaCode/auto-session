---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local as = require("auto-session")
local config = require("auto-session.config")

describe("Failed session deletion", function()
  it("keeps the active session and its companions and skips post_delete", function()
    local hooks = {}
    local function record(event)
      return function(name)
        table.insert(hooks, event .. " " .. name)
      end
    end

    as.setup({
      save_and_restore_shada = vim.fn.has("nvim-0.11") == 1,
      save_extra_cmds = {
        function()
          return "let g:restored = 1"
        end,
      },
      pre_delete_cmds = { record("pre") },
      post_delete_cmds = { record("post") },
    })

    TL.clearSessionFilesAndBuffers()
    vim.cmd("edit " .. TL.test_file)
    vim.fn.setreg("a", "saved register")
    local name = TL.named_session_name
    assert.True(as.save_session(name))

    local path = vim.v.this_session
    local files = { path, (path:gsub("%.vim$", "x.vim")) }
    if vim.fn.has("nvim-0.11") == 1 then
      table.insert(files, path .. ".shada")
    end
    local contents = {}
    for _, file in ipairs(files) do
      contents[file] = vim.fn.readfile(file, "b")
      assert.True(vim.fn.getfsize(file) > 0)
    end

    -- Fail only the main unlink. Companion deletes must still be able to succeed.
    local delete = vim.fn.delete
    vim.fn.delete = function(file, ...)
      if file == path then
        return -1
      end
      return delete(file, ...)
    end
    local ok, result = pcall(as.delete_session, name)
    vim.fn.delete = delete

    assert.True(ok)
    assert.False(result)
    assert.equals(path, vim.v.this_session)
    assert.True(as.manually_named_session)
    assert.True(config.auto_save)
    for _, file in ipairs(files) do
      assert.equals(1, vim.fn.filereadable(file), file)
      assert.same(contents[file], vim.fn.readfile(file, "b"))
    end
    assert.same({ "pre " .. name }, hooks)

    assert.True(as.delete_session(name))
    assert.same({ "pre " .. name, "pre " .. name, "post " .. name }, hooks)
    assert.equals("", vim.v.this_session)
    assert.False(config.auto_save)
    for _, file in ipairs(files) do
      assert.equals(0, vim.fn.filereadable(file))
    end
  end)
end)
