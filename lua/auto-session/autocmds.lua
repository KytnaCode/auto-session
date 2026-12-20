local Lib = require("auto-session.lib")
local Config = require("auto-session.config")
local AutoSession = require("auto-session")
local Restart = require("auto-session.restart")

local M = {}

---Share literal name completion across current and legacy commands.
local function complete_session(arg_lead, cmd_line, cursor_pos)
  return Lib.complete_session_for_dir(AutoSession.get_root_dir(), arg_lead, cmd_line, cursor_pos)
end

---Only purge a missing directory. A permissions error is not evidence of absence.
local function purge_orphaned_sessions()
  for _, session in ipairs(Lib.get_session_list(AutoSession.get_root_dir())) do
    if not session.legacy and not Lib.is_named_session(session.session_name) then
      -- A literal pipe in an existing POSIX path can look like a tag.
      local _, _, code = vim.uv.fs_stat(session.display_name_component)
      if code == "ENOENT" and vim.fn.has("win32") == 0 and session.display_name_component ~= session.session_name then
        _, _, code = vim.uv.fs_stat(session.session_name)
      end
      if code == "ENOENT" or code == "ENOTDIR" then
        AutoSession.delete_session_file(session.path, session.display_name)
      end
    end
  end
end

local function setup_dirchanged_autocmds()
  if not Config.cwd_change_handling then
    Lib.logger.debug("cwd_change_handling is disabled, skipping setting DirChangedPre and DirChanged autocmd handling")
    return
  end

  vim.api.nvim_create_autocmd("DirChangedPre", {
    callback = function()
      Lib.logger.debug("DirChangedPre")
      Lib.logger.debug({
        cwd = vim.fn.getcwd(-1, -1),
        ---@diagnostic disable-next-line: undefined-field
        target = vim.v.event.directory,
        ["changed window"] = tostring(vim.v.event.changed_window),
        scope = vim.v.event.scope,
      })

      -- A window switch can change the effective directory without a user
      -- :cd. Saving here could mix buffers from two projects.
      if vim.v.event.changed_window then
        return
      end

      if AutoSession.restore_in_progress or vim.g.SessionLoad then
        Lib.logger.debug("DirChangedPre: restore_in_progress/vim.g.SessionLoad is true, ignoring this event")
        -- A :cd inside a sourced layout belongs to the current restore.
        -- Running the outgoing hooks here would start a second transition.
        return
      end

      AutoSession.auto_save_session()
      AutoSession.run_cmds("pre_cwd_changed")

      -- A later save in the new directory must not follow an old manual name.
      vim.v.this_session = ""
    end,
    pattern = "global",
  })

  vim.api.nvim_create_autocmd("DirChanged", {
    callback = function()
      Lib.logger.debug("DirChanged")
      Lib.logger.debug("  cwd: " .. vim.fn.getcwd(-1, -1))
      Lib.logger.debug("  changed window: " .. tostring(vim.v.event.changed_window))
      Lib.logger.debug("  scope: " .. vim.v.event.scope)

      -- see above
      if vim.v.event.changed_window then
        return
      end

      if AutoSession.restore_in_progress or vim.g.SessionLoad then
        -- Mirror the DirChangedPre guard for the incoming side of :cd.
        Lib.logger.debug("DirChangedPre: restore_in_progress/vim.g.SessionLoad is true, ignoring this event")
        return
      end

      -- Restoring a terminal inside DirChanged can raise E474 for
      -- buftype=terminal. Let the directory transition finish first.
      vim.schedule(function()
        -- Saving a layout does not save edits. A restore wipes buffers,
        -- and a later exit could overwrite the incoming project instead.
        if
          Config.enabled
          and Config.auto_restore
          and Lib.has_modified_buffers()
          and AutoSession.session_exists_for_cwd()
        then
          Config.auto_save = false
          vim.notify(
            "Unsaved changes. Skipped directory restore and disabled autosave. "
              .. "Save your changes before :AutoSession restore and :AutoSession enable.",
            vim.log.levels.WARN
          )
          AutoSession.run_cmds("no_restore", false)
        else
          AutoSession.auto_restore_session()
        end
        AutoSession.run_cmds("post_cwd_changed")
      end)
    end,
    pattern = "global",
  })
end

local user_commands = {
  restart = function(arg)
    if arg then
      Lib.logger.error("AutoSession restart takes no arguments")
      return
    end
    AutoSession.restart()
  end,
  save = AutoSession.save_session,
  restore = AutoSession.restore_session,
  delete = AutoSession.delete_session,

  disable = AutoSession.disable_auto_save,
  enable = function()
    AutoSession.disable_auto_save(true)
  end,
  toggle = function()
    AutoSession.disable_auto_save(not Config.auto_save)
  end,

  purgeOrphaned = purge_orphaned_sessions,

  search = AutoSession.search,
  deletePicker = AutoSession.delete_picker,
}

local function user_command_completer(arg_lead, cmd_line, cursor_pos)
  -- Parse the command line to get the action
  local parts = vim.split(cmd_line, "%s+")
  local cmd = parts[2] -- First argument after command name

  -- If we're completing the action name itself
  if not cmd or #parts == 2 then
    local actions = {}
    for key, _ in pairs(user_commands) do
      if vim.startswith(key:lower(), arg_lead:lower()) then
        table.insert(actions, key)
      end
    end
    return actions
  end

  -- If we're completing arguments for specific actions, use old completers
  if cmd == "save" or cmd == "restore" or cmd == "delete" then
    return complete_session(arg_lead, cmd_line, cursor_pos)
  end

  -- No completion for other actions
  return {}
end

local function user_command_handler(args)
  local cmd = user_commands[args.fargs[1]]

  if cmd then
    -- A session name can include spaces. Truncating a delete to its first
    -- word could remove an unrelated layout.
    local name = #args.fargs > 1 and table.concat(args.fargs, " ", 2) or nil
    cmd(name)
  else
    Lib.logger.error("Command not found: " .. args.fargs[1])
  end
end

---@private
---Setup autocmds (VimEnter, VimLeavePre, DirChanged*) and user commands
function M.setup_autocmds()
  -- Check if the auto-session plugin has already been loaded to prevent loading it twice
  if vim.g.loaded_auto_session ~= nil then
    return
  end
  vim.g.in_pager_mode = false

  vim.api.nvim_create_user_command("AutoSession", function(args)
    user_command_handler(args)
  end, {
    complete = user_command_completer,
    nargs = "+",
    desc = "AutoSession command handler",
  })

  if Config.legacy_cmds then
    vim.api.nvim_create_user_command("SessionSave", function(args)
      vim.notify('"SessionSave" is deprecated.\nUse "AutoSession save" instead')
      AutoSession.save_session(args.args)
    end, {
      complete = complete_session,
      bang = true,
      nargs = "?",
      desc = "Save session using current working directory as the session name or an optional session name",
    })

    vim.api.nvim_create_user_command("SessionRestore", function(args)
      vim.notify('"SessionRestore" is deprecated.\nUse "AutoSession restore" instead')
      AutoSession.restore_session(args.args)
    end, {
      complete = complete_session,
      bang = true,
      nargs = "?",
      desc = "Restore session using current working directory as the session name or an optional session name",
    })

    vim.api.nvim_create_user_command("SessionDelete", function(args)
      vim.notify('"SessionDelete" is deprecated.\nUse "AutoSession delete" instead')
      AutoSession.delete_session(args.args)
    end, {
      complete = complete_session,
      bang = true,
      nargs = "*",
      desc = "Delete session using the current working directory as the session name or an optional session name",
    })

    vim.api.nvim_create_user_command("SessionDisableAutoSave", function(args)
      vim.notify('"SessionDisableAutoSave" is deprecated.\nUse "AutoSession disable" instead')
      AutoSession.disable_auto_save(args.bang)
    end, {
      bang = true,
      desc = "Disable autosave. Enable with a !",
    })

    vim.api.nvim_create_user_command("SessionToggleAutoSave", function()
      vim.notify('"SessionToggleAutoSave" is deprecated.\nUse "AutoSession toggle" instead')
      AutoSession.disable_auto_save(not Config.auto_save)
    end, {
      bang = true,
      desc = "Toggle autosave",
    })

    vim.api.nvim_create_user_command("SessionPurgeOrphaned", function()
      vim.notify('"SessionPurgeOrphaned" is deprecated.\nUse "AutoSession purgeOrphaned" instead')
      purge_orphaned_sessions()
    end, { desc = "Remove all orphaned sessions with no directory left" })

    vim.api.nvim_create_user_command("SessionSearch", function()
      vim.notify('"SessionSearch" is deprecated.\nUse "AutoSession search" instead')
      AutoSession.search()
    end, {
      desc = "Open a session picker",
    })

    vim.api.nvim_create_user_command("Autosession", function(args)
      if args.args:match("search") then
        vim.notify('"Autosession search" (lowercase "s") is deprecated.\nUse "AutoSession search" instead')
        AutoSession.search()
      elseif args.args:match("delete") then
        vim.notify('"Autosession delete" (lowercase "s") is deprecated.\nUse "AutoSession deletePicker" instead')
        AutoSession.delete_picker()
      end
    end, {
      complete = function(_, _, _)
        return { "search", "delete" }
      end,
      nargs = 1,
    })
  end

  local group = vim.api.nvim_create_augroup("auto_session_group", {})

  vim.api.nvim_create_autocmd({ "StdinReadPre" }, {
    group = group,
    pattern = "*",
    callback = function()
      vim.g.in_pager_mode = true
    end,
  })

  -- Used to track the Lazy window if we're delaying loading until it's dismissed
  local lazy_view_win = nil
  vim.api.nvim_create_autocmd({ "VimEnter" }, {
    group = group,
    pattern = "*",
    nested = true,
    callback = function()
      if vim.v.startreason == "restart" and Restart.supported() then
        return -- Plain :restart owns its temporary layout.
      end
      if vim.g.in_pager_mode then
        -- Don't auto restore session in pager mode
        Lib.logger.debug("In pager mode, skipping auto restore")
        AutoSession.run_cmds("no_restore")
        return
      end

      if not Config.lazy_support then
        AutoSession.start()
        return
      end

      -- Defer startup only while the lazy.nvim UI is actually visible.
      local ok, lazy_view = pcall(require, "lazy.view")
      if not ok then
        -- No Lazy, load as usual
        AutoSession.start()
        return
      end

      if not lazy_view.visible or not lazy_view.visible() or not lazy_view.view then
        -- Lazy isn't visible, load as usual
        Lib.logger.debug("Lazy is loaded, but not visible, will try to restore session")
        AutoSession.start()
        return
      end

      -- If the Lazy window is visible, hold onto it for later
      lazy_view_win = lazy_view.view.win
      Lib.logger.debug("Lazy window is still visible, waiting for it to close")
    end,
  })

  vim.api.nvim_create_autocmd({ "VimLeavePre" }, {
    group = group,
    pattern = "*",
    callback = function()
      if Restart.outgoing or (vim.v.exitreason == "restart" and Restart.supported()) then
        return
      end
      -- If we're in pager mode or we're in a subprocess, don't save on exit
      if not vim.g.in_pager_mode and not vim.env.NVIM then
        AutoSession.auto_save_session()
      end
    end,
  })

  -- Set a flag to indicate that the plugin has been loaded
  vim.g.loaded_auto_session = true

  if Config.lazy_support then
    -- Helper to delay loading the session if the Lazy.nvim window is open
    vim.api.nvim_create_autocmd("WinClosed", {
      callback = function(event)
        if vim.g.in_pager_mode or not lazy_view_win then
          return
        end

        if event.match ~= tostring(lazy_view_win) then
          -- A window was closed, but it wasn't Lazy's window so keep waiting
          Lib.logger.debug("A window was closed but it was not Lazy, keep waiting")
          return
        end

        Lib.logger.debug("Lazy window was closed, restore the session!")

        -- Clear lazy_view_win so we stop processing future WinClosed events
        lazy_view_win = nil
        -- Wait for the Lazy window to finish closing so it does not leave
        -- a blank buffer in the restored layout.
        vim.schedule(function()
          AutoSession.start()
        end)
      end,
    })
  end

  setup_dirchanged_autocmds()

  if Config.session_lens.load_on_setup then
    -- calling is_available will trigger loading the extension
    require("auto-session.pickers.telescope").is_available()
  end
end

return M
