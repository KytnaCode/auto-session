local Lib = require("auto-session.lib")
local Config = require("auto-session.config")

local uv = vim.uv

----------- Setup ----------

---@mod auto-session.api API
local AutoSession = {}

---Tracks the arguments nvim was launched with. Will be set to nil if a session is restored
local launch_argv = nil

---Setup function for AutoSession
---@param config AutoSession.Config|nil Config for auto session
function AutoSession.setup(config)
  if vim.fn.has("nvim-0.12") == 0 then
    error("auto-session requires Neovim 0.12 or newer", 2)
  end

  Config.setup(config)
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

  -- save argv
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
  -- Sometimes we want to see what the default session name would be for the cwd, so
  -- if this flag is set, we should ignore the manually named session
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
  return Config.enabled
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

---Returns whether Auto restoring / saving is enabled for the args nvim was launched with
---@param is_save boolean Is this being called during saving or restoring
---@return boolean Whether to allow saving/restoring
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
  -- Allow testing in headless mode
  -- In theory, we could mock out vim.api.nvim_list_uis but that was causing
  -- downstream issues with nvim_list_wins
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

---Gets the file name for a session name.
---If no filename is passed it, will generate one using the cwd and, if enabled, the git
---branchname.
---@param session_name string|nil The session name to use or nil
---@param legacy? boolean Generate a legacy filename (default: false)
---@return string Returns the escaped version of the name with .vim appended.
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

---Quickly checks if a session file exists for the current working directory.
---This is useful for starter plugins which don't want to display 'restore session'
---unless a session for the current working directory exists.
---@return boolean True if a session exists for the cwd
function AutoSession.session_exists_for_cwd()
  local session_file = get_session_file_name(nil)
  if vim.fn.filereadable(AutoSession.get_root_dir() .. session_file) ~= 0 then
    return true
  end

  -- Check legacy sessions
  session_file = get_session_file_name(nil, true)
  return vim.fn.filereadable(AutoSession.get_root_dir() .. session_file) ~= 0
end

---Function called by auto_session to trigger auto_saving sessions, for example on VimExit events.
---@return boolean True if a session was saved
function AutoSession.auto_save_session()
  if not auto_save_conditions_met() then
    Lib.logger.debug("Auto save conditions not met")
    return false
  end

  -- If there's a manually named session, use that on exit instead of one named for cwd
  local current_session = nil

  if AutoSession.manually_named_session then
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

  if Config.auto_delete_empty_sessions and Lib.only_blank_buffers_left() then
    -- don't auto-delete the session unless we actually loaded a session
    if vim.v.this_session ~= "" then
      AutoSession.delete_session(current_session)
    end
    return false
  end

  if Config.close_unsupported_windows then
    -- Wrap in pcall in case there's an error while trying to close windows
    local success, result = pcall(Lib.close_unsupported_windows, Config.close_unsupported_windows)
    if not success then
      Lib.logger.debug("Error closing unsupported windows: " .. result)
    end
  end

  -- Don't try to show a message as we're exiting
  return AutoSession.save_session(current_session, { show_message = false, is_autosave = true })
end

---@private
---Gets the root directory of where to save the sessions.
---By default this resolves to `vim.fn.stdpath "data" .. "/sessions/"`
---@param with_trailing_separator? boolean whether to include the trailing separator. A few places (e.g. telescope picker) don't expect a trailing separator (Defaults to true)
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
---@return table|nil Results of the commands
---@return boolean failed
function AutoSession.run_cmds(hook_name, arg)
  local cmds = Config[hook_name .. "_cmds"] --[[@as HookCmd[] ]]
  return Lib.run_hook_cmds(cmds, hook_name, arg)
end

-- Neovim automatically sources <stem>x.vim after <stem>.vim. A second
-- layout in that slot would overwrite the first layout during restore.
local function extra_path(path)
  return (path:gsub("%.vim$", "x.vim"))
end

local function is_command_file(path)
  return vim.endswith(path, "x.vim") and uv.fs_lstat(path) ~= nil and not Lib.is_native_session(path)
end

local function conflicting_layout(path)
  local extra = extra_path(path)
  if is_command_file(path) or Lib.is_native_session(extra) then
    return true
  end
  if vim.endswith(path, "x.vim") then
    local owner = path:gsub("x%.vim$", ".vim")
    return Lib.is_session_file(owner)
  end
  return false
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
  if conflicting_layout(dest) or uv.fs_lstat(extra_path(dest)) or uv.fs_lstat(dest .. ".shada") then
    Lib.logger.error("Session name conflicts with an existing session or companion: " .. name)
    return false
  end

  -- Check for an existing destination as part of the copy, even if another
  -- editor created it while the prompt was open.
  local ok, err = uv.fs_copyfile(source, dest, { excl = true })
  if not ok then
    Lib.logger.error("Cannot copy session: " .. tostring(err))
    return false
  end
  return true
end

---Calls a hook to get any user/extra commands and if any, saves them to *x.vim
---@param session_path string The path of the session file to save the extra params for
---@param session_name string The name of the session being saved
---@param check_current? fun()
---@return boolean True if extra commands were written or no stale file remains
local function save_extra_cmds(session_path, session_name, check_current)
  local data, failed = AutoSession.run_cmds("save_extra", session_name)
  if failed then
    -- A failed collector must not replace good commands with partial output.
    return false
  end
  local extra_file = extra_path(session_path)

  -- data is a table of strings or tables, one for each hook function
  -- need to combine them all here into a single table of strings
  local data_to_write = Lib.flatten_table_and_split_strings(data)

  -- get any extra data to save
  if Config.save_extra_data then
    local extra_data = Config.save_extra_data(session_name)
    if extra_data then
      -- %q quotes arbitrary data as Lua. Replace its backslash + literal
      -- newline escape so the entire command stays on one Vimscript line.
      local escaped_extra_data = string.format("%q", extra_data):gsub("\\\n", "\\n")
      table.insert(data_to_write, "lua require('auto-session').restore_extra_data(" .. escaped_extra_data .. ")")
    end
  end

  if check_current then
    check_current()
  end
  -- A hook may have created a neighboring layout since the preflight.
  local stat = uv.fs_lstat(extra_file)
  if stat and (stat.type ~= "file" or Lib.is_native_session(extra_file) ~= false) then
    return false
  end
  if vim.tbl_isempty(data_to_write) then
    -- Remove stale commands from a previous save.
    return vim.fn.delete(extra_file) == 0 or not uv.fs_lstat(extra_file)
  end
  return vim.fn.writefile(data_to_write, extra_file) == 0
end

---@private
---Restores extra data saved to the extra cmds file. Should only be called by nvim
---when reading the extra cmds file. Should not be called manually
---@param extra_data any
function AutoSession.restore_extra_data(extra_data)
  if Config.restore_extra_data then
    local session_name = Lib.escaped_session_path_to_session_name(vim.v.this_session)
    Config.restore_extra_data(session_name, extra_data)
  end
end

---Autosave before switching to a different session. Restore options apply
---only to the selected session, never to the outgoing save.
---@param session_name string
---@param opts? RestoreOpts
---@return boolean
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

---Function called by AutoSession when automatically restoring a session. Calls
---no_restore only if not in startup mode as startup may try to restore
---several different ways
---@param session_name? string An optional session to load
---@param is_startup? boolean|nil Is this autorestore happening on startup
---@return boolean boolean returns whether restoring the session was successful or not.
function AutoSession.auto_restore_session(session_name, is_startup)
  -- WARN: should this be checking is_allowed_dir as well?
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

---@private
---Called at VimEnter to start AutoSession
---Will call auto_restore_session_at_vim_enter and also purge sessions (if enabled)
---@return boolean # Was a session restored
function AutoSession.start()
  if not Config.enabled then
    return false
  end

  local did_auto_restore = AutoSession.auto_restore_session_at_vim_enter()

  if Config.purge_after_minutes then
    local work = vim.uv.new_work(Lib.purge_old_sessions, function(purged_sessions_json)
      vim.schedule(function()
        local purged_sessions = vim.json.decode(purged_sessions_json --[[@as string]])
        if not vim.tbl_isempty(purged_sessions) then
          Lib.logger.info(
            "Deleted old sessions:\n"
              .. table.concat(vim.tbl_map(Lib.escaped_session_name_to_session_name, purged_sessions), "\n")
          )
        end
      end)
    end)
    work:queue(AutoSession.get_root_dir(), Config.purge_after_minutes)
  end

  return did_auto_restore
end

---@private
---Called at VimEnter (after Lazy is done) to see if we should automatically restore a session
---If launched with a single directory parameter and Config.args_allow_single_directory is true, pass
---that in as the session_dir. Handles both 'nvim .' and 'nvim some/dir'
---Also make sure to call no_restore if no session was restored
---@return boolean # Was a session restored
function AutoSession.auto_restore_session_at_vim_enter()
  -- launch_argv is captured during setup as that happens before `VimEnter` which
  -- is important because some plugins (.e.g. NvimTree) rewrite the arguments before
  -- we get to see them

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
---@field show_message boolean|nil Should messages be shown
---@field is_autosave boolean|nil True if this is part of an auto-save

---Saves a session to the dir specified in the config. If no optional
---session name is passed in, it uses the cwd as the session name
---@param session_name? string|nil Optional session name
---@param opts? SaveOpts save options
---@return boolean
function AutoSession.save_session(session_name, opts)
  opts = opts or {}
  local session_dir = AutoSession.get_root_dir()
  Lib.logger.debug("save_session start", { session_dir, session_name, opts })

  -- Canonicalize and create session_dir if needed
  session_dir = Lib.validate_root_dir(session_dir)
  Lib.logger.debug("save_session validated session_dir: ", session_dir)

  if not session_name or session_name == "" then
    -- If no session name is passed in, retrieve the current session name
    session_name = get_session_name()
    Lib.logger.debug("save_session no session_name, using: " .. session_name)
  end

  local escaped_session_name = get_session_file_name(session_name)

  Lib.logger.debug("save_session escaped session name: " .. escaped_session_name)

  local session_path = session_dir .. escaped_session_name
  if conflicting_layout(session_path) then
    Lib.logger.error("Session name conflicts with an extra-command file: " .. session_path)
    return false
  end

  local was_manual = AutoSession.manually_named_session
  -- If we have a current session name and it's different than the one for
  -- the cwd, we know it's a manually named session. We track that so we
  -- can write to that session on exit
  if session_name then
    local cwd_escaped_session_name = get_session_file_name(nil)

    if escaped_session_name ~= cwd_escaped_session_name then
      AutoSession.manually_named_session = true
      Lib.logger.debug("Session is manually named")
    end
  end

  Lib.close_ignored_filetypes(Config.close_filetypes_on_save)

  local results = AutoSession.run_cmds("pre_save", session_name) or {}

  if opts.is_autosave then
    Lib.logger.debug("pre_save results:", results)
    for _, result in ipairs(results) do
      if result == false then
        Lib.logger.debug("pre_save hook returned false, will not auto-save", results)
        AutoSession.manually_named_session = was_manual
        vim.notify("Not auto-saving session because a pre_save hook returned false")
        return false
      end
    end
  end

  Lib.logger.debug("save_session writing session to: " .. session_path)
  local function companions(check_current)
    if Config.save_and_restore_shada then
      vim.cmd("wshada! " .. Lib.escape_string_for_vim(session_path) .. ".shada")
    end
    return save_extra_cmds(session_path, session_name, check_current)
  end

  if Config.atomic_save then
    session_path = vim.fn.fnamemodify(session_path, ":p")
    local ok, published, err = require("auto-session.atomic").save(session_path, companions)
    if not ok then
      if published then
        Lib.logger.error("Session script saved, but follow-up failed: " .. tostring(err))
      else
        AutoSession.manually_named_session = was_manual
        Lib.logger.error("Failed to save session: " .. tostring(err))
      end
      return false
    end
  else
    -- Avoid adding closed buffers back through argadd on restore.
    vim.cmd("%argdelete")
    vim.cmd("mks! " .. Lib.escape_string_for_vim(session_path))
    if not companions() then
      Lib.logger.error("Session script saved, but updating extra commands failed: " .. session_path)
      return false
    end
  end

  AutoSession.run_cmds("post_save", session_name)

  -- session_name might be nil (e.g. when using cwd), unescape escaped_session_name instead
  Lib.logger.debug("Saved session: " .. Lib.unescape_session_name(escaped_session_name))
  if opts.show_message == nil or opts.show_message then
    vim.notify("Saved session: " .. Lib.get_session_display_name(escaped_session_name))
  end

  return true
end

---@class RestoreOpts
---@field show_message boolean|nil Should messages be shown
---@field is_autorestore boolean|nil True if this is part of an auto-restore (startup, cwd, git)
---@field is_startup_autorestore boolean|nil True if this is specifically a startup auto-restore

---Restores a session from the passed in directory. If no optional session name
---is passed in, it uses the cwd as the session name
---@param session_name? string|nil Optional session name
---@param opts? RestoreOpts|nil restore options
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

    -- NOTE: This won't work for legacy window session names containing dashes because
    -- information was lost (i.e. was the dash part of the original path or was it
    -- a path separator).
    local legacy_escaped_session_name = get_session_file_name(session_name, true)
    local legacy_session_path = session_dir .. legacy_escaped_session_name

    if vim.fn.filereadable(legacy_session_path) ~= 1 then
      if opts.show_message == nil or opts.show_message then
        vim.notify("Could not restore session: " .. Lib.get_session_display_name(escaped_session_name))
      end
      return false
    end

    if
      conflicting_layout(session_path)
      or conflicting_layout(legacy_session_path)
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
    local legacy_user_commands_path = extra_path(legacy_session_path)
    local user_commands_path = extra_path(session_path)

    -- Keep an existing destination and never migrate a neighboring layout.
    if Lib.is_native_session(legacy_user_commands_path) == false then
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

---Handles errors on restore. Will ignore fold errors but will pop a notification for all other
---errors and return false, which will disable auto-save
---@param error_msg string error message
---@return boolean enable_auto_save Return false to disable auto-saving, true to leave it on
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

---Restores a session from a specific file
---@param session_path string The session file to load
---@param opts? RestoreOpts|nil restore options
---@return boolean Was a session restored
function AutoSession.restore_session_file(session_path, opts)
  -- Validate before hooks, LSP shutdown or clearing windows. An empty file
  -- can be sourced successfully and still destroy the user's layout.
  if not Lib.is_complete_session(session_path) then
    Lib.logger.error("Refusing to restore an incomplete or unreadable session: " .. session_path)
    return false
  end
  if vim.endswith(session_path, ".vim") and conflicting_layout(session_path) then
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
  -- Vim cmds require escaping any % with a \ but we don't want to do that
  -- for direct filesystem operations (like in save_extra_cmds_new) so we
  -- that here, as late as possible and only for this operation
  local vim_session_path = Lib.escape_string_for_vim(session_path)
  local cmd = "source " .. vim_session_path

  -- Set restore_in_progress here so we won't also try to save/load the session if
  -- cwd_change_handling = true and the session contains a cd command
  -- The session file will also set SessionLoad so we'll check that too but feels
  -- safer to have our own flag as well, in case the vim flag changes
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

  ---@diagnostic disable-next-line: param-type-not-match
  local success, result = pcall(vim.cmd, "silent " .. cmd)

  -- normal restore failed, source again but with silent! to restore as much as possible
  if not success and Config.continue_restore_on_error then
    Lib.conditional_buffer_wipeout(Config.preserve_buffer_on_restore)
    vim.cmd("silent clearjumps")

    ---@diagnostic disable-next-line: param-type-not-match
    pcall(vim.cmd, "silent! " .. cmd)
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
    ---@type fun(error_msg:string): disable_auto_save:boolean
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

  AutoSession.run_cmds("post_restore", session_name)

  write_to_session_control_json(session_path)
  return true
end

---Deletes a session from the config session dir. If no optional session name
---is passed in, it uses the cwd as the session name
---@param session_name? string|nil Optional session name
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

local function same_version(a, b)
  return a
    and b
    and a.dev == b.dev
    and a.ino == b.ino
    and a.size == b.size
    and a.mtime.sec == b.mtime.sec
    and a.mtime.nsec == b.mtime.nsec
    and a.ctime.sec == b.ctime.sec
    and a.ctime.nsec == b.ctime.nsec
end

local function remove_companion(path, version)
  if version and version.type == "file" and same_version(version, uv.fs_lstat(path)) then
    if vim.fn.delete(path) ~= 0 then
      Lib.logger.warn("Could not delete session companion: " .. path)
    end
  end
end

---Delete a session file and its unchanged companions.
---@param session_path string The filename to delete
---@param session_name? string Display name for hooks and messages
---@return boolean # Whether the primary script was deleted
function AutoSession.delete_session_file(session_path, session_name)
  local path = vim.fn.fnamemodify(session_path, ":p")
  session_name = session_name or Lib.get_session_display_name(vim.fn.fnamemodify(path, ":t"))
  local version = uv.fs_lstat(path)
  if not version or is_command_file(path) then
    return false
  end

  local extra, shada = extra_path(path), path .. ".shada"
  local commands, history = uv.fs_lstat(extra), uv.fs_lstat(shada)
  AutoSession.run_cmds("pre_delete", session_name)

  -- A hook can yield to another editor or replace the session itself.
  if not same_version(version, uv.fs_lstat(path)) or vim.fn.delete(path) ~= 0 then
    Lib.logger.error("Failed to delete session: " .. session_name)
    return false
  end

  local active = vim.v.this_session
  if
    active ~= ""
    and vim.fs.normalize(active, { expand_env = false }) == vim.fs.normalize(path, { expand_env = false })
  then
    vim.v.this_session = ""
    AutoSession.manually_named_session = false
    if Config.auto_save then
      Config.auto_save = false
      vim.notify("Auto saving disabled because the current session was deleted: " .. session_name)
    end
  end

  if commands and Lib.is_native_session(extra) == false and not uv.fs_lstat(path) then
    remove_companion(extra, commands)
  end
  if history and not uv.fs_lstat(path) then
    remove_companion(shada, history)
  end
  AutoSession.run_cmds("post_delete", session_name)
  vim.notify("Session deleted: " .. session_name)
  return true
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

--- Legacy API functions ---
--- Remove at some point, 6 months?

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
