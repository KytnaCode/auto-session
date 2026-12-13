---@diagnostic disable: undefined-field
describe("Minimum Neovim version", function()
  it("rejects unsupported setup before changing user state", function()
    local session = require("auto-session")
    local root = vim.fn.tempname()
    local shadafile = vim.o.shadafile
    local has = vim.fn.has
    vim.fn.has = function(feature, ...)
      if feature == "nvim-0.12" then
        return 0
      end
      return has(feature, ...)
    end
    local ok, err = pcall(session.setup, { root_dir = root, save_and_restore_shada = true })
    vim.fn.has = has
    assert.False(ok)
    assert.is_truthy(tostring(err):find("requires Neovim 0.12", 1, true))
    assert.equals(shadafile, vim.o.shadafile)
    assert.equals(0, vim.fn.exists(":AutoSession"))
    assert.equals(0, vim.fn.isdirectory(root))
  end)
end)
