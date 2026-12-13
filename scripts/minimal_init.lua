-- Plenary starts a fresh Neovim per spec file. Both test runners use
-- these same directories, so run suites sequentially in one checkout.
-- See CONTRIBUTING.md for the bootstrap command and troubleshooting.
local root = vim.fn.fnamemodify("./.test", ":p")
local plugin_root = ".test/plugins/"

-- Point stdpath() at the checkout before loading the plugin or test helpers.
for _, name in ipairs({ "config", "data", "state", "cache" }) do
  vim.env[("XDG_%s_HOME"):format(name:upper())] = root .. name
end

-- Only scripts/lazy_init.lua runs lazy.nvim. Tests use the installed plugins directly.
local uv = vim.uv
local handle = uv.fs_scandir(vim.fn.expand(plugin_root))
while handle do
  local file, type = uv.fs_scandir_next(handle)
  if not file then
    break
  end

  if type == "directory" then
    vim.opt.rtp:append(plugin_root .. file)
  end
end

-- Add current directory to 'runtimepath' so we can load auto-session
vim.cmd([[let &rtp.=','.getcwd()]])

-- Register Plenary commands for both the directory and single-file targets.
require("plenary")
