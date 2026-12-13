local Lib = require("auto-session.lib")
local Config = require("auto-session.config")
local Storage = require("auto-session.storage")

local uv = vim.uv

-- Commands, autocmds and pickers converge here. The auto_* functions
-- apply policy before calling the same operations exposed to Lua users.
-- See docs/architecture.md for traces through this module and its helpers.
---@mod auto-session.api API
local AutoSession = {}

-- Capture argv before file explorers can rewrite it. A sourced session takes
-- over the workspace, so restore_session_file then drops these startup filters.
local launch_argv = nil
local saving = false
local checking_policy = false

-- A nonempty v:this_session alone cannot authorize automatic removal.
-- Remember the generation we actually published or opened, never a fresh
-- stat taken at exit when a different editor may already own the path.
local owned
local function remember(path, version)
  owned = version and { path = path, version = version } or nil
end

-- Capture the previous server while it is still our parent. A delayed
-- startup (for example, a plugin manager window) can outlive that process.
local restart_parent = vim.v.startreason == "restart!" and uv.os_getppid() or nil
local restart_pending = false

---Configure the plugin before VimEnter. Autocmds are registered only once.
---@param config? AutoSession.Config
function AutoSession.setup(config)
  if vim.fn.has("nvim-0.12") == 0 then
    error("auto-session requires Neovim 0.12 or newer", 2)
  end

  Config.setup(config)
  owned = nil
  Lib.logger.debug("Config at start of setup", tostring(Config))
  Config.check(Lib.logger)

  -- Validate the root dir here so it's always set up correctly
  AutoSession.get_root_dir()

  -- Don't load the global shada if we're managing shada per-session
  if Config.save_and_restore_shada then
    vim.o.shadafile = "NONE"
  end

  -- Set up single session mode if enabled
  if Config.single_session_mode then
    AutoSession.manually_named_session = true
    Lib.logger.debug("Single session mode enabled")
  end

  require("auto-session.autocmds").setup_autocmds()

  launch_argv = vim.fn.argv()
  Lib.logger.debug("Saving argv at setup: " .. vim.inspect(launch_argv))
end

local function normalize_session_path(path)
  if Config.resolve_symlinks then
    path = vim.fn.resolve(path)
  end

  return Lib.remove_trailing_separator(path)
end

local function get_current_dir_session_name()
  local cwd = vim.fn.getcwd(-1, -1)

  if Config.resolve_symlinks then
    return normalize_session_path(cwd)
  end

  return cwd
end

---Determines the session name based on current state and parameters
---@param legacy? boolean Whether to use legacy session name format
---@param use_cwd? boolean Whether to force using current working directory (ignoring manually named sessions)
---@return string session_name The determined session name for the given parameters and current state
local function get_session_name(legacy, use_cwd)
  -- Unnamed saves follow an active manual session. Directory lookups
  -- (including restore and delete without a name) explicitly bypass it.
  if not use_cwd and AutoSession.manually_named_session and vim.v.this_session and vim.v.this_session ~= "" then
    local session_name = Lib.escaped_session_path_to_session_name(vim.v.this_session)
    Lib.logger.debug("get_session_name - manually_named_session is true, session_name: " .. session_name)
    return session_name
  end

  local cwd = get_current_dir_session_name()
  local git_branch_name = Config.git_use_branch_name and Lib.get_git_branch_name(nil, Config.git_use_branch_name) or nil
  local custom_tag = Config.custom_session_tag and Config.custom_session_tag(cwd) or nil

  local session_name = Lib.combine_session_name_with_git_and_tag(cwd, git_branch_name, custom_tag, legacy)
  Lib.logger.debug("get_session_name, session_name: ", session_name)
  return session_name
end

local function is_enabled()
  return Config.enabled and not restart_pending
end

local function is_allowed_dirs_enabled()
  return not vim.tbl_isempty(Config.allowed_dirs or {})
end

local function is_auto_create_enabled()
  if type(Config.auto_create) ~= "function" then
    return Config.auto_create
  end

  local result = Config.auto_create()
  Lib.logger.debug("auto_create() returned: ", result)
  return result
end

local in_pager_mode = function()
  return vim.g.in_pager_mode == Lib._VIM_TRUE
end

---File arguments may opt into autosave without opting into startup restore.
---@param is_save boolean
---@return boolean
local function enabled_for_command_line_argv(is_save)
  is_save = is_save or false

  -- If no args (or launch_argv has been unset, allow restoring/saving)
  if not launch_argv then
    Lib.logger.debug("launch_argv is nil, saving/restoring enabled")
    return true
  end

  local argc = #launch_argv

  Lib.logger.debug("enabled_for_command_line_argv, launch_argv: " .. vim.inspect(launch_argv))

  if argc == 0 then
    -- Launched with no args, saving is enabled
    Lib.logger.debug("No arguments, saving/restoring enabled")
    return true
  end

  -- if Config.args_allow_single_directory = true, then enable session handling if only param is a directory
  if argc == 1 and vim.fn.isdirectory(launch_argv[1]) == Lib._VIM_TRUE and Config.args_allow_single_directory then
    -- Actual session will be loaded in auto_restore_session_at_vim_enter
    Lib.logger.debug("Allowing restore when launched with a single directory argument: " .. launch_argv[1])
    return true
  end

  if not Config.args_allow_files_auto_save then
    Lib.logger.debug("args_allow_files_auto_save is false, not enabling restoring/saving")
    return false
  end

  if not is_save then
    Lib.logger.debug("Not allowing restore when launched with argument")
    return false
  end

  if type(Config.args_allow_files_auto_save) == "function" then
    local ret = Config.args_allow_files_auto_save()
    Lib.logger.debug("args_allow_files_auto_save() returned: " .. vim.inspect(ret))
    return ret
  end

  Lib.logger.debug("Allowing possible save when launched with argument")
  return true
end

local in_headless_mode = function()
  -- Plenary runs a real headless editor. Only the test harness sets this.
  if vim.env.AUTOSESSION_UNIT_TESTING then
    return false
  end

  return not vim.tbl_contains(vim.v.argv, "--embed") and not next(vim.api.nvim_list_uis())
end

local auto_save = function()
  if in_pager_mode() or in_headless_mode() or not enabled_for_command_line_argv(true) then
    Lib.logger.debug("auto_save, pager, headless, or enabled_for_command_line_argv returned false")
    return false
  end

  return Config.auto_save
end

local auto_restore = function()
  if in_pager_mode() or in_headless_mode() or not enabled_for_command_line_argv(false) then
    return false
  end

  return Config.auto_restore
end

local function bypass_save_by_filetype()
  local filetypes_to_bypass = Config.bypass_save_filetypes or {}
  local windows = vim.api.nvim_list_wins()

  for _, current_window in ipairs(windows) do
    local buf = vim.api.nvim_win_get_buf(current_window)

    local buf_ft = vim.bo[buf].filetype

    local local_return = false
    for _, ft_to_bypass in ipairs(filetypes_to_bypass) do
      if buf_ft == ft_to_bypass then
        local_return = true
        break
      end
    end

    if local_return == false then
      Lib.logger.debug("bypass_save_by_filetype: false")
      return false
    end
  end

  Lib.logger.debug("bypass_save_by_filetype: true")
  return true
end

local function suppress_session(session_dir)
  local dirs = Config.suppressed_dirs or {}

  -- If session_dir is set, use that otherwise use cwd
  -- session_dir will be set when loading a session from a directory at launch (i.e. from argv)
  local cwd = session_dir or get_current_dir_session_name()

  if Lib.find_matching_directory(cwd, dirs) then
    Lib.logger.debug("suppress_session found a match, suppressing")
    return true
  end

  Lib.logger.debug("suppress_session didn't find a match, returning false")
  return false
end

local function is_allowed_dir()
  if not is_allowed_dirs_enabled() then
    return true
  end

  local dirs = Config.allowed_dirs or {}
  local cwd = get_current_dir_session_name()

  if Lib.find_matching_directory(cwd, dirs) then
    Lib.logger.debug("is_allowed_dir found a match, allowing")
    return true
  end

  Lib.logger.debug("is_allowed_dir didn't find a match, returning false")
  return false
end

---Encode a logical name as a basename, including the .vim extension.
---A missing name always means the directory here. Resolve manual saves first.
---@param session_name? string
---@param legacy? boolean Use the previous filename encoding for lookup
---@return string
local function get_session_file_name(session_name, legacy)
  if not session_name or session_name == "" then
    session_name = get_session_name(legacy, true) -- Use cwd to determine session name
    Lib.logger.debug("get_session_file_name no session_name, using name: " .. session_name)
  end

  local escaped_session_name
  if legacy then
    escaped_session_name = Lib.legacy_escape_session_name(session_name)
  else
    escaped_session_name = Lib.escape_session_name(session_name)
  end

  -- Always add extension to session name
  escaped_session_name = escaped_session_name .. ".vim"

  return escaped_session_name
end

local function auto_save_conditions_met()
  if not is_enabled() then
    Lib.logger.debug("auto_save_conditions_met: is_enabled() is false, returning false")
    return false
  end

  if not auto_save() then
    Lib.logger.debug("auto_save_conditions_met: auto_save() is false, returning false")
    return false
  end

  if suppress_session() then
    Lib.logger.debug("auto_save_conditions_met: suppress_session() is true, returning false")
    return false
  end

  if not is_allowed_dir() then
    Lib.logger.debug("auto_save_conditions_met: is_allowed_dir() is false, returning false")
    return false
  end

  if bypass_save_by_filetype() then
    Lib.logger.debug("auto_save_conditions_met: bypass_save_by_filetype() is true, returning false")
    return false
  end

  Lib.logger.debug("auto_save_conditions_met: returning true")
  return true
end

---Check current and legacy filenames for dashboard actions. A readable
---script can still fail validation when restored.
---@return boolean
function AutoSession.session_exists_for_cwd()
  local session_file = get_session_file_name(nil)
  if vim.fn.filereadable(AutoSession.get_root_dir() .. session_file) ~= 0 then
    return true
  end

  -- Check legacy sessions
  session_file = get_session_file_name(nil, true)
  return vim.fn.filereadable(AutoSession.get_root_dir() .. session_file) ~= 0
end

-- Only automatic cleanup supplies an expected generation. Explicit deletes
-- take their own snapshot of the file the user selected.
local function delete_session_file(session_path, session_name, expected)
  local path = vim.fn.fnamemodify(session_path, ":p")
  session_name = session_name or Lib.get_session_display_name(vim.fn.fnamemodify(path, ":t"))
  local ok, deleted = pcall(Storage.delete, path, function()
    AutoSession.run_cmds("pre_delete", session_name)
  end, expected)
  if not ok or not deleted then
    Lib.logger.error("Failed to delete session: " .. (ok and session_name or tostring(deleted)))
    return false
  end

  -- Only successful removal changes editor state. Match full paths so
  -- deleting the same basename in another session root is harmless.
  if Storage.is_active(path) then
    owned = nil
    vim.v.this_session = ""
    AutoSession.manually_named_session = false
    if Config.auto_save then
      Config.auto_save = false
      vim.notify("Auto saving disabled because the current session was deleted: " .. session_name)
    end
  end

  AutoSession.run_cmds("post_delete", session_name)
  vim.notify("Session deleted: " .. session_name)
  return true
end

---Apply filters, creation policy and empty-session cleanup before saving.
---@return boolean saved False also covers skipped saves and empty-session deletion.
function AutoSession.auto_save_session()
  if saving or checking_policy or AutoSession.restore_in_progress or not auto_save_conditions_met() then
    Lib.logger.debug("Auto save conditions not met")
    return false
  end

  -- If there's a manually named session, use that on exit instead of one named for cwd
  local current_session = nil

  if AutoSession.manually_named_session and vim.v.this_session ~= "" then
    current_session = Lib.escaped_session_path_to_session_name(vim.v.this_session)
    Lib.logger.debug("Using existing session name: " .. current_session)
  end

  if not is_auto_create_enabled() then
    local session_file_name = get_session_file_name(current_session)
    if vim.fn.filereadable(AutoSession.get_root_dir() .. session_file_name) == 0 then
      Lib.logger.debug("Create not enabled and no existing session, not creating session")
      return false
    end
  end

  -- Preparation hooks may close windows. Keep them out of the deletion
  -- path, while allowing a pure policy to veto either automatic action.
  local empty = (Config.should_autosave or Config.auto_delete_empty_sessions) and Lib.only_blank_buffers_left()
  if Config.should_autosave then
    checking_policy = true
    local ok, allowed = pcall(Config.should_autosave, current_session, empty)
    checking_policy = false
    if not ok then
      Lib.logger.error("should_autosave failed: " .. tostring(allowed))
    end
    if not ok or allowed ~= true then
      return false
    end
  end

  if Config.auto_delete_empty_sessions and empty then
    if owned then
      local path = vim.fn.fnamemodify(AutoSession.get_root_dir() .. get_session_file_name(current_session), ":p")
      if path == owned.path and Storage.is_active(path) and Storage.same_version(owned.version, uv.fs_lstat(path)) then
        delete_session_file(path, nil, owned.version)
      end
    end
    return false
  end

  -- Don't try to show a message as we're exiting
  return AutoSession.save_session(current_session, { show_message = false, is_autosave = true })
end

---@private
---Return the configured session directory, created on first access.
---@param with_trailing_separator? boolean Defaults to true
---@return string
function AutoSession.get_root_dir(with_trailing_separator)
  if with_trailing_separator == nil then
    with_trailing_separator = true
  end

  if not AutoSession.validated then
    Config.root_dir = Lib.validate_root_dir(Config.root_dir)
    Lib.logger.debug("Root dir set to: " .. Config.root_dir)
    AutoSession.validated = true
  end

  if with_trailing_separator then
    return Config.root_dir
  end

  return Lib.remove_trailing_separator(Config.root_dir)
end

---@private
---Get the hook commands from the config and run them
---@param hook_name string
---@param arg? any Optional argument for a lua hook function
---@param fail_fast? boolean
---@return table|nil Results of the commands
---@return boolean failed
function AutoSession.run_cmds(hook_name, arg, fail_fast)
  local cmds = Config[hook_name .. "_cmds"] --[[@as HookCmd[] ]]
  return Lib.run_hook_cmds(cmds, hook_name, arg, fail_fast)
end

---Copy a layout for a picker without inheriting or overwriting companions.
---@private
---@param source string
---@param name string
---@return boolean
function AutoSession.copy_session_file(source, name)
  if not name or name == "" then
    return false
  end
  local dest = AutoSession.get_root_dir() .. get_session_file_name(name)
  local ok, err = pcall(Storage.copy, source, dest)
  if not ok then
    Lib.logger.error("Cannot copy session: " .. tostring(err))
    return false
  end
  return true
end

---Collect commands and serialized data before changing the companion.
---A successful empty result removes stale commands from a previous save.
---@param session_path string Path to the primary script
---@param session_name string Logical name passed to collectors
---@param publication? table Atomic writer state for guarded replacement
---@return boolean
local function save_extra_cmds(session_path, session_name, publication)
  local data = AutoSession.run_cmds("save_extra", session_name, true)
  local extra_file = Storage.extra_path(session_path)

  -- A collector may return one multiline string or a list of commands.
  local data_to_write = Lib.flatten_table_and_split_strings(data)

  if Config.save_extra_data then
    local extra_data = Config.save_extra_data(session_name)
    if extra_data then
      -- %q quotes arbitrary data as Lua. Replace its backslash + literal
      -- newline escape so the entire command stays on one Vimscript line.
      local escaped_extra_data = string.format("%q", extra_data):gsub("\\\n", "\\n")
      table.insert(data_to_write, "lua require('auto-session').restore_extra_data(" .. escaped_extra_data .. ")")
    end
  end

  if publication then
    local function write(file)
      assert(vim.fn.writefile(data_to_write, file) == 0, "Cannot write " .. file)
    end
    require("auto-session.atomic").companion(publication, extra_file, #data_to_write > 0 and write or nil)
    return true
  end
  -- A hook may have created a neighboring layout since the preflight.
  local stat = uv.fs_lstat(extra_file)
  if stat and (stat.type ~= "file" or not Lib.is_extra_commands(extra_file)) then
    return false
  end
  if vim.tbl_isempty(data_to_write) then
    -- Remove stale commands from a previous save.
    return vim.fn.delete(extra_file) == 0 or not uv.fs_lstat(extra_file)
  end
  return vim.fn.writefile(data_to_write, extra_file) == 0
end

---@private
---Entry point used by generated x.vim files. Older saved layouts also call it.
---@param extra_data string
function AutoSession.restore_extra_data(extra_data)
  if Config.restore_extra_data then
    local session_name = Lib.escaped_session_path_to_session_name(vim.v.this_session)
    Config.restore_extra_data(session_name, extra_data)
  end
end

---Picker switch. A different directory key triggers a best-effort autosave.
---A false save result still allows the restore. Only the restore receives opts.
---@param session_name string
---@param opts? RestoreOpts
---@return boolean restored
function AutoSession.autosave_and_restore(session_name, opts)
  local cwd_session_name = Lib.escaped_session_name_to_session_name(get_session_file_name(nil))
  if cwd_session_name ~= session_name then
    Lib.logger.debug("Autosaving before restoring", { cwd = cwd_session_name, session_name = session_name })
    AutoSession.auto_save_session()
  else
    Lib.logger.debug("Not autosaving, cwd == session_name for: ", session_name)
  end

  return AutoSession.restore_session(session_name, opts)
end

-- Picker history records successful restores. Saving alone must not rotate
-- the alternate session, even when autosave runs during a picker switch.
local function write_to_session_control_json(session_file_name)
  local control_dir = Config.session_lens.session_control.control_dir
  local control_file = Config.session_lens.session_control.control_filename
  session_file_name = Lib.expand(session_file_name)

  if not control_dir or not control_file then
    Lib.logger.error("control_dir or control_file are nil", control_dir, control_file)
    return
  end

  -- expand the path
  control_dir = vim.fn.expand(control_dir)
  Lib.init_dir(control_dir)

  -- Get the full path
  local session_control_file_path = control_dir .. control_file

  -- Load existing data, if it exists
  local session_control = Lib.load_session_control_file(session_control_file_path)
  Lib.logger.debug("Loaded session control data: ", session_control)

  -- If there's existing data
  if session_control.current then
    if session_control.current == session_file_name then
      Lib.logger.debug(
        "Not writing to session control file, current is same as session_file_name: " .. session_file_name
      )
      return
    end
    session_control.alternate = session_control.current
  end

  session_control.current = session_file_name

  Lib.logger.debug("Saving session control", session_control)

  local json_to_save = vim.json.encode(session_control)

  vim.fn.writefile({ json_to_save }, session_control_file_path)
end

---Apply automatic restore policy. Startup owns the no_restore notification
---because it may try another candidate after this function returns false.
---@param session_name? string
---@param is_startup? boolean
---@return boolean restored
function AutoSession.auto_restore_session(session_name, is_startup)
  -- allowed_dirs restricts autosave. suppressed_dirs applies in both directions.
  if is_enabled() and auto_restore() and not suppress_session(session_name) then
    local opts = {
      show_message = Config.show_auto_restore_notif,
      is_autorestore = true,
      is_startup_autorestore = is_startup,
    }
    if AutoSession.restore_session(session_name, opts) then
      return true
    end
  end

  -- Because of the last session feature, startup calls no_restore hooks itself
  if not is_startup then
    AutoSession.run_cmds("no_restore", false)
  end
  return false
end

-- Run startup restore before queuing age-based cleanup in a libuv worker.
local function start()
  local did_auto_restore = AutoSession.auto_restore_session_at_vim_enter()

  if Config.purge_after_minutes then
    local dir, minutes = AutoSession.get_root_dir(), Config.purge_after_minutes
    local work = vim.uv.new_work(Lib.scan_expired, function(candidates)
      if not candidates then
        return
      end
      local expired = vim.json.decode(candidates --[[@as string]])
      -- Revalidate in small batches so an old session directory cannot
      -- monopolize the editor during startup.
      local first = 1
      local function purge_batch()
        local last = math.min(first + 15, #expired)
        local removed = Lib.purge_candidates(dir, minutes, vim.list_slice(expired, first, last))
        if #removed > 0 then
          Lib.logger.info(
            "Deleted old sessions:\n"
              .. table.concat(vim.tbl_map(Lib.escaped_session_name_to_session_name, removed), "\n")
          )
        end
        first = last + 1
        if first <= #expired then
          vim.schedule(purge_batch)
        end
      end
      if #expired > 0 then
        vim.schedule(purge_batch)
      end
    end)
    work:queue(dir, minutes)
  end

  return did_auto_restore
end

-- The previous server can still be waiting for our VimEnter to finish
-- before it runs VimLeavePre. Only wait from a scheduled callback, with
-- automatic saves suppressed until it is safe to read the outgoing save.
local function finish_restart(parent, timeout)
  local function exited()
    -- A Unix child can be reparented before the old PID is reaped.
    if uv.os_getppid() ~= parent then
      return true
    end
    -- Signal zero probes process existence without sending a signal.
    local _, _, code = uv.kill(parent, 0)
    return code == "ESRCH"
  end
  local ready = vim.wait(timeout, exited, 10, true)
  restart_pending = false
  if not Config.enabled then
    return
  end
  if not ready or Lib.has_modified_buffers() then
    Config.auto_save = false
    local reason = ready and "Unsaved changes" or "Could not confirm the previous editor exited"
    vim.notify(
      reason
        .. ". Skipped restart restore and disabled autosave. "
        .. "Check your session before :AutoSession restore and :AutoSession enable.",
      vim.log.levels.WARN
    )
    AutoSession.run_cmds("no_restore", true)
    return
  end
  start()
end

---@private
---Start once the UI is ready. A deferred restart returns before restoring.
---@return boolean restored
function AutoSession.start()
  if not is_enabled() then
    return false
  end
  local parent, timeout = restart_parent, Config.restart_wait_ms
  restart_parent = nil
  if parent and parent > 1 and timeout > 0 and auto_restore() then
    restart_pending = true
    vim.schedule(function()
      finish_restart(parent, timeout)
    end)
    return false
  end
  return start()
end

---@private
---A single directory argument targets that directory. With no arguments,
---try the current directory and, optionally, the most recent session.
---@return boolean restored
function AutoSession.auto_restore_session_at_vim_enter()
  local restore_allowed_for_argv = enabled_for_command_line_argv(false)

  -- Is there exactly one argument and is it a directory?
  if
    Config.args_allow_single_directory
    and launch_argv
    and #launch_argv == 1
    and vim.fn.isdirectory(launch_argv[1]) == Lib._VIM_TRUE
  then
    -- Get the full path of the directory and make sure it doesn't have a trailing path_separator
    -- to make sure we find the session
    local session_name = normalize_session_path(vim.fn.fnamemodify(launch_argv[1], ":p"))
    Lib.logger.debug("Launched with single directory, using as session_dir: " .. session_name)

    if Config.git_use_branch_name then
      -- Get the git branch for that directory, no legacy git name support
      local branch_name = Lib.get_git_branch_name(session_name, Config.git_use_branch_name)
      local custom_tag = Config.custom_session_tag and Config.custom_session_tag(session_name) or nil
      session_name = Lib.combine_session_name_with_git_and_tag(session_name, branch_name, custom_tag, false)
      Lib.logger.debug("git enabled, launch argument with potential git branch: " .. session_name)
    end

    if AutoSession.auto_restore_session(session_name, true) then
      return true
    end

    -- We failed to load a session for the other directory. Unless session name matches cwd, we don't
    -- want to enable autosaving since it might replace the session for the cwd
    if get_current_dir_session_name() ~= session_name then
      Lib.logger.debug("Not enabling autosave because launch argument didn't load session and doesn't match cwd")
      Config.auto_save = false
    end
  else
    if restore_allowed_for_argv and AutoSession.auto_restore_session(nil, true) then
      return true
    end

    -- Check to see if the last session feature is on
    if restore_allowed_for_argv and Config.auto_restore_last_session then
      Lib.logger.debug("Last session is enabled, checking for session")
      local last_session_name = Lib.get_latest_session(AutoSession.get_root_dir())
      if last_session_name then
        Lib.logger.debug("Found last session: " .. last_session_name)
        if AutoSession.auto_restore_session(last_session_name, true) then
          return true
        end
      end
      Lib.logger.debug("Failed to load last session")
    end
  end

  -- No session was restored, dispatch no-restore hook
  Lib.logger.debug("No session restored, call no_restore hooks")
  AutoSession.run_cmds("no_restore", true)

  return false
end

---@class SaveOpts
---@field show_message? boolean Show a success notification (default true)
---@field is_autosave? boolean Honor pre_save vetoes for automatic saves

-- Hook errors abort the save. A false result only vetoes automatic work.
local function prepare_save(name, automatic)
  if automatic then
    local results = AutoSession.run_cmds("pre_autosave", name, true)
    if vim.tbl_contains(results or {}, false) then
      return false
    end
    if Config.close_unsupported_windows then
      Lib.close_unsupported_windows(Config.close_unsupported_windows)
    end
  end
  Lib.close_ignored_filetypes(Config.close_filetypes_on_save)
  local results = AutoSession.run_cmds("pre_save", name, true)
  return not automatic or not vim.tbl_contains(results or {}, false)
end

local function save(ctx, opts)
  local dir = Lib.validate_root_dir(AutoSession.get_root_dir())
  if not ctx.name or ctx.name == "" then
    ctx.name = get_session_name()
  end
  local name = ctx.name
  local filename = get_session_file_name(name)
  local path = vim.fn.fnamemodify(dir .. filename, ":p")
  ctx.path = path
  assert(not Storage.conflicting_layout(path), "Session name conflicts with an extra-command file: " .. path)
  local options = type(Config.atomic_save) == "table" and Config.atomic_save or {}
  if Config.atomic_save then
    -- Reject an unsafe destination before window cleanup. Publication
    -- checks again under the lock after arbitrary hooks have run.
    require("auto-session.atomic").check_destination(path, options)
  end
  local manual = Config.single_session_mode or filename ~= get_session_file_name(nil)
  if not prepare_save(name, ctx.is_autosave) then
    return false
  end

  -- The main script can succeed even if a companion fails afterwards.
  local version
  local function companions(publication)
    -- Atomic publication captured the version inside its lock. For direct
    -- writes, snapshot before running any user collectors.
    version = publication and publication.version or uv.fs_stat(path)
    if Config.save_and_restore_shada then
      local function write(file)
        vim.cmd("wshada! " .. Lib.escape_string_for_vim(file))
      end
      if publication then
        require("auto-session.atomic").companion(publication, path .. ".shada", write)
      else
        write(path .. ".shada")
      end
    end
    return save_extra_cmds(path, name, publication)
  end

  if manual or AutoSession.manually_named_session then
    AutoSession.manually_named_session = manual
  end
  if Config.atomic_save then
    local metadata = {}
    for _, item in ipairs(Config.companion_files or {}) do
      local policy = item.clear_on_save
      metadata[item.suffix] = policy == true or (type(policy) == "function" and policy(name) == true)
    end
    local ok, published, err = require("auto-session.atomic").save(path, options, metadata, companions)
    ctx.published = published
    if not ok then
      error(err, 0)
    end
  else
    -- Direct saves retain the original argument-list behavior.
    vim.cmd("%argdelete")
    vim.cmd("mks! " .. Lib.escape_string_for_vim(path))
    ctx.published = true
    assert(companions(), "Cannot update extra commands for " .. path)
  end

  remember(path, version)
  AutoSession.run_cmds("post_save", name)
  if opts.show_message ~= false then
    vim.notify("Saved session: " .. Lib.get_session_display_name(filename))
  end
  return true
end

---Run a short synchronous update inside an atomic SessionWritePost.
---Never wait for input or start another session operation in this callback.
---@param callback fun(path:string)
---@return boolean? ran True on success, false if superseded or failed, nil outside a managed post event
function AutoSession.with_current_save(callback)
  return require("auto-session.atomic").with_current_save(callback)
end

---Save the given name, active manual session or current directory, in that order.
---Keep the guard through completion so callbacks cannot start a second save.
---@param session_name? string Logical name without filename encoding
---@param opts? SaveOpts
---@return boolean saved
function AutoSession.save_session(session_name, opts)
  if saving then
    return false
  end
  saving = true
  opts = opts or {}
  local previous, manual = vim.v.this_session, AutoSession.manually_named_session
  local ctx = { name = session_name, is_autosave = opts.is_autosave == true, published = false }
  local ok, result = pcall(save, ctx, opts)
  if not ok or not result then
    if not ctx.published then
      AutoSession.manually_named_session = manual
      vim.v.this_session = previous
    end
    ctx.reason = ok and "veto" or "error"
    if not ok then
      ctx.error = tostring(result)
    end
    -- Keep the failure hook's original shape and isolate its mutations
    -- from observers of the final result.
    AutoSession.run_cmds("save_failed", vim.deepcopy(ctx))
  else
    ctx.reason = "success"
  end
  ctx.success = ctx.reason == "success"
  AutoSession.run_cmds("save_complete", ctx)
  saving = false
  if not ok then
    local message = ctx.published and "Session script saved, but follow-up failed: " or "Failed to save session: "
    Lib.logger.error(message .. tostring(result))
    return false
  end
  return result
end

---@class RestoreOpts
---@field show_message? boolean Show restore notifications (default true)
---@field is_autorestore? boolean Honor pre_restore vetoes for automatic restores
---@field is_startup_autorestore? boolean Skip LSP shutdown during startup

---Load the given logical name or the current directory. A legacy match
---can be renamed before restore_session_file sources the script.
---@param session_name? string
---@param opts? RestoreOpts
---@return boolean restored
function AutoSession.restore_session(session_name, opts)
  local session_dir = AutoSession.get_root_dir()
  Lib.logger.debug("restore_session start", { session_dir, session_name })
  opts = opts or {}
  -- Canonicalize and create session_dir if needed
  session_dir = Lib.validate_root_dir(session_dir)
  Lib.logger.debug("restore_session validated session_dir: ", session_dir)

  local escaped_session_name = get_session_file_name(session_name)

  Lib.logger.debug("restore_session escaped session name: " .. escaped_session_name)

  local session_path = session_dir .. escaped_session_name

  if vim.fn.filereadable(session_path) ~= 1 then
    Lib.logger.debug("restore_session session does not exist: " .. session_path)

    -- The old Windows format used dashes for path separators. A literal
    -- dash in a legacy name makes the original path ambiguous.
    local legacy_escaped_session_name = get_session_file_name(session_name, true)
    local legacy_session_path = session_dir .. legacy_escaped_session_name

    if vim.fn.filereadable(legacy_session_path) ~= 1 then
      if opts.show_message == nil or opts.show_message then
        vim.notify("Could not restore session: " .. Lib.get_session_display_name(escaped_session_name))
      end
      return false
    end

    if
      Storage.conflicting_layout(session_path)
      or Storage.conflicting_layout(legacy_session_path)
      or not Lib.is_complete_session(legacy_session_path)
    then
      Lib.logger.error("Refusing to migrate incomplete or overlapping session files: " .. legacy_session_path)
      return false
    end
    Lib.logger.debug("restore_session renaming legacy session: " .. legacy_escaped_session_name)
    ---@diagnostic disable-next-line: undefined-field
    if not uv.fs_rename(legacy_session_path, session_path) then
      Lib.logger.debug(
        "restore_session rename failed!",
        { session_path = session_path, legacy_session_path = legacy_session_path }
      )
      return false
    end

    -- Check for user commands
    local legacy_user_commands_path = Storage.extra_path(legacy_session_path)
    local user_commands_path = Storage.extra_path(session_path)

    -- Keep an existing destination and never migrate a neighboring layout.
    if Lib.is_extra_commands(legacy_user_commands_path) then
      if vim.fn.filereadable(user_commands_path) == 0 then
        Lib.logger.debug("restore_session Renaming legacy user commands" .. legacy_user_commands_path)
        uv.fs_rename(legacy_user_commands_path, user_commands_path)
      end
    end
  end

  local previous = AutoSession.manually_named_session
  AutoSession.manually_named_session = Config.single_session_mode
    or (session_name ~= nil and escaped_session_name ~= get_session_file_name(nil))
  local restored = AutoSession.restore_session_file(session_path, opts)
  if not restored then
    AutoSession.manually_named_session = previous
  end
  return restored
end

---Tolerate known fold and help errors. Other source errors disable autosave
---so a partially restored layout cannot replace the saved session on exit.
---@param error_msg string
---@return boolean keep_auto_save
function AutoSession.default_restore_error_handler(error_msg)
  -- Ignore fold errors as discussed in https://github.com/rmagatti/auto-session/issues/409
  if error_msg then
    if string.find(error_msg, "E490: No fold found") or string.find(error_msg, "E16: Invalid range") then
      Lib.logger.debug("Ignoring fold error on restore")
      return true
    elseif string.find(error_msg, "Vim(help):E661", 1, true) then
      Lib.logger.debug("Ignoring help error on restore")
      return true
    end
  end

  Lib.logger.error([[
Error restoring session, disabling auto save.
Error: ]] .. error_msg)
  return false
end

-- :silent can accept the default answer to a confirmation prompt. When
-- re-editing a preserved draft this would write it to disk without asking.
local function source_session(cmd)
  local protect = vim.o.confirm and Lib.has_modified_buffers()
  if protect then
    vim.o.confirm = false
  end
  ---@diagnostic disable-next-line: param-type-not-match
  local ok, result = pcall(vim.cmd, cmd)
  if protect then
    vim.o.confirm = true
  end
  return ok, result
end

---Restores a session from a specific file
---@param session_path string The session file to load
---@param opts? RestoreOpts|nil restore options
---@return boolean Was a session restored
function AutoSession.restore_session_file(session_path, opts)
  session_path = vim.fn.fnamemodify(session_path, ":p")
  local version = uv.fs_stat(session_path)
  -- Validate before hooks, LSP shutdown or clearing windows. An empty file
  -- can be sourced successfully and still destroy the user's layout.
  if not Lib.is_complete_session(session_path) then
    Lib.logger.error("Refusing to restore an incomplete or unreadable session: " .. session_path)
    return false
  end
  if vim.endswith(session_path, ".vim") and Storage.conflicting_layout(session_path) then
    Lib.logger.error("Cannot restore a layout that overlaps an extra-command file: " .. session_path)
    return false
  end
  Lib.logger.debug("restore_session_file restoring session from: " .. session_path)
  opts = opts or {}

  local session_name = Lib.get_session_display_name(vim.fn.fnamemodify(session_path, ":t"))
  local results = AutoSession.run_cmds("pre_restore", session_name) or {}

  -- If this is an auto-restore and a pre_restore hook returned false
  -- then abort restoring the session
  if opts.is_autorestore then
    Lib.logger.debug("pre_restore results:", results)
    for _, result in ipairs(results) do
      if result == false then
        Lib.logger.debug("pre_restore hook returned false, will not auto-restore", results)
        vim.notify("Not auto-restoring session because a pre_restore hook returned false")
        return false
      end
    end
  end

  -- Stop any language servers if config is set but don't do
  -- this on startup as it causes a perceptible delay (and we
  -- know there aren't any language servers anyway)
  if not opts.is_startup_autorestore then
    if Config.lsp_stop_on_restore then
      if type(Config.lsp_stop_on_restore) == "function" then
        Config.lsp_stop_on_restore()
      else
        local clients = vim.lsp.get_clients()
        if #clients > 0 then
          for _, client in ipairs(clients) do
            client:stop()
          end
        end
      end
    end
  end
  -- Keep the filesystem path literal. Only Ex arguments need fnameescape.
  local vim_session_path = Lib.escape_string_for_vim(session_path)
  local cmd = "source " .. vim_session_path

  -- Sourcing a layout can run :cd. Suppress recursive save/restore even
  -- for custom scripts that never set Neovim's g:SessionLoad marker.
  AutoSession.restore_in_progress = true

  if Config.git_auto_restore_on_branch_change then
    require("auto-session.git").stop_watcher()
  end

  -- Clear the buffers and jumps
  Lib.conditional_buffer_wipeout(Config.preserve_buffer_on_restore)
  vim.cmd("silent clearjumps")

  -- Read shada (if enabled)
  if Config.save_and_restore_shada then
    local shada_file = session_path .. ".shada"
    if vim.fn.filereadable(shada_file) == 1 then
      Lib.logger.debug("reading shada")
      vim.cmd("rshada! " .. vim_session_path .. ".shada")
    end
  end

  local success, result = source_session("silent " .. cmd)

  -- A silent! retry may recover part of the layout. Keep the original
  -- failure for the error handler, which decides whether autosave is safe.
  if not success and Config.continue_restore_on_error then
    Lib.conditional_buffer_wipeout(Config.preserve_buffer_on_restore)
    vim.cmd("silent clearjumps")

    source_session("silent! " .. cmd)
  end

  if Config.single_session_mode then
    -- Maintain manually named session flag when restoring in single session mode
    AutoSession.manually_named_session = true
  end

  AutoSession.restore_in_progress = false

  -- Clear any saved command line args since we don't need them anymore
  launch_argv = nil

  if not success then
    ---@cast result string
    ---@type fun(error_msg:string): keep_auto_save:boolean
    local error_handler = type(Config.restore_error_handler) == "function" and Config.restore_error_handler
      or AutoSession.default_restore_error_handler
    if not error_handler(result) then
      Lib.logger.debug("Error while restoring, disabling autosave")
      Config.auto_save = false
      return false
    end
  end

  Lib.logger.debug("Restored session: " .. session_name)
  if opts.show_message == nil or opts.show_message then
    vim.notify("Restored session: " .. session_name)
  end

  if Config.git_use_branch_name and Config.git_auto_restore_on_branch_change then
    -- start watching for branch changes
    require("auto-session.git").start_watcher(get_current_dir_session_name(), ".git/HEAD")
  end

  remember(session_path, version)
  AutoSession.run_cmds("post_restore", session_name)

  write_to_session_control_json(session_path)
  return true
end

---Delete the named or current-directory session, including legacy filenames.
---@param session_name? string
---@return boolean deleted Whether the primary script was removed
function AutoSession.delete_session(session_name)
  local session_dir = AutoSession.get_root_dir()
  Lib.logger.debug("delete_session start", { session_dir, session_name })

  -- Canonicalize and create session_dir if needed
  session_dir = Lib.validate_root_dir(session_dir)
  Lib.logger.debug("delete_session validated session_dir ", session_dir)

  local escaped_session_name = get_session_file_name(session_name)

  Lib.logger.debug("delete_session escaped session name: " .. escaped_session_name)

  local session_path = session_dir .. escaped_session_name

  if vim.fn.filereadable(session_path) ~= 1 then
    Lib.logger.debug("delete_session session does not exist: " .. session_path)

    -- Check for a legacy session to delete
    local legacy_escaped_session_name = get_session_file_name(session_name, true)
    local legacy_session_path = session_dir .. legacy_escaped_session_name

    if vim.fn.filereadable(legacy_session_path) ~= 1 then
      vim.notify("Session does not exist: " .. Lib.get_session_display_name(escaped_session_name))
      return false
    end
    Lib.logger.debug("delete_session using legacy session: " .. legacy_escaped_session_name)
    session_path = legacy_session_path
  end

  -- session_name could be nil, so get name from escaped_session_name
  return AutoSession.delete_session_file(session_path, Lib.get_session_display_name(escaped_session_name))
end

---Delete a session file and its unchanged companions.
---@param session_path string The filename to delete
---@param session_name? string Display name for hooks and messages
---@return boolean # Whether the primary script was deleted
function AutoSession.delete_session_file(session_path, session_name)
  return delete_session_file(session_path, session_name)
end

---Disables autosave. Enables autosave if enable is true
---@param enable? boolean Optional parameter to enable autosaving
---@return boolean # Whether autosaving is enabled or not
function AutoSession.disable_auto_save(enable)
  Config.auto_save = enable or false
  if Config.auto_save then
    vim.notify("Session auto-save enabled")
  else
    vim.notify("Session auto-save disabled")
  end
  return Config.auto_save
end

---Open a session search picker
function AutoSession.search()
  require("auto-session.pickers").open_session_picker()
end

---Open a session delete picker
function AutoSession.delete_picker()
  require("auto-session.pickers.select").open_delete_picker()
end

-- Deprecated Lua entry points for existing configurations. New callers
-- should use the snake_case functions above. See tests/legacy_api_spec.lua.

function AutoSession.SaveSession(session_name, show_message)
  vim.notify("SaveSession() is deprecated, use save_session()")
  return AutoSession.save_session(session_name, { show_message = show_message })
end

function AutoSession.RestoreSession(session_name, opts)
  vim.notify("RestoreSession() is deprecated, use restore_session()")
  return AutoSession.restore_session(session_name, opts)
end

function AutoSession.RestoreSessionFile(session_path, opts)
  vim.notify("RestoreSessionFile() is deprecated, use restore_session_file()")
  return AutoSession.restore_session_file(session_path, opts)
end

function AutoSession.DeleteSession(session_name)
  vim.notify("DeleteSession() is deprecated, use delete_session()")
  return AutoSession.delete_session(session_name)
end

function AutoSession.DeleteSessionFile(session_path, session_name)
  vim.notify("DeleteSessionFile() is deprecated, use delete_session_file()")
  return AutoSession.delete_session_file(session_path, session_name)
end

function AutoSession.DisableAutoSave(enable)
  vim.notify("DisableAutoSave() is deprecated, use disable_auto_save()")
  return AutoSession.disable_auto_save(enable)
end

function AutoSession.AutoSaveSession()
  vim.notify("AutoSaveSession() is deprecated, use auto_save_session()")
  return AutoSession.auto_save_session()
end

function AutoSession.AutoRestoreSession(session_name, is_startup)
  vim.notify("AutoRestoreSession() is deprecated, use auto_restore_session()")
  return AutoSession.auto_restore_session(session_name, is_startup)
end

return AutoSession
