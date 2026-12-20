-- Plenary starts a fresh Neovim per spec file. Both test runners use
-- these same directories, so run suites sequentially in one checkout.
-- See CONTRIBUTING.md for the bootstrap command and troubleshooting.
local root = vim.fn.fnamemodify("./.test", ":p")
local plugin_root = root .. "plugins/"

-- Point stdpath() at the checkout before loading the plugin or test helpers.
for _, name in ipairs({ "config", "data", "state", "cache" }) do
  vim.env[("XDG_%s_HOME"):format(name:upper())] = root .. name
end

-- The test helper checks this before deleting any fixture files.
local data = vim.fn.stdpath("data")
assert(vim.fs.dirname(data) == vim.fs.normalize(root .. "data", { expand_env = false }), "Unexpected test data root")
vim.g.auto_session_test_data = data

-- Load only the declared test dependencies. An old checkout or a failed
-- bootstrap may have left other directories in the cache.
for _, line in ipairs(vim.fn.readfile("scripts/test-plugins.lock")) do
  local name, digest = line:match("^[^/]+/(%S+) %x+ (%x+)$")
  local path = plugin_root .. name
  local marker = path .. "/.archive-sha256"
  if vim.fn.getftype(path) == "dir" and vim.fn.getftype(marker) == "file" and vim.fn.readfile(marker)[1] == digest then
    vim.opt.rtp:append(path)
  elseif name == "plenary.nvim" then
    error("Missing or stale Plenary. Run make test-plugins from the repository root.")
  end
end
vim.opt.rtp:prepend(vim.fn.getcwd())

-- Register Plenary commands for both the directory and single-file targets.
require("plenary")
