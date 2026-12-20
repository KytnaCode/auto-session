---@diagnostic disable: inject-field
local M = {}

---@toc toc

---@mod auto-session.config Config

---@class AutoSession.Config
---
---Saving / restoring
---@field enabled? boolean
---@field auto_save? boolean
---@field should_autosave? fun(name:string|nil, empty:boolean): boolean Return true to allow an automatic save or empty cleanup
---@field atomic_save? boolean|AutoSession.AtomicOptions
---@field auto_restore? boolean
---@field restart_wait_ms? integer
---@field auto_create? boolean|fun(): should_create_session:boolean
---@field auto_restore_last_session? boolean
---@field cwd_change_handling? boolean
---@field single_session_mode? boolean
---
---Filtering
---@field suppressed_dirs? string[]
---@field allowed_dirs? string[]
---@field bypass_save_filetypes? string[]
---@field close_filetypes_on_save? string[]
---@field close_unsupported_windows? boolean|AutoSession.CloseUnsupportedWindowsOpts
---@field preserve_buffer_on_restore? fun(bufnr:number): preserve_buffer:boolean
---
---Git / Session naming
---@field git_use_branch_name? boolean|fun(path:string?): branch_name:string|nil
---@field git_auto_restore_on_branch_change? boolean
---@field custom_session_tag? fun(session_name:string): tag:string|nil
---@field resolve_symlinks? boolean
---
---Deleting
---@field auto_delete_empty_sessions? boolean
---@field purge_after_minutes? number
---
---Saving extra data
---@field companion_files? AutoSession.Companion[]
---@field save_extra_data? fun(session_name:string): extra_data:string|nil
---@field restore_extra_data? fun(session_name:string, extra_data:string)
---
---Argument handling
---@field args_allow_single_directory? boolean
---@field args_allow_files_auto_save? boolean|fun(): allow_auto_save:boolean
---
---Misc
---@field log_level? "debug"|"info"|"warn"|"error"|integer
---@field root_dir? string
---@field show_auto_restore_notif? boolean
---@field restore_error_handler? fun(error_msg:string): keep_auto_save:boolean
---@field continue_restore_on_error? boolean
---@field lsp_stop_on_restore? boolean|fun()
---@field save_and_restore_shada? boolean
---@field lazy_support? boolean
---@field legacy_cmds? boolean
---
---@field session_lens? SessionLens
---
---Hooks
---@field pre_autosave_cmds? (string|fun(session_name:string): boolean|nil)[] Run before automatic window cleanup
---@field save_failed_cmds? (string|fun(failure:AutoSession.SaveFailure))[] Recover after a veto or a failed save
---@field save_complete_cmds? (string|fun(result:AutoSession.SaveCompletion))[] Called last on success, veto or error
---@field pre_save_cmds? (string|fun(session_name:string): boolean|nil)[] Return false to veto an automatic save
---@field post_save_cmds? (string|fun(session_name:string))[] Called after a successful save
---@field pre_restore_cmds? (string|fun(session_name:string): boolean|nil)[] Return false to veto an automatic restore
---@field post_restore_cmds? (string|fun(session_name:string))[] Called after a successful restore
---@field pre_delete_cmds? (string|fun(session_name:string))[] Called before the delete attempt
---@field post_delete_cmds? (string|fun(session_name:string))[] Called after the primary script is removed
---@field no_restore_cmds? (string|fun(is_startup:boolean?))[] Called if automatic restore did not load a session
---@field pre_cwd_changed_cmds? (string|fun())[] Called after the outgoing autosave attempt
---@field post_cwd_changed_cmds? (string|fun())[] Called after the incoming restore attempt
---@field save_extra_cmds? (string|fun(session_name:string): string|string[]|nil)[] Return commands to run when the session loads
---
---@class AutoSession.CloseUnsupportedWindowsOpts
---@field preserve_filetypes? string[]
---@field preserve_buftypes? string[]
---@field preserve_window? fun(winid:integer, bufnr:integer): boolean Return true to keep a specific window
---
---@class AutoSession.Companion
---@field suffix string Literal extension appended to the full session filename
---@field clear_on_save? boolean|fun(name:string): boolean Clear old metadata on atomic publication
---
---@class AutoSession.AtomicOptions
---@field nested_events? boolean Emit write events inside autocmds (default false)
---@field follow_symlinks? boolean Follow primary session links (default true)
---
---@class AutoSession.SaveContext
---@field name? string
---@field path? string
---@field is_autosave boolean
---@field is_restart boolean True for a save requested by :AutoSession restart
---@field published boolean Whether the writer published the main script
---@field error? string
---
---@class AutoSession.SaveFailure : AutoSession.SaveContext
---@field reason "error"|"veto"
---
---@class AutoSession.SaveCompletion : AutoSession.SaveContext
---@field reason "success"|"error"|"veto"
---@field success boolean Whether the save succeeded, including companion writes
---
---Picker options
---@class SessionLens
---@field picker? "telescope"|"snacks"|"fzf"|"select"
---@field load_on_setup? boolean
---@field picker_opts? table
---@field previewer? 'summary'|'active_buffer'|fun(session_name:string, session_filename:string, session_lines:string[]):lines:string[],filetype:string?
---@field shorten_paths? boolean
---@field mappings? SessionLensMappings
---@field session_control? SessionControl
---
---@class SessionLensMappings
---@field delete_session? table
---@field alternate_session? table
---@field copy_session? table
---
---@class SessionControl
---@field control_dir? string
---@field control_filename? string

---@alias HookCmd string|fun(...: any)

-- scripts/update_readme.lua copies this table and the AutoSession.Config
-- annotations above into README.md. Keep the defaults and types together.
---@type AutoSession.Config
local defaults = {
  -- Saving / restoring
  enabled = true, -- Enable automatic session management
  auto_save = true, -- Save on exit
  should_autosave = nil, -- Optional policy before empty-session deletion and save preparation
  atomic_save = false, -- Enable atomic replacement with true or an options table
  auto_restore = true, -- Restore on startup
  restart_wait_ms = 0, -- Opt in to waiting for the previous editor on :restart!
  auto_create = true, -- Allow new sessions on autosave, or supply a predicate
  auto_restore_last_session = false, -- Try the most recently saved session if startup restore fails
  cwd_change_handling = false, -- Save and restore on global directory changes
  single_session_mode = false, -- Keep one session across directories. Incompatible with cwd_change_handling

  -- Filtering
  suppressed_dirs = nil, -- Skip auto-save and auto-restore for matching paths
  allowed_dirs = nil, -- Limit auto-save to matching paths
  bypass_save_filetypes = nil, -- Skip auto-save when all windows match these filetypes
  close_filetypes_on_save = { "checkhealth" }, -- Close these filetypes before saving
  close_unsupported_windows = true, -- Close non-file windows on auto-save, or specify exceptions
  preserve_buffer_on_restore = nil, -- Return true to keep a buffer during restore

  -- Git / Session naming
  git_use_branch_name = false, -- Include the Git branch, or supply a branch lookup function
  git_auto_restore_on_branch_change = false, -- Watch Git HEAD. Requires git_use_branch_name
  custom_session_tag = nil, -- Return an extra tag for a directory session
  resolve_symlinks = false, -- Resolve directory names and single-directory launch arguments

  -- Deleting
  auto_delete_empty_sessions = true, -- Delete only the unchanged active layout when all listed buffers are blank
  purge_after_minutes = nil, -- Remove inactive native sessions at startup

  -- Saving extra data
  companion_files = nil, -- Optional metadata suffixes to clean up with a session
  save_extra_data = nil, -- Return a string to store with the session
  restore_extra_data = nil, -- Receive the session name and stored string

  -- Argument handling
  args_allow_single_directory = true, -- Allow startup restore for a single directory argument
  args_allow_files_auto_save = false, -- Allow auto-save with file or mixed arguments, or supply a predicate

  -- Misc
  log_level = "error", -- Use debug, info, warn, error or the corresponding vim.log.levels value
  root_dir = vim.fn.stdpath("data") .. "/sessions/", -- Directory containing trusted session scripts
  show_auto_restore_notif = false, -- Notify after an automatic restore
  restore_error_handler = nil, -- Return false to disable auto-save after a restore error
  continue_restore_on_error = true, -- Retry sourcing with silent! after an error
  lsp_stop_on_restore = false, -- Stop LSP clients or run a callback before non-startup restores
  save_and_restore_shada = false, -- Use per-session registers, marks and history
  lazy_support = true, -- Wait for the lazy.nvim window to close on startup
  legacy_cmds = true, -- Register deprecated Session* and Autosession commands

  ---@type SessionLens
  session_lens = {
    picker = nil, -- Detect telescope, fzf, snacks or select
    load_on_setup = true, -- Register :Telescope session-lens during setup
    picker_opts = nil, -- Telescope options, Snacks layout or fzf-lua winopts
    previewer = "summary", -- Use summary, active_buffer or a preview function
    shorten_paths = true, -- Display the home directory as ~

    ---@type SessionLensMappings
    mappings = {
      -- Mode can be a string or a table, e.g. {"i", "n"} for both insert and normal mode
      delete_session = { "i", "<C-d>" }, -- mode and key for deleting a session from the picker
      alternate_session = { "i", "<C-s>" }, -- mode and key for swapping to alternate session from the picker
      copy_session = { "i", "<C-y>" }, -- mode and key for copying a session from the picker
    },

    ---@type SessionControl
    session_control = {
      control_dir = vim.fn.stdpath("data") .. "/auto_session/", -- Store the current and alternate session paths here
      control_filename = "session_control.json", -- Picker history filename
    },
  },
}

---@type AutoSession.Config
M.options = {}

---@type AutoSession.Config
---Explicit overrides after migration. Health reports only their names.
M.options_without_defaults = {}

---Health checks use this flag to explain how to migrate older settings.
M.has_old_config = false

---Set config options based on vim globals
---@param config AutoSession.Config
local function check_for_vim_globals(config)
  local vim_globals_mapping = {
    auto_session_enabled = "enabled",
    auto_session_root_dir = "root_dir",
    auto_save_enabled = "auto_save",
    auto_restore_enabled = "auto_restore",
    auto_session_allowed_dirs = "allowed_dirs",
    auto_session_suppress_dirs = "suppressed_dirs",
    auto_session_create_enabled = "auto_create",
    auto_session_enable_last_session = "auto_restore_last_session",
    auto_session_use_git_branch = "git_use_branch_name",
    pre_save_cmds = "pre_save_cmds",
    save_extra_cmds = "save_extra_cmds",
    post_save_cmds = "post_save_cmds",
    pre_restore_cmds = "pre_restore_cmds",
    post_restore_cmds = "post_restore_cmds",
    pre_delete_cmds = "pre_delete_cmds",
    post_delete_cmds = "post_delete_cmds",
    no_restore_cmds = "no_restore_cmds",
  }

  for global_name, config_name in pairs(vim_globals_mapping) do
    -- if the global is set and the config isn't set, set the config
    if vim.g[global_name] ~= nil then
      M.has_old_config = true
      if config[config_name] == nil then
        config[config_name] = vim.g[global_name]
      end
    end
  end
end

---Look for old config names, and set them with the new names
---@param config AutoSession.Config
local function check_old_config_names(config)
  local old_config_names = {
    auto_session_enabled = "enabled",
    auto_session_root_dir = "root_dir",
    auto_save_enabled = "auto_save",
    auto_restore_enabled = "auto_restore",
    auto_session_allowed_dirs = "allowed_dirs",
    auto_session_suppress_dirs = "suppressed_dirs",
    auto_session_create_enabled = "auto_create",
    auto_session_enable_last_session = "auto_restore_last_session",
    auto_session_use_git_branch = "git_use_branch_name",
    use_git_branch = "git_use_branch_name",
    auto_restore_lazy_delay_enabled = "lazy_support",
    bypass_session_save_file_types = "bypass_save_filetypes",
    silent_restore = "continue_restore_on_error",
    ignore_filetypes_on_save = "close_filetypes_on_save",
  }

  for old_name, new_name in pairs(old_config_names) do
    -- if old name is set and new name isn't set, then copy over the value to the new name
    -- and clear the old name
    if config[old_name] ~= nil then
      M.has_old_config = true
      if config[new_name] == nil then
        ---@diagnostic disable-next-line: undefined-field
        config[new_name] = config[old_name]
      end
      config[old_name] = nil
    end
  end

  if
    config["cwd_change_handling"]
    and type(config["cwd_change_handling"]) == "table"
    and config.cwd_change_handling["restore_upcoming_session"]
  then
    M.has_old_config = true
    local old_cwd_change_handling = config.cwd_change_handling or {} -- shouldn't be nil but placate LS
    config["cwd_change_handling"] = old_cwd_change_handling.restore_upcoming_session
    if old_cwd_change_handling["pre_cwd_changed_hook"] then
      config.pre_cwd_changed_cmds = { old_cwd_change_handling.pre_cwd_changed_hook }
    end
    if old_cwd_change_handling["post_cwd_changed_hook"] then
      config.post_cwd_changed_cmds = { old_cwd_change_handling.post_cwd_changed_hook }
    end
  end

  -- check session_lens for old config
  if config.session_lens then
    -- check for theme_conf first
    ---@diagnostic disable-next-line: undefined-field
    if config.session_lens.theme_conf then
      M.has_old_config = true
      ---@diagnostic disable-next-line: undefined-field
      config.session_lens.picker_opts = config.session_lens.theme_conf
      config.session_lens.theme_conf = nil
    end

    ---@diagnostic disable-next-line: undefined-field
    if config.session_lens.shorten_path then
      M.has_old_config = true
      if not config.session_lens.picker_opts then
        config.session_lens.picker_opts = {}
      end
      config.session_lens.picker_opts.path_display = { "shorten" }
      config.session_lens.shorten_path = nil
    end

    ---@diagnostic disable-next-line: undefined-field
    if config.session_lens.path_display then
      M.has_old_config = true
      if not config.session_lens.picker_opts then
        config.session_lens.picker_opts = {}
      end
      ---@diagnostic disable-next-line: undefined-field
      config.session_lens.picker_opts.path_display = config.session_lens.path_display
      config.session_lens.path_display = nil
    end
  end
end

---@param config? AutoSession.Config
function M.setup(config)
  -- Clear the flag in case setup is called again
  M.has_old_config = false

  M.options_without_defaults = config and vim.deepcopy(config) or {}

  -- capture any old vim global config options
  check_for_vim_globals(M.options_without_defaults)

  -- capture any old config names
  check_old_config_names(M.options_without_defaults)

  local windows = M.options_without_defaults.close_unsupported_windows
  if type(windows) == "table" then
    local keep = windows.preserve_window
    assert(keep == nil or type(keep) == "function", "preserve_window must be a function")
  end

  local policy = M.options_without_defaults.should_autosave
  assert(policy == nil or type(policy) == "function", "should_autosave must be a function")

  local wait = M.options_without_defaults.restart_wait_ms
  if wait ~= nil then
    assert(type(wait) == "number" and wait >= 0 and wait % 1 == 0, "restart_wait_ms must be a nonnegative integer")
  end

  local companions = M.options_without_defaults.companion_files or {}
  assert(vim.islist(companions), "companion_files must be a list")
  local seen = { [".shada"] = true }
  for _, item in ipairs(companions) do
    local suffix = type(item) == "table" and item.suffix
    assert(
      type(suffix) == "string" and suffix:match("^%.[%w_-][%w_.-]*$") and not suffix:match("%.$"),
      "Expected a literal companion suffix such as .notes.json"
    )
    local key = suffix:lower()
    assert(not seen[key] and not vim.endswith(key, ".vim"), "Reserved or duplicate companion suffix: " .. suffix)
    seen[key] = true
    local clear = item.clear_on_save
    assert(clear == nil or type(clear) == "boolean" or type(clear) == "function", "Invalid clear_on_save")
  end

  M.options = vim.tbl_deep_extend("force", defaults, M.options_without_defaults)
end

---Show configuration warnings / errors. Used at startup and as part of checkhealth
---@param logger any object with a warn, info, error method
---@param show_full_message boolean? show short messages (e.g. used startup) or full messages (checkhealth)
function M.check(logger, show_full_message)
  show_full_message = show_full_message or false

  local has_issues = false
  if not vim.tbl_contains(vim.split(vim.o.sessionoptions, ","), "buffers") then
    if show_full_message then
      logger.warn(
        "`vim.o.sessionoptions` must contain 'buffers' otherwise not all buffers will be restored.\n"
          .. "Try this setting.\n\n"
          .. 'vim.o.sessionoptions="blank,buffers,curdir,folds,help,tabpages,winsize,winpos,terminal,localoptions"\n'
      )
    else
      logger.warn("vim.o.sessionoptions is missing buffers. \nUse `:checkhealth auto-session` for more info.")
    end
    has_issues = true
  end

  if not vim.tbl_contains(vim.split(vim.o.sessionoptions, ","), "localoptions") then
    if show_full_message then
      logger.warn(
        "`vim.o.sessionoptions` should contain 'localoptions' to make sure\nfiletype and highlighting work correctly after a session is restored.\n"
          .. "Try this setting.\n\n"
          .. 'vim.o.sessionoptions="blank,buffers,curdir,folds,help,tabpages,winsize,winpos,terminal,localoptions"\n'
      )
    else
      logger.warn("vim.o.sessionoptions is missing localoptions. \nUse `:checkhealth auto-session` for more info.")
    end
    has_issues = true
  end

  if not M.git_use_branch_name and M.git_auto_restore_on_branch_change then
    logger.error("git_auto_restore_on_branch_change requires git_use_branch_name = true")
    has_issues = true
  end

  if M.single_session_mode and M.cwd_change_handling then
    logger.warn("single_session_mode and cwd_change_handling are conflicting options. Disabling single_session_mode.")
    M.single_session_mode = false
    has_issues = true
  end

  if
    M.session_lens
    and M.session_lens.load_on_setup
    and M.session_lens.picker
    and M.session_lens.picker ~= "telescope"
  then
    logger.warn('session_lens.load_on_setup is not used with pickers other than "telescope"')
    M.session_lens.load_on_setup = false
  end

  return has_issues
end

-- Forward option reads and writes to the active table. Runtime changes such
-- as :AutoSession disable must not change the defaults or the user's overrides.
return setmetatable(M, {
  __index = function(_, key)
    if M.options == nil then
      M.setup()
      ---@cast M.options {}
    end
    return M.options[key]
  end,
  __newindex = function(_, key, value)
    if M.options == nil then
      M.setup()
      ---@cast M.options {}
    end
    M.options[key] = value
  end,
  __tostring = function(_)
    return vim.inspect(M.options)
  end,
})
