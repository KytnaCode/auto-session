---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")

describe("Custom session directories", function()
  local original_home = vim.env.HOME
  local root

  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.v.this_session = ""
    session.manually_named_session = false
    vim.env.HOME = vim.fn.tempname()
    root = vim.env.HOME .. "/sessions"
  end)

  after_each(function()
    vim.env.HOME = original_home
  end)

  for _, expand in ipairs({ true, false }) do
    for _, name in ipairs({ "", "mysession" }) do
      local key = name == "" and TL.default_session_name or name
      local label = (name == "" and "directory" or "named") .. (expand and " under ~" or " without a trailing slash")

      local function save()
        session.setup({ root_dir = expand and "~/sessions/" or root, auto_save = false, auto_restore = false })
        vim.cmd.edit(TL.test_file)
        vim.cmd("AutoSession save " .. name)
      end

      it("saves " .. label, function()
        save()
        assert.equals(1, vim.fn.filereadable(root .. "/" .. TL.escapeSessionName(key) .. ".vim"))
        assert.equals(0, vim.fn.filereadable(TL.makeSessionPath(key)))
      end)

      it("restores " .. label, function()
        save()
        vim.cmd("silent %bw!")
        assert.equals(0, vim.fn.bufexists(TL.test_file))
        vim.cmd("AutoSession restore " .. name)
        assert.equals(1, vim.fn.bufexists(TL.test_file))
      end)
    end
  end
end)
