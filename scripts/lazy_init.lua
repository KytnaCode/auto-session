-- Install test dependencies with make lazy. Tests load them via minimal_init.lua.

vim.env.LAZY_STDPATH = ".test"
load(vim.fn.system("curl -s https://raw.githubusercontent.com/folke/lazy.nvim/main/bootstrap.lua"))()

-- Setup lazy.nvim
require("lazy.minit").setup({
  root = "./.test/plugins",
  spec = {
    -- The single-file target passes a minimal init to PlenaryBustedFile.
    -- This fork includes https://github.com/nvim-lua/plenary.nvim/pull/611.
    "cameronr/plenary.nvim",

    { "echasnovski/mini.nvim", version = "v0.16.0" },

    -- Picker UI tests in tests/mini-tests/test_ui.lua
    { "nvim-telescope/telescope.nvim", version = "0.1.8" },
    { "folke/snacks.nvim", version = "v2.22.0" },
    { "ibhagwan/fzf-lua", commit = "71fe5c1" },
  },
})
