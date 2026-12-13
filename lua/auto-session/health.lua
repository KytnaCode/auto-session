local AutoSession = require("auto-session")
local Lib = require("auto-session.lib")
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

  health.start("Current Config")
  if Config.has_old_config then
    health.info(
      "You have old config names. You can update your config to:\n"
        .. vim.inspect(Config.options_without_defaults)
        .. "\n\nYou can also remove any vim global config settings"
    )
  else
    health.info("\n" .. vim.inspect(Config.options_without_defaults))
  end

  health.start("General Info")
  health.info("Session directory: " .. AutoSession.get_root_dir())
  health.info("Current session: " .. Lib.current_session_name())
  health.info("Current session file: " .. vim.v.this_session)
  health.info("Selected picker: " .. require("auto-session.pickers").picker_name)
end

return M
