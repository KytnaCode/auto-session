---@diagnostic disable: undefined-field
local lib = require("auto-session.lib")

describe("Directory filters", function()
  it("matches a recursive allowlist without expanding any wildcard on disk", function()
    local expand = vim.fn.expand
    local scanned = false
    vim.fn.expand = function(pattern, ...)
      if pattern:find("*", 1, true) then
        scanned = true
      end
      return expand(pattern, ...)
    end
    local cwd = vim.fn.getcwd()
    local ok, matches = pcall(lib.find_matching_directory, cwd .. "/tests/test_files", { cwd .. "/tests/**" })
    vim.fn.expand = expand
    assert.True(ok)
    assert.True(matches)
    assert.False(scanned)
  end)

  it("matches zero or more intermediate segments and paths created after setup", function()
    local patterns = { "$HOME/work/**/src" }
    local home = vim.env.HOME
    assert.True(lib.find_matching_directory(home .. "/work/src/", patterns))
    assert.True(lib.find_matching_directory(home .. "/work/sub.dir/other/src", patterns))
    assert.False(lib.find_matching_directory(home .. "/workshop/src", patterns))
    assert.False(lib.find_matching_directory(home .. "/work/src/lib", patterns))
  end)

  it("does not enumerate sibling projects or lose a missing match when two siblings exist", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/one", "p")
    vim.fn.mkdir(dir .. "/two", "p")
    local matches = lib.find_matching_directory(dir .. "/three", { dir .. "/*" })
    vim.fn.delete(dir, "rf")
    assert.True(matches)
  end)

  if vim.fn.has("win32") == 0 then
    it("resolves the fixed directory prefix of a symlink glob", function()
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir .. "/real", "p")
      assert(vim.uv.fs_symlink(dir .. "/real", dir .. "/alias"))
      local matches = lib.find_matching_directory(dir .. "/real/future", { dir .. "/alias/**" })
      vim.fn.delete(dir, "rf")
      assert.True(matches)
    end)
  end
end)
