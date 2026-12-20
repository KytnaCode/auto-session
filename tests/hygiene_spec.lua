---@diagnostic disable: undefined-field
require("tests/test_lib")
local session = require("auto-session")
local git = require("auto-session.git")
local lib = require("auto-session.lib")

describe("Private diagnostics and branch transitions", function()
  local root
  before_each(function()
    root = vim.fn.tempname() .. "/"
    vim.v.this_session = ""
    session.manually_named_session = false
  end)
  after_each(function()
    vim.v.this_session = ""
    session.manually_named_session = false
    require("auto-session.config").auto_save = false
    vim.cmd("silent %bw!")
    vim.fn.delete(root, "rf")
  end)

  it("does not include paths, hook text or collected commands in health output", function()
    local token = "private-session-fixture"
    session.setup({
      root_dir = root .. token,
      auto_save = false,
      pre_save_cmds = { "let g:example = '" .. token .. "'" },
      session_lens = { picker = "select" },
    })
    vim.v.this_session = root .. token .. ".vim"
    local output, original = {}, {}
    for _, level in ipairs({ "start", "info", "warn", "error", "ok" }) do
      original[level] = vim.health[level]
      vim.health[level] = function(msg)
        table.insert(output, msg)
      end
    end
    local ok, err = pcall(require("auto-session.health").check)
    for level, fn in pairs(original) do
      vim.health[level] = fn
    end
    assert.True(ok, err)
    local report = table.concat(output, " ")
    assert.is_nil(report:find(token, 1, true))
    assert.is_truthy(report:find("pre_save_cmds", 1, true))
  end)

  it("keeps the manual identity if policy rejects the outgoing Git save", function()
    local received
    session.setup({
      root_dir = root,
      auto_save = true,
      auto_restore = false,
      git_use_branch_name = function()
        return "next"
      end,
      should_autosave = function(name)
        received = name
        return false
      end,
    })
    vim.cmd.edit("README.md")
    assert.True(session.save_session("manual"))
    local active = vim.v.this_session
    local cwd = vim.fn.getcwd()
    git.on_git_watch_event(cwd, "previous")
    assert.equals(cwd .. "|previous", received)
    assert.equals(active, vim.v.this_session)
    assert.True(session.manually_named_session)
    assert.True(session.save_session())
    assert.equals(active, vim.v.this_session)
  end)

  it("does not read an oversized file into an active buffer preview", function()
    vim.fn.mkdir(root, "p")
    local path, script = root .. "large.txt", root .. "preview.vim"
    vim.fn.writefile({ string.rep("x", 2 * 1024 * 1024) }, path)
    vim.fn.writefile({ "edit " .. path }, script)
    local lines = lib.get_session_preview(script, "active_buffer")
    assert.True(#table.concat(lines) < 200)
  end)
end)

describe("Test profile isolation", function()
  it("refuses to clean a different data directory", function()
    local original = vim.env.XDG_DATA_HOME
    local scratch = vim.fn.tempname()
    vim.env.XDG_DATA_HOME = scratch
    local dir = vim.fn.stdpath("data") .. "/sessions"
    local ok, err = pcall(function()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile({ "unrelated" }, dir .. "/keep.vim")
      local loaded, helper = pcall(dofile, "tests/test_lib.lua")
      if loaded then
        helper.clearSessionFilesAndBuffers()
      end
      assert.same({ "unrelated" }, vim.fn.readfile(dir .. "/keep.vim"))
      assert.False(loaded)
    end)
    vim.env.XDG_DATA_HOME = original
    vim.fn.delete(scratch, "rf")
    assert.True(ok, err)
  end)
end)
