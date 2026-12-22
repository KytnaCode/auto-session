---@diagnostic disable: undefined-field
local Lib = require("auto-session.lib")
local git = require("auto-session.git")

describe("Git watcher", function()
  if vim.env["AUTOSESSION_NIX_BUILD"] ~= nil then
    return
  end

  it("resolves the branch in paths with spaces", function()
    local dir = vim.fn.tempname() .. " with spaces"
    vim.fn.mkdir(dir, "p")
    assert.equals(0, vim.system({ "git", "init", "-b", "main", dir }):wait().code)
    local result = vim
      .system({
        "git",
        "-C",
        dir,
        "-c",
        "user.email=test@example.org",
        "-c",
        "user.name=Test",
        "commit",
        "--allow-empty",
        "-m",
        "init",
      })
      :wait()
    assert.equals(0, result.code)
    local branch = Lib.get_git_branch_name(dir)
    vim.fn.delete(dir, "rf")
    assert.equals("main", branch)
  end)

  it("closes replaced and stopped handles", function()
    local dir = vim.fn.getcwd()
    git.start_watcher(dir, ".git/HEAD")
    local first = git.uv_git_watcher
    git.start_watcher(dir, ".git/HEAD")
    local second = git.uv_git_watcher
    git.stop_watcher()
    assert.True(first:is_closing())
    assert.True(second:is_closing())
    assert.is_nil(git.uv_git_watcher)
  end)
end)
