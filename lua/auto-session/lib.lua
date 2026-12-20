local Logger = require("auto-session.logger")

local Lib = {
  logger = Logger:new(),
  _VIM_FALSE = 0,
  _VIM_TRUE = 1,
}

local uv = vim.uv

---Format the active layout for a statusline. Branch and tag annotations
---are display text. Use a SessionEntry's session_name for commands instead.
---@param tail_only? boolean Show just the final path component before annotations
---@return string
function Lib.current_session_name(tail_only)
  tail_only = tail_only or false
  local file_name = vim.fn.fnamemodify(vim.v.this_session, ":t")
  if not tail_only then
    return Lib.get_session_display_name(file_name)
  end

  -- Have to get the display name sections if we want to shorten just the path in case
  -- there's a git branch
  local sections = Lib.get_session_display_name_as_table(file_name)
  sections[1] = vim.fn.fnamemodify(sections[1], ":t")
  if #sections == 1 then
    return sections[1]
  end

  return table.concat(sections, " ")
end

function Lib.is_empty_table(t)
  if t == nil then
    return true
  end
  return next(t) == nil
end

-- Storage paths support ~ and $VARS, but are never globs. In particular,
-- expand("project[1]") could silently choose the adjacent project1 directory.
function Lib.storage_dir(dir)
  assert(type(dir) == "string" and dir ~= "", "Expected a nonempty storage directory")
  local expanded = dir:gsub("%$([%w_]+)", uv.os_getenv)
  return Lib.ensure_trailing_separator(vim.fn.fnamemodify(vim.fs.abspath(expanded), ":p"))
end

function Lib.init_dir(dir)
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p", 448)
    assert(vim.fn.isdirectory(dir) == 1, "Cannot create AutoSession directory: " .. dir)
  end
end

function Lib.validate_root_dir(root_dir)
  local dir = Lib.storage_dir(root_dir)
  Lib.init_dir(dir)
  return dir
end

---Returns a string that's guaranteed to end in a path separator
---@param dir string The directory path to make sure has a trailing separator
---@return string Dir guaranteed to have a trailing separator
function Lib.ensure_trailing_separator(dir)
  if vim.endswith(dir, "/") then
    return dir
  end

  -- For windows, have to also check if it ends in a \
  if vim.fn.has("win32") == 1 then
    if vim.endswith(dir, "\\") then
      return dir
    end
  end

  -- If not, a / will work for both systems
  return dir .. "/"
end

---Removes the trailing separator (if any) from a directory, for both unix and windows
---This is needed in some places to avoid duplicate separators that complicate
---the path and make equality checks fail (e.g. session control alternate)
-- Will return '/' if that's the only part of the path
---@param dir string The directory path to make sure doesn't have a trailing separator
---@return string Dir guaranteed to not have a trailing separator
function Lib.remove_trailing_separator(dir)
  -- For windows, have to check for both as either could be used
  if vim.fn.has("win32") == 1 then
    dir = dir:gsub("\\$", "")
  end

  return (dir:gsub("(.)/$", "%1"))
end

---Legacy decoding function for windows. Replaces ++ with : and - with \
---Unfortunately, it is lossy when roundtripping between encoding and decoding
---because dashes in the session name are lost
---@param dir string Session name to be unescaped
---@return string The unescaped session name
local function legacy_win32_unescaped_dir(dir)
  dir = dir:gsub("%+%+", ":")
  if not vim.o.shellslash then
    dir = dir:gsub("-", "\\")
  else
    dir = dir:gsub("-", "/")
  end
  return dir
end

---Legacy encoding function for windows. Replaces : with ++ and \ with -
---Unfortunately, it is lossy when roundtripping between encoding and decoding
---because dashes in the session name are lost
---@param dir string Session name to be escaped
---@return string The escaped session name
local function legacy_win32_escaped_dir(dir)
  dir = dir:gsub(":", "++")
  if not vim.o.shellslash then
    dir = dir:gsub("\\", "-")
  end
  -- Windows accepts both separators even with shellslash disabled.
  dir = dir:gsub("/", "-")

  return dir
end

local IS_WIN32 = vim.fn.has("win32") == Lib._VIM_TRUE

-- Modified from: https://gist.github.com/liukun/f9ce7d6d14fa45fe9b924a3eed5c3d99
---Convert one byte to a percent escape.
---@param c string The single character to convert
---@return string The hex representation of that character
local char_to_hex = function(c)
  return string.format("%%%02X", string.byte(c))
end

---Returns the percent encoded version of str, similar to URI encoding
---@param str string The string to encode
---@return string The percent encoded string
function Lib.percent_encode(str)
  if str == nil then
    return ""
  end
  str = str:gsub("\n", "\r\n")

  -- Encode separators, spaces, percent signs and reserved filename characters
  -- on every platform. Other bytes, including UTF-8 sequences, pass through.
  return (str:gsub("([/\\:*?\"'<>+ |%.%%])", char_to_hex))
end

---Converts a hex representation to a single character
---@param x string The hex representation of a character to convert
---@return string The single character
local hex_to_char = function(x)
  return string.char(tonumber(x, 16) --[[@as integer]])
end

---Returns the percent decoded version of str
---@param str string The string to decode
---@return string The decoded string
Lib.percent_decode = function(str)
  if str == nil then
    return ""
  end
  return (str:gsub("%%(%x%x)", hex_to_char))
end

---Returns a string with path characters escaped. Works with both *nix and Windows
---For an Ex command, apply Lib.escape_string_for_vim to the final path as well.
---@param session_name string The session name to escape
---@return string The escaped string
function Lib.escape_session_name(session_name)
  return Lib.percent_encode(session_name)
end

---Returns a string with path characters unescaped. Works with both *nix and Windows
---@param escaped_session_name string The session name to unescape
---@return string The unescaped string
function Lib.unescape_session_name(escaped_session_name)
  return Lib.percent_decode(escaped_session_name)
end

---Returns a string with path characters escaped. Works with both *nix and Windows
---For an Ex command, apply Lib.escape_string_for_vim to the final path as well.
---@param session_name string The string to escape, most likely a path to be used as a session_name
---@return string The escaped string
function Lib.legacy_escape_session_name(session_name)
  if IS_WIN32 then
    return legacy_win32_escaped_dir(session_name)
  end

  return (session_name:gsub("/", "%%"))
end

---Returns a string with path characters unescaped using the legacy mechanism
---Works with both *nix and Windows
---@param escaped_session_name string The string to unescape, most likely a path to be used as a session_name
---@return string The unescaped string
function Lib.legacy_unescape_session_name(escaped_session_name)
  if IS_WIN32 then
    return legacy_win32_unescaped_dir(escaped_session_name)
  end

  return (escaped_session_name:gsub("%%", "/"))
end

-- Decode exactly one filename layer. In the old Unix format a percent
-- meant a slash, so "one%20two" could also mean "one/20two". A spelling
-- the current writer can produce always belongs to the current format.
-- Reserve hex case variants too, even on a case-sensitive filesystem.
---@param file string Basename including .vim
---@param windows? boolean Platform override for testing the on-disk formats
---@return string? name Nil means no safe logical key
---@return boolean legacy
function Lib.session_identity(file, windows)
  local stem = file:match("^(.+)%.vim$")
  if not stem then
    return nil, false
  end
  local decoded = Lib.percent_decode(stem)
  local encoded = Lib.percent_encode(decoded)
  if encoded == stem then
    return decoded, false
  end
  if encoded:lower() == stem:lower() then
    return nil, false
  end
  if windows == nil then
    windows = IS_WIN32
  end
  if windows then
    -- Only a single drive-root separator is identifiable. Every later
    -- dash could be part of a component or a directory boundary.
    if stem:find("[/\\:]") then
      return nil, false
    end
    if stem:find("++", 1, true) or stem:find("-", 1, true) then
      local drive, leaf = stem:match("^(%a)%+%+%-([^%-]*)$")
      if not drive or leaf:find("++", 1, true) then
        return nil, true
      end
      return drive .. (vim.o.shellslash and ":/" or ":\\") .. leaf, true
    end
    return stem, true
  end
  return (stem:gsub("%%", "/")), true
end

function Lib.is_legacy_file_name(file_name)
  local _, legacy = Lib.session_identity(file_name)
  return legacy
end

---Returns a string escaped for use in Ex commands with file paths
---@param str string The string to vim escape
---@return string The string escaped for use with vim.cmd
function Lib.escape_string_for_vim(str)
  return vim.fn.fnameescape(str)
end

---Expand a configured path. On Windows this also normalizes separators
---according to 'shellslash'. Directory filters use find_matching_directory
---instead because expanding recursive globs here would walk the filesystem.
---@param file_or_dir string
---@return string
function Lib.expand(file_or_dir)
  -- The nosuf argument bypasses 'wildignore' without changing editor options.
  return vim.fn.expand(file_or_dir, true)
end

-- Neovim cannot close the final window (E444). Leaving a named nofile
-- buffer there serializes a phantom panel. Hiding it alone can still write
-- its name via :badd or :balt, so unlist it and preserve the alternate file.
local function park_panel(win, buf)
  local api = vim.api
  local listed, hidden = vim.bo[buf].buflisted, vim.bo[buf].bufhidden
  local view, blank, tick
  local function recover()
    if api.nvim_buf_is_valid(buf) then
      vim.bo[buf].bufhidden = hidden
      vim.bo[buf].buflisted = listed
    end
    -- Hooks can replace the window or start editing the temporary buffer.
    -- Never switch away from their work or wipe a buffer they adopted.
    if
      not blank
      or not api.nvim_buf_is_valid(blank)
      or api.nvim_buf_get_changedtick(blank) ~= tick
      or vim.bo[blank].modified
      or api.nvim_buf_get_name(blank) ~= ""
    then
      return
    end
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == blank and api.nvim_buf_is_loaded(buf) then
      api.nvim_win_call(win, function()
        vim.cmd("noautocmd keepalt buffer " .. buf)
        vim.fn.winrestview(view)
      end)
    end
    if api.nvim_buf_is_valid(blank) and #vim.fn.win_findbuf(blank) == 0 then
      vim.cmd("noautocmd bwipeout " .. blank)
    end
  end
  local ok, err = pcall(api.nvim_win_call, win, function()
    view = vim.fn.winsaveview()
    vim.cmd("noautocmd setlocal bufhidden=hide nobuflisted")
    vim.cmd("noautocmd keepalt enew")
    blank = api.nvim_get_current_buf()
    tick = api.nvim_buf_get_changedtick(blank)
  end)
  if not ok then
    recover()
    error(err, 0)
  end
  return recover
end

---Close unsupported windows across all tabs before automatic saves.
---Type exemptions apply first. A callback can then distinguish individual
---panes with otherwise identical buffer options.
---@param opts? boolean|AutoSession.CloseUnsupportedWindowsOpts
---@return function? recover Restore a temporarily hidden final panel after the save attempt
function Lib.close_unsupported_windows(opts)
  local last_win, last_buf
  local policy = type(opts) == "table" and opts or {}
  local api = vim.api
  local function should_close(win, buf)
    local bo = vim.bo[buf]
    return bo.buftype ~= "terminal"
      and not bo.modified
      and not vim.tbl_contains(policy.preserve_buftypes or {}, bo.buftype)
      and not vim.tbl_contains(policy.preserve_filetypes or {}, bo.filetype)
      and vim.fn.filereadable(api.nvim_buf_get_name(buf)) == 0
      and not (policy.preserve_window and policy.preserve_window(win, buf))
  end

  -- Closing one pane can dispose of another. A callback can also replace
  -- the displayed buffer. Never force a close, even on the final window.
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_is_valid(win) then
      local buf = api.nvim_win_get_buf(win)
      if
        should_close(win, buf)
        and api.nvim_win_is_valid(win)
        and api.nvim_win_get_buf(win) == buf
        and not vim.bo[buf].modified
      then
        local ok, err = pcall(api.nvim_win_close, win, false)
        if not ok and tostring(err):find("E444:", 1, true) then
          last_win, last_buf = win, buf
        elseif not ok then
          Lib.logger.debug("Could not close unsupported window: " .. tostring(err))
        end
      end
    end
  end
  if
    last_win
    and api.nvim_win_is_valid(last_win)
    and api.nvim_win_get_buf(last_win) == last_buf
    and not vim.bo[last_buf].modified
    and vim.bo[last_buf].buftype == "nofile"
    and api.nvim_buf_get_name(last_buf) ~= ""
  then
    return park_panel(last_win, last_buf)
  end
end

---Decode a current-format basename for use with restore_session or delete_session.
---@param escaped_session_name string Encoded basename with its .vim extension
---@return string session_name Logical name including any branch and tag
function Lib.escaped_session_name_to_session_name(escaped_session_name)
  return Lib.unescape_session_name((escaped_session_name:gsub("%.vim$", "")))
end

---Get session name from escaped session path
---@param escaped_session_path string The session path, likely from vim.v.this_session
---@return string session_name
function Lib.escaped_session_path_to_session_name(escaped_session_path)
  return Lib.escaped_session_name_to_session_name(vim.fn.fnamemodify(escaped_session_path, ":t"))
end

---Keep the label separate from the path so pickers can shorten just the path.
---@param escaped_session_name string Encoded session basename
---@return string[] Base name followed by an optional annotation
function Lib.get_session_display_name_as_table(escaped_session_name)
  local session_name = Lib.escaped_session_name_to_session_name(escaped_session_name)
  local splits = vim.split(session_name, "|")

  if #splits > 3 then
    return { session_name }
  end
  if #splits == 1 then
    return splits
  end

  local suffix = {}
  local labels = { "", "branch", "tag" }
  for i = 2, #splits do
    if splits[i] and splits[i] ~= "" then
      table.insert(suffix, labels[i] .. ": " .. splits[i])
    end
  end

  return { splits[1], "(" .. table.concat(suffix, ", ") .. ")" }
end

---Build a human-readable label. It can include annotations and is unsuitable
---as a lookup key for restore or delete.
---@param escaped_session_name string The session file name. It should not have a path component
---@return string session_display_name The session name suitable for display
function Lib.get_session_display_name(escaped_session_name)
  local splits = Lib.get_session_display_name_as_table(escaped_session_name)

  return table.concat(splits, " ")
end

---Classify the decoded name by its absolute path prefix. Orphan cleanup
---must skip manual names because they do not identify project directories.
---@param session_file_name string Decoded session name
---@return boolean
function Lib.is_named_session(session_file_name)
  Lib.logger.debug("session_file_name: " .. session_file_name)
  if vim.fn.has("win32") == 1 then
    -- Matches any letter followed by a colon
    return not session_file_name:find("^%a:")
  end

  -- Matches / at the start of the string
  return not session_file_name:find("^/.*")
end

-- Keep inspection bounded even for very large layouts. An incomplete first
-- line may itself be valid Vimscript, so check for a torn native header too.
local function inspect_script(path, check_footer)
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil, false
  end
  -- A concurrent replacement between stat and open must not block on a
  -- FIFO or make us use the size of a different file for the tail read.
  local flags = bit.bor(uv.constants.O_RDONLY, uv.constants.O_NONBLOCK or 0)
  local fd = uv.fs_open(path, flags, 0)
  if not fd then
    return nil, false
  end
  stat = uv.fs_fstat(fd)
  if not stat or stat.type ~= "file" then
    uv.fs_close(fd)
    return nil, false
  end
  local head = uv.fs_read(fd, check_footer and 64 or 128, 0)
  local first = head and head:match("^[^\r\n]*")
  local native = first and first:match("^%s*let%s+SessionLoad%s*=%s*1%s*$") ~= nil
  local complete = head ~= nil and head ~= ""
  if check_footer and complete then
    if native then
      local tail = uv.fs_read(fd, 1024, math.max(0, stat.size - 1024))
      complete = tail ~= nil and tail:match("\nunlet SessionLoad\r?\n") ~= nil
    elseif stat.size == #first and vim.startswith("let SessionLoad = 1", first) then
      complete = false
    end
  end
  uv.fs_close(fd)
  return native, complete, first
end

---Return nil on failure to distinguish an unreadable file from a custom script.
---@return boolean? native
function Lib.is_native_session(path)
  return (inspect_script(path, false))
end

---An annotated or interrupted SessionLoad assignment can belong to a
---neighboring layout even if it lacks the exact native header. An ordinary
---command that just reads this variable is safe to keep as a companion.
function Lib.is_extra_commands(path)
  local _, _, first = inspect_script(path, false)
  if not first then
    return false
  end
  local target = first:match("^%s*let%s+([%w_:]+)")
  return target ~= "SessionLoad" and target ~= "g:SessionLoad"
end

---Restore accepts custom scripts. The atomic writer sets require_native
---because it expects fresh :mksession output with a complete footer.
---@param path string
---@param require_native? boolean
---@return boolean
function Lib.is_complete_session(path, require_native)
  local native, complete = inspect_script(path, true)
  return complete and (not require_native or native == true)
end

function Lib.has_extra_suffix(path)
  return vim.endswith(path, "x.vim") or (vim.o.fileignorecase and vim.endswith(path, "X.vim"))
end

-- Discovery, completion and latest-session lookup share this filter. Only
-- ambiguous x.vim names require opening the file to check the native header.
-- Full restore validation is separate so listing stays inexpensive.
local function session_stat(path)
  if not vim.endswith(path, ".vim") then
    return nil
  end
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil
  end
  if Lib.has_extra_suffix(path) and not Lib.is_native_session(path) then
    return nil
  end
  return stat
end

---@param session_path string Full filename, including the .vim suffix
---@return boolean
function Lib.is_session_file(session_path)
  return session_stat(session_path) ~= nil
end

---Read picker metadata. Retain the empty-table result for missing or invalid files.
function Lib.load_session_control_file(path)
  return require("auto-session.history").load(path)
end

-- A picker restores by logical name but deletes by path. Hide a shadowed
-- legacy row so these actions always refer to the same layout.
local function discovered_name(dir, file)
  local name, legacy = Lib.session_identity(file)
  if name and legacy then
    local modern = vim.fs.joinpath(dir, Lib.escape_session_name(name) .. ".vim")
    local _, _, code = uv.fs_lstat(modern)
    if code ~= "ENOENT" then
      return nil
    end
  end
  return name, legacy
end

local function newer(a, b)
  return a.sec > b.sec or (a.sec == b.sec and a.nsec > b.nsec)
end

---Return the most recently written layout, ignoring metadata and companion files.
---@param session_dir string
---@return string?
function Lib.get_latest_session(session_dir)
  if not session_dir or vim.fn.isdirectory(session_dir) == 0 then
    return nil
  end
  local latest, time
  for _, file in ipairs(vim.fn.readdir(session_dir)) do
    local stat = session_stat(vim.fs.joinpath(session_dir, file))
    if stat and (not time or newer(stat.mtime, time)) then
      local name = discovered_name(session_dir, file)
      if name then
        latest, time = name, stat.mtime
      end
    end
  end
  return latest
end

---Complete literal prefixes, including characters such as "[" and "%".
---@param session_dir string
---@param arg_lead string
---@return string[]
function Lib.complete_session_for_dir(session_dir, arg_lead)
  local names = {}
  if vim.fn.isdirectory(session_dir) == 1 then
    for _, file in ipairs(vim.fn.readdir(session_dir)) do
      if Lib.is_session_file(vim.fs.joinpath(session_dir, file)) then
        local name = discovered_name(session_dir, file)
        if name and vim.startswith(name, arg_lead) then
          table.insert(names, name)
        end
      end
    end
  end
  return names
end

---Convert simple wildcards to an anchored Lua pattern. Keep punctuation
---literal when the input is not a valid Neovim glob.
---@return string
function Lib.glob_to_pattern(glob)
  local pattern = vim.pesc(vim.fs.normalize(glob))
  pattern = pattern:gsub("%%%*%%%*", ".*"):gsub("%%%*", "[^/]*"):gsub("%%%?", "[^/]")
  return "^" .. pattern .. "$"
end

-- Match the path itself. Expanding ** through expand() walks every descendant
-- and makes results depend on which other directories happen to exist.
local compiled = setmetatable({}, { __mode = "v" })
local function matches(path, glob)
  local pattern = compiled[glob]
  if not pattern then
    local ok, result = pcall(vim.glob.to_lpeg, glob)
    if not ok then
      return path:match(Lib.glob_to_pattern(glob)) ~= nil
    end
    pattern = result
    compiled[glob] = pattern
  end
  return pattern:match(path) ~= nil
end

---@param path string
---@param glob string
---@return boolean
function Lib.path_matches_glob(path, glob)
  return matches(vim.fs.normalize(path), vim.fs.normalize(glob))
end

---Match a directory against configured paths, including symlinked roots.
---@param path string
---@param dirs string[]
---@return boolean
function Lib.find_matching_directory(path, dirs)
  if #dirs == 0 then
    return false
  end
  local target = vim.fs.normalize(path, { expand_env = false })
  for _, dir in ipairs(dirs) do
    local glob = vim.fs.normalize(dir)
    local wildcard = glob:find("[*?%[{]")
    if target == glob or (wildcard and matches(target, glob)) then
      return true
    end

    -- Resolve only the fixed prefix, never the wildcard or its children.
    local prefix = glob
    if wildcard then
      prefix = glob:sub(1, wildcard - 1):match("^(.*)/")
    end
    if prefix and prefix ~= "" then
      local real = uv.fs_realpath(prefix)
      if real then
        real = vim.fs.normalize(real, { expand_env = false })
        if real ~= prefix then
          local resolved = real .. glob:sub(#prefix + 1)
          if target == resolved or (wildcard and matches(target, resolved)) then
            return true
          end
        end
      end
    end
  end
  return false
end

---@param cmds HookCmd[] List of commands to run
---@param hook_name string Name of the hook being run
---@param arg? any Optional argument for a lua hook function
---@param fail_fast? boolean Abort preparation before a later hook can publish partial data
---@return table|nil Results of successful commands
---@return boolean failed Whether any hook threw an error
function Lib.run_hook_cmds(cmds, hook_name, arg, fail_fast)
  if Lib.is_empty_table(cmds) then
    return nil, false
  end

  local failed = false
  local results = {}
  for index, cmd in ipairs(cmds) do
    Lib.logger.debug("Running hook", hook_name, index)
    local success, result

    if type(cmd) == "function" then
      success, result = pcall(cmd, arg)
    else
      ---@diagnostic disable-next-line: param-type-not-match
      success, result = pcall(vim.cmd, cmd)
    end

    if not success then
      if fail_fast then
        error(string.format("%s hook failed: %s", hook_name, result), 0)
      end
      failed = true
      Lib.logger.error(string.format("%s hook %d failed: %s", hook_name, index, result))
    else
      table.insert(results, result)
    end
  end
  return results, failed
end

---Split any strings on newlines and add each one to the output table
---Flatten one level of command lists.
---@param input table|nil
---@return table The flattened table
function Lib.flatten_table_and_split_strings(input)
  local output = {}

  if not input then
    return output
  end

  local function add_value_to_output(value)
    if value == nil then
      return
    end

    local value_type = type(value)
    if value_type == "number" then
      table.insert(output, value)
    elseif value_type == "string" then
      for s in value:gmatch("[^\r\n]+") do
        table.insert(output, s)
      end
    end
  end

  for _, value in pairs(input) do
    if type(value) == "table" then
      for _, subvalue in pairs(value) do
        add_value_to_output(subvalue)
      end
    else
      add_value_to_output(value)
    end
  end

  return output
end

---Sort newest first. Pass a stat function to filter out non-session files.
---@return string[]
function Lib.sorted_readdir(dir, stat_file)
  stat_file = stat_file or uv.fs_stat
  local files, times = {}, {}
  for _, name in ipairs(vim.fn.readdir(dir)) do
    local stat = stat_file(vim.fs.joinpath(dir, name))
    if stat then
      times[name] = stat.mtime
      table.insert(files, name)
    end
  end
  table.sort(files, function(a, b)
    if times[a].sec == times[b].sec and times[a].nsec == times[b].nsec then
      return a < b
    end
    return newer(times[a], times[b])
  end)
  return files
end

---@class SessionEntry
---@field session_name string Decoded lookup key for restore_session
---@field legacy boolean Whether a legacy migration would be needed
---@field display_name_component string Unshortened name or directory without annotations
---@field annotation_component string Display suffix for a branch, tag or legacy name
---@field display_name string Picker label, possibly shortened
---@field file_name string Encoded basename as discovered on disk
---@field path string Path to the original script for file operations

---Replace the home directory in a path with ~
---@param path string The path to shorten
---@return string The shortened path
function Lib.shorten_path(path)
  local home = vim.fn.expand("~")
  if home and home ~= "" and path:sub(1, #home) == home then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

---Get the list of session files. Will filter out any extra command session files
---@param sessions_dir string The directory where the sessions are stored
---@return SessionEntry[] the list of session files
function Lib.get_session_list(sessions_dir)
  if vim.fn.isdirectory(sessions_dir) == Lib._VIM_FALSE then
    return {}
  end

  local files = Lib.sorted_readdir(sessions_dir, session_stat)

  -- Lazily require Config to avoid circular dependencies
  local Config = require("auto-session.config")
  local shorten_paths = Config.session_lens and Config.session_lens.shorten_paths ~= false

  local entries = {}
  for _, file_name in ipairs(files) do
    local session_name, legacy = discovered_name(sessions_dir, file_name)
    if session_name then
      local display_name_component = session_name

      -- an annotation about the session, added to display_name after any path processing
      local annotation = ""
      if legacy then
        annotation = " (legacy)"
      else
        local name_components = Lib.get_session_display_name_as_table(file_name)
        if #name_components > 1 then
          display_name_component = name_components[1]
          annotation = " " .. name_components[2]
        end
      end

      local display_name_component_for_display = display_name_component
      if shorten_paths then
        display_name_component_for_display = Lib.shorten_path(display_name_component_for_display)
      end

      local display_name = display_name_component_for_display .. annotation

      entries[#entries + 1] = {
        session_name = session_name,
        legacy = legacy,
        -- include the components in case telescope wants to shorten the path
        display_name_component = display_name_component,
        annotation_component = annotation,
        display_name = display_name,
        file_name = file_name,
        path = vim.fs.joinpath(sessions_dir, file_name),
      }
    end
  end
  return entries
end

---Get the name of the alternate session stored in the session control file
---@param session_control_conf SessionControl
---@return string|nil name Decoded name for autosave_and_restore
function Lib.get_alternate_session_name(session_control_conf)
  local sessions = require("auto-session.history").read(session_control_conf)
  if not sessions.alternate or sessions.current == sessions.alternate then
    return nil
  end

  local dir = require("auto-session").get_root_dir()
  local file = vim.fn.fnamemodify(sessions.alternate, ":t")
  local path = vim.fn.fnamemodify(dir .. file, ":p")
  if path ~= sessions.alternate or not Lib.is_session_file(path) then
    return nil
  end
  return (discovered_name(dir, file))
end

---Returns git branch name, if any, for the path (if passed in) or the cwd
---@param path string? Optional path to use when checking for git branch
---@param custom_fn? boolean|fun(path:string?): branch_name:string|nil Optional custom function to call to get branch name
---@return string|nil # Name of git branch or empty string
function Lib.get_git_branch_name(path, custom_fn)
  if type(custom_fn) == "function" then
    Lib.logger.debug("get_git_branch_name: using custom branch naming function")
    return custom_fn(path)
  end

  local git_cmd = { "git" }
  if path then
    vim.list_extend(git_cmd, { "-C", path })
  end
  vim.list_extend(git_cmd, { "rev-parse", "--abbrev-ref", "HEAD" })

  local out = vim.fn.systemlist(git_cmd)
  if vim.v.shell_error ~= 0 then
    Lib.logger.debug(string.format("git failed with: %s", table.concat(out, "\n")))
    return nil
  end
  return out[1]
end

---Add the Git branch name to the session name
---@param session_name string session name to add the git branch to
---@param git_branch_name string|nil git branch name to use
---@param custom_tag string|nil custom tag to use, can't be used with legacy names
---@param legacy boolean? whether to use current or legacy naming convention
---@return string # Session name with the git branch name added on (if there is one)
function Lib.combine_session_name_with_git_and_tag(session_name, git_branch_name, custom_tag, legacy)
  -- legacy session names only support git branch names
  if legacy then
    if git_branch_name then
      return session_name .. "_" .. git_branch_name
    end
    return session_name
  end

  if not git_branch_name then
    if not custom_tag then
      return session_name
    end
    -- if we have a custom tag, we still need to include an empty git branch section
    git_branch_name = ""
  end

  -- The on-disk format uses name|branch|tag, with an empty branch slot
  -- for a tag alone. A literal pipe in a name is ambiguous after decoding.
  -- Changes must also account for existing files and picker labels.
  local combined_session_name = session_name .. "|" .. git_branch_name

  if custom_tag then
    combined_session_name = combined_session_name .. "|" .. custom_tag
  end

  return combined_session_name
end

---Workers cannot access the editor's modules, config or locks. Scan here
---and leave destructive operations to the shared storage code.
function Lib.scan_expired(session_dir, minutes)
  local fs = vim.uv
  local scan = minutes > 0 and fs.fs_scandir(session_dir)
  if not scan then
    return "[]"
  end
  local cutoff = os.time() - minutes * 60
  local candidates = {}
  while true do
    local name = fs.fs_scandir_next(scan)
    if not name then
      break
    end
    local stat = name:match("%.vim$") and fs.fs_lstat(session_dir .. name)
    if stat and stat.type == "file" and stat.atime.sec < cutoff then
      table.insert(candidates, name)
    end
  end
  return #candidates == 0 and "[]" or vim.json.encode(candidates)
end

---Revalidate each candidate. A failed unlink must not abort the scan.
function Lib.purge_candidates(session_dir, minutes, candidates)
  local storage = require("auto-session.storage")
  local cutoff = os.time() - minutes * 60
  local removed = {}
  for _, name in ipairs(candidates) do
    local key, legacy = Lib.session_identity(name)
    if key and not legacy then
      local ok, deleted = pcall(storage.expire, session_dir .. name, cutoff)
      if ok and deleted then
        table.insert(removed, name)
      end
    end
  end
  return removed
end

---Synchronous entry point. Keep the original JSON result for callers.
function Lib.purge_old_sessions(session_dir, minutes)
  local candidates = vim.json.decode(Lib.scan_expired(session_dir, minutes))
  local removed = Lib.purge_candidates(session_dir, minutes, candidates)
  return #removed == 0 and "[]" or vim.json.encode(removed)
end

---Checks to see if there are only empty/unnamed buffers left
---@return boolean # True if there are only empty/unnamed buffers left
function Lib.only_blank_buffers_left()
  local bufs = vim.api.nvim_list_bufs()
  for _, bufnr in ipairs(bufs) do
    -- Only consider listed buffers
    if vim.fn.buflisted(bufnr) == 1 then
      local ok_name, buf_name = pcall(vim.api.nvim_buf_get_name, bufnr)
      local ok_modified, is_modified = pcall(vim.api.nvim_get_option_value, "modified", { buf = bufnr })

      if not ok_name or not ok_modified then
        return false
      end

      local has_name = buf_name ~= ""

      if has_name or is_modified then
        return false
      end

      local ok_lines, lines = pcall(vim.api.nvim_buf_get_lines, bufnr, 0, -1, false)

      if not ok_lines or lines == nil then
        return false
      end

      local is_empty = #lines <= 1 and (lines[1] == nil or lines[1] == "")

      -- If buffer has content, it's meaningful
      if not is_empty then
        return false
      end
    end
  end
  return true
end

---Returns true if there are any modified buffers
---@return boolean # True if there are any modified buffers
function Lib.has_modified_buffers()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_get_option_value("modified", { buf = buf }) then
      return true
    end
  end
  return false
end

---Gracefully close a buffer. Sends "exit" to snacks_terminal buffers so the
---terminal job can shut down cleanly before force deleting the buffer
---@param buf number buffer to close
local function close_buffer(buf)
  if vim.bo[buf].buftype == "terminal" and vim.bo[buf].filetype == "snacks_terminal" then
    local job_id = vim.b[buf].terminal_job_id

    if job_id and job_id > 0 then
      pcall(vim.api.nvim_chan_send, job_id, "exit\n")
      vim.fn.jobwait({ job_id }, 1000)
      vim.wait(1000, function()
        return not vim.api.nvim_buf_is_valid(buf)
      end, 10)

      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
    end
  end

  vim.api.nvim_buf_delete(buf, { force = true })
end

---Close any buffers that have a ft that is in ignored_filetypes
---@param ignored_filetypes table list of filetypes to close
function Lib.close_ignored_filetypes(ignored_filetypes)
  local filetypes_to_ignore = ignored_filetypes or {}
  if vim.tbl_isempty(filetypes_to_ignore) then
    return
  end

  local buffers = vim.api.nvim_list_bufs()

  for _, buf in ipairs(buffers) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local buf_ft = vim.bo[buf].filetype
      if not vim.bo[buf].modified and vim.tbl_contains(filetypes_to_ignore, buf_ft) then
        close_buffer(buf)
      end
    end
  end
end

---Debounce a callback on the main loop. The second return value cancels
---pending work and closes the timer when its owner goes away.
---@param fn function
---@param opts? {ms?:integer}
---@return function run, function cancel
function Lib.debounce(fn, opts)
  local timer = assert(uv.new_timer())
  local ms = opts and opts.ms or 20
  local function run(...)
    local args, count = { ... }, select("#", ...)
    timer:start(
      ms,
      0,
      vim.schedule_wrap(function()
        if not timer:is_closing() then
          fn(unpack(args, 1, count))
        end
      end)
    )
  end
  return run, function()
    timer:close()
  end
end

---Wipeout buffers, checking callback if not nil
---@param should_preserve_buffer fun(bufnr:number): preserve_buffer:boolean
function Lib.conditional_buffer_wipeout(should_preserve_buffer)
  if not should_preserve_buffer then
    vim.cmd("silent %bw!")
    return
  end

  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if not should_preserve_buffer(bufnr) then
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
  end
end

-- A picker can visit many rows while a key is held. Never read an
-- arbitrary working file in full or send binary contents to the preview.
local max_session_bytes = 8 * 1024 * 1024
local max_preview_bytes = 1024 * 1024
local function preview_text(path, limit)
  local text = require("auto-session.storage").read_regular(path, uv.fs_stat(path), limit)
  if text and not text:find("%z") then
    return (text:gsub("\r?\n$", ""))
  end
end

function Lib.can_preview_file(path)
  local entry = uv.fs_stat(path)
  return entry and entry.type == "file" and entry.size <= max_preview_bytes
end

---Parse a session file and generate a summary table, including a
---list of open buffers
---@param session_path string Path to the session file
---@return table|nil Summary containing tabs, windows, buffers, and cwd
function Lib.create_session_summary(session_path)
  local text = preview_text(session_path, max_session_bytes)
  if not text then
    return nil
  end
  local summary = {
    buffers = {},
    current_buffer = nil,
    alternate_buffer = nil,
    cwd = nil,
    tabs = {},
    current_tab = 1,
    cursor_line = nil,
    windows = {},
    modified_time = vim.fn.getftime(session_path),
  }

  local current_tab_idx = 1

  for line in vim.gsplit(text, "\r?\n") do
    local line_num, buffer_path = line:match("^badd%s+%+(%d+)%s+(.+)$")
    if not line_num then
      buffer_path = line:match("^badd%s+(.+)$")
    end
    if buffer_path then
      table.insert(summary.buffers, {
        path = buffer_path,
        line = tonumber(line_num) or 1,
      })
    end

    local current_buf = line:match("^edit%s+(.+)$")
    if current_buf then
      summary.current_buffer = current_buf
    end

    local alt_buf = line:match("^balt%s+(.+)$")
    if alt_buf then
      summary.alternate_buffer = alt_buf
    end

    local cd_match = line:match("^cd%s+(.+)$")
    if cd_match then
      summary.cwd = cd_match
    end

    local tab_num = line:match("^tabnext%s+(%d+)$")
    if tab_num then
      summary.current_tab = tonumber(tab_num)
    end

    if line:match("^tabe") or line:match("^tabnew") then
      current_tab_idx = current_tab_idx + 1
      summary.tabs[current_tab_idx] = { windows = 0 }
    end

    if line:match("^split") then
      table.insert(summary.windows, { type = "horizontal" })
    elseif line:match("^vsplit") then
      table.insert(summary.windows, { type = "vertical" })
    end

    local cursor_line = line:match("^keepjumps%s+(%d+)$")
    if cursor_line and not line:match("exe") then
      summary.cursor_line = tonumber(cursor_line)
    end

    local winheight, winwidth = line:match("^set%s+winheight=(%d+)%s+winwidth=(%d+)$")
    if winheight then
      summary.window_size = {
        height = tonumber(winheight),
        width = tonumber(winwidth),
      }
    end
  end

  if #summary.tabs == 0 and #summary.buffers > 0 then
    summary.tabs[1] = { windows = #summary.windows > 0 and #summary.windows or 1 }
  end

  return summary
end

---Format a session summary for display
---@param summary? table Summary from create_session_summary
---@return string Formatted summary text
function Lib.format_session_summary(summary)
  if not summary then
    return "No session data"
  end

  local lines = {}

  if summary.cwd then
    table.insert(lines, "Directory: " .. summary.cwd)
    table.insert(lines, "")
  end

  if summary.modified_time then
    local date_str = vim.fn.strftime("%Y-%m-%d %H:%M:%S", summary.modified_time)
    local now = os.time()
    local diff = now - summary.modified_time
    local relative_time

    if diff < 60 then
      relative_time = "just now"
    elseif diff < 3600 then
      local mins = math.floor(diff / 60)
      relative_time = mins .. " minute" .. (mins == 1 and "" or "s") .. " ago"
    elseif diff < 86400 then
      local hours = math.floor(diff / 3600)
      relative_time = hours .. " hour" .. (hours == 1 and "" or "s") .. " ago"
    elseif diff < 604800 then
      local days = math.floor(diff / 86400)
      relative_time = days .. " day" .. (days == 1 and "" or "s") .. " ago"
    elseif diff < 2592000 then
      local weeks = math.floor(diff / 604800)
      relative_time = weeks .. " week" .. (weeks == 1 and "" or "s") .. " ago"
    else
      local months = math.floor(diff / 2592000)
      relative_time = months .. " month" .. (months == 1 and "" or "s") .. " ago"
    end

    table.insert(lines, "Last modified: " .. date_str .. " (" .. relative_time .. ")")
    table.insert(lines, "")
  end

  local file_types = {}
  for _, buffer in ipairs(summary.buffers) do
    local ext = buffer.path:match("%.([^%.]+)$")
    if ext then
      file_types[ext] = (file_types[ext] or 0) + 1
    else
      file_types["no ext"] = (file_types["no ext"] or 0) + 1
    end
  end

  local type_pairs = {}
  for ext, count in pairs(file_types) do
    table.insert(type_pairs, { ext = ext, count = count })
  end
  table.sort(type_pairs, function(a, b)
    return a.count > b.count
  end)

  local type_parts = {}
  for _, pair in ipairs(type_pairs) do
    table.insert(type_parts, pair.count .. " " .. pair.ext)
  end

  local tab_count = math.max(#summary.tabs, 1)
  local window_count = math.max(#summary.windows, 1)
  table.insert(
    lines,
    string.format(
      "Overview: %d tab%s, %d window%s, %d buffer%s",
      tab_count,
      tab_count == 1 and "" or "s",
      window_count,
      window_count == 1 and "" or "s",
      #summary.buffers,
      #summary.buffers == 1 and "" or "s"
    )
  )

  if #type_parts > 0 then
    table.insert(lines, "File types: " .. table.concat(type_parts, ", "))
  end

  if summary.current_buffer then
    local cursor_info = summary.cursor_line and (" (line " .. summary.cursor_line .. ")") or ""
    table.insert(lines, "")
    table.insert(lines, "Current: " .. summary.current_buffer .. cursor_info)
  end

  if summary.alternate_buffer then
    table.insert(lines, "Alternate: " .. summary.alternate_buffer)
  end

  if #summary.buffers > 0 then
    table.insert(lines, "")
    table.insert(lines, "Buffers:")
    for _, buffer in ipairs(summary.buffers) do
      local indicator = ""
      if buffer.path == summary.current_buffer then
        indicator = " *"
      elseif buffer.path == summary.alternate_buffer then
        indicator = " #"
      end

      local line_info = buffer.line and buffer.line > 1 and (":" .. buffer.line) or ""
      table.insert(lines, "  " .. buffer.path .. line_info .. indicator)
    end
  end

  if #summary.windows > 1 then
    local hsplits = 0
    local vsplits = 0
    for _, win in ipairs(summary.windows) do
      if win.type == "horizontal" then
        hsplits = hsplits + 1
      elseif win.type == "vertical" then
        vsplits = vsplits + 1
      end
    end
    if hsplits > 0 or vsplits > 0 then
      table.insert(lines, "")
      table.insert(lines, string.format("Layout: %d horizontal, %d vertical splits", hsplits, vsplits))
    end
  end

  return table.concat(lines, "\n")
end

---Resolve a file path relative to a session's cwd, handling absolute paths (/, ~, C:)
---@param file_path string The file path from the session (may be relative or absolute)
---@param session_cwd? string The session's working directory
---@return string The resolved absolute path
function Lib.resolve_filename_path(file_path, session_cwd)
  if file_path:match("^[~/]") or file_path:match("^%a:") then
    return vim.fn.fnamemodify(file_path, ":p")
  elseif session_cwd then
    local cwd = vim.fn.fnamemodify(session_cwd, ":p")
    return vim.fn.fnamemodify(vim.fs.joinpath(cwd, file_path), ":p")
  else
    return vim.fn.fnamemodify(file_path, ":p")
  end
end

---Generate preview content for a session based on preview mode
---@param session_path string Path to the session file
---@param previewer? 'summary'|'active_buffer'|fun(session_name:string, session_filename:string, session_lines:string[]):lines:string[],filetype:string?
---@return string[]|nil lines Array of lines for preview, or nil if no preview
---@return string|nil filetype Optional filetype for syntax highlighting
function Lib.get_session_preview(session_path, previewer)
  previewer = previewer or "summary"

  if previewer == "summary" then
    local summary = Lib.create_session_summary(session_path)
    local formatted = Lib.format_session_summary(summary)
    return vim.split(formatted, "\n"), nil
  end

  if previewer == "active_buffer" then
    local summary = Lib.create_session_summary(session_path)
    if not summary or not summary.current_buffer then
      return { "No active buffer in session" }, nil
    end

    local file_name = Lib.resolve_filename_path(summary.current_buffer, summary.cwd)

    local text = preview_text(file_name, max_preview_bytes)
    if not text then
      return { "Active file unavailable, binary or larger than 1 MiB" }, nil
    end

    local lines = vim.split(text, "\r?\n")
    local ft = vim.filetype.match({ filename = file_name })
    local filetype = ft or ""

    return lines, filetype
  end

  if type(previewer) == "function" then
    local session_name = Lib.escaped_session_path_to_session_name(session_path)
    local session_filename = vim.fn.fnamemodify(session_path, ":t")
    local text = preview_text(session_path, max_session_bytes)
    if not text then
      return nil, nil
    end
    local session_lines = vim.split(text, "\r?\n")
    local lines, filetype = previewer(session_name, session_filename, session_lines)
    return lines, filetype
  end

  return nil, nil
end

return Lib
