local AutoSession = require("auto-session")
local Config = require("auto-session.config")

local M = {}

local health = vim.health

local function check_lazy_settings()
  local success, lazy = pcall(require, "lazy")

  if not success or not lazy then
    return
  end

  health.start("Lazy.nvim settings")

  if not Config.lazy_support then
    health.warn(
      "Lazy.nvim is present but `lazy_support` is not enabled. This will cause problems when trying\n"
        .. "to auto-restore a session while the Lazy.nvim window is up. You probably want to add\n"
        .. "`lazy_support = true,` to your config (or remove the line that's setting it to false)"
    )
  else
    health.ok("Lazy.nvim support is enabled")
  end

  local plugins = lazy.plugins and lazy.plugins() or {}
  for _, plugin in ipairs(plugins) do
    if plugin.name == "auto-session" then
      if plugin.lazy then
        health.warn(
          "auto-session is set to lazy load. This will prevent auto-restoring.\n"
            .. "You probably want to change your auto-session lazy spec to be something like\n\n"
            .. [[
{
  'abhi-k9/auto-session',
  lazy = false,
  opts = {
    -- your config here
  }
}
            ]]
        )
      else
        health.ok("auto-session is not lazy loaded")
      end

      return
    end
  end
end

local function check_config()
  health.start("Config")
  if not Config.check(health, true) then
    health.ok("No config issues detected")
  end
end

function M.check()
  health.start("Setup")
  if vim.fn.has("nvim-0.12") == 0 then
    health.error("auto-session requires Neovim 0.12 or newer")
    return
  end
  if not Config.root_dir or not vim.g.loaded_auto_session then
    health.error(
      "Setup was not called. Auto-session will not work unless you call setup() somewhere, e.g.:\n\n"
        .. "require('auto-session').setup({})"
    )
    return
  else
    health.ok("setup() called")
  end

  check_lazy_settings()

  check_config()

  -- Health output is frequently pasted into public bug reports. Paths,
  -- hook bodies and plugin-specific options can contain private data.
  local keys = vim.tbl_keys(Config.options_without_defaults)
  table.sort(keys)
  if Config.has_old_config then
    health.warn("Legacy settings were translated. Use the option names in :help auto-session.")
  end
  health.info("Explicit options: " .. (#keys > 0 and table.concat(keys, ", ") or "none"))
  health.info("Session writer: " .. (Config.atomic_save and "atomic" or "direct"))
  health.info(
    "Active layout: "
      .. (vim.v.this_session == "" and "none" or AutoSession.manually_named_session and "named" or "directory")
  )
  health.info("Selected picker: " .. require("auto-session.pickers").picker_name)
end

return M
