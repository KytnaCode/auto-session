local Logger = require("auto-session.logger")

local Lib = {
  logger = Logger:new(),
  _VIM_FALSE = 0,
  _VIM_TRUE = 1,
}

local uv = vim.uv

---Returns the current session name. For an automatically generated session name, it
---will just be the same as vim.fn.getcwd(). For a named session, it will be the name
---without .vim
---@param tail_only? boolean Only return the last part of a path based session name
---@return string The current session name
function Lib.current_session_name(tail_only)
  tail_only = tail_only or false
  -- get the filename without the extension
  local file_name = vim.fn.fnamemodify(vim.v.this_session, ":t:r")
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

---Makes sure the directory ends in a slash
---Also creates it if necessary
---Falls back to vim.fn.stdpath "data" .. "/sessions/" if the directory is invalid for some reason
---@param root_dir string The session root directory
---@return string The validated session root directory with a trailing path separator
function Lib.validate_root_dir(root_dir)
  root_dir = Lib.ensure_trailing_separator(Lib.expand(root_dir))

  if vim.fn.isdirectory(root_dir) == Lib._VIM_FALSE then
    vim.fn.mkdir(root_dir, "p")

    -- NOTE: I don't think the code below will ever be triggered because the call to mkdir
    -- above will throw an error if it can't make the directory
    if vim.fn.isdirectory(Lib.expand(root_dir)) == Lib._VIM_FALSE then
      local fallback = vim.fn.stdpath("data") .. "/sessions/"
      vim.cmd(
        "echoerr 'Invalid auto_session_root_dir. "
          .. "Path does not exist or is not a directory. "
          .. string.format("Defaulting to %s.", fallback)
      )
      return fallback
    end
  end
  return root_dir
end

function Lib.init_dir(dir)
  if vim.fn.isdirectory(Lib.expand(dir)) == Lib._VIM_FALSE then
    vim.fn.mkdir(dir, "p")
  end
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
  dir = dir:gsub("++", ":")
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
  -- need to escape forward slash as well for windows, see issue #202
  dir = dir:gsub("/", "-")

  return dir
end

local IS_WIN32 = vim.fn.has("win32") == Lib._VIM_TRUE

-- Modified from: https://gist.github.com/liukun/f9ce7d6d14fa45fe9b924a3eed5c3d99
---Converts a character to it's hex representation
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

  -- Have to encode path separators for both unix and windows. also
  -- encode the invalid windows characters and a few others for portabiltiy
  -- This also works correctly with unicode characters (i.e. they are
  -- not encoded)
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
---This string is not escaped for use in Vim commands. For that, call Lib.escape_for_vim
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
---This string is not escaped for use in Vim commands. For that, call Lib.escape_for_vim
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

---Returns true if file_name is in the legacy format
---@param file_name string The filename to look at
---@return boolean True if file_name is in the legacy format
function Lib.is_legacy_file_name(file_name)
  -- print(file_name)
  if IS_WIN32 then
    return file_name:match("^[%a]++") ~= nil
  end

  -- if it's all alphanumeric, it's not
  if file_name:match("^[%w]+%.vim$") then
    return false
  end

  -- print("does it start with %?: " .. file_name)

  -- if it doesn't start with %, it's not
  if file_name:sub(1, 1) ~= "%" then
    return false
  end

  -- print("is it url encoded?: " .. file_name)

  -- check each characters after each % to make sure
  -- they're hexadecimal
  for encoded in file_name:gmatch("%%..") do
    local hex = encoded:sub(2)
    if not hex:match("^%x%x$") then
      return true
    end
  end

  return false
end

---Returns a string escaped for use in Ex commands with file paths
---@param str string The string to vim escape
---@return string The string escaped for use with vim.cmd
function Lib.escape_string_for_vim(str)
  return vim.fn.fnameescape(str)
end

-- NOTE: expand has the side effect of canonicalizing the path
-- separators on windows, meaning if it's a mix of \ and /, it
-- will come out of expand with all \ (or, if shellslash is on,
-- all /)

---Get the full path for the passed in path
---@param file_or_dir string
---@return string
function Lib.expand(file_or_dir)
  -- The nosuf argument bypasses 'wildignore' without changing editor options.
  return vim.fn.expand(file_or_dir, true)
end

function Lib.has_open_buffers()
  local result = false
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.fn.bufloaded(bufnr) then
      local bufname = vim.api.nvim_buf_get_name(bufnr)
      if bufname ~= "" then
        if vim.fn.bufwinnr(bufnr) ~= -1 then
          if result then
            result = true
            Lib.logger.debug("There are buffer(s) present: ")
          end
          Lib.logger.debug({ bufname = bufname })
        end
      end
    end
  end
  return result
end

---Iterate over the tabpages and then the windows and close any window that has a buffer that isn't backed by
---a real file
---@param opts? boolean|AutoSession.CloseUnsupportedWindowsOpts
function Lib.close_unsupported_windows(opts)
  local preserve_filetypes = {}
  local preserve_buftypes = {}

  if type(opts) == "table" then
    preserve_filetypes = opts.preserve_filetypes or {}
    preserve_buftypes = opts.preserve_buftypes or {}
  end

  local tabpages = vim.api.nvim_list_tabpages()
  for _, tabpage in ipairs(tabpages) do
    local windows = vim.api.nvim_tabpage_list_wins(tabpage)
    for _, window in ipairs(windows) do
      -- Never try to close the last window of the last tab
      if vim.fn.tabpagenr("$") == 1 and vim.fn.winnr("$") == 1 then
        return
      end
      -- Sometimes closing one window can affect another so wrap in pcall
      local success, buffer = pcall(vim.api.nvim_win_get_buf, window)
      if success then
        ---@cast buffer integer
        local file_name = vim.api.nvim_buf_get_name(buffer)
        local buf_type = vim.api.nvim_get_option_value("buftype", { buf = buffer })
        local file_type = vim.api.nvim_get_option_value("filetype", { buf = buffer })
        -- Lib.logger.debug("file_name: " .. file_name .. " buf_type: " .. buf_type)
        local preserve_window = vim.tbl_contains(preserve_buftypes, buf_type)
          or vim.tbl_contains(preserve_filetypes, file_type)

        if vim.fn.filereadable(file_name) == 0 and buf_type ~= "terminal" and not preserve_window then
          Lib.logger.debug("closing window: " .. window .. " file_name: " .. file_name .. " buf_type: " .. buf_type)

          vim.api.nvim_win_close(window, true)
        end
      else
        Lib.logger.debug("Windows: " .. vim.inspect(windows) .. " window is no longer valid: " .. window)
      end
    end
  end
end

---Convert a session file name to a session_name that can be passed to SessionRestore/Delete.
---Although, those commands should also take a session name ending in .vim
---@param escaped_session_name string The session file name. It should not have a path component
---@return string session_name The session name, suitable for display or passing to other cmds
function Lib.escaped_session_name_to_session_name(escaped_session_name)
  return (Lib.unescape_session_name(escaped_session_name):gsub("%.vim$", ""))
end

---Get session name from escaped session path
---@param escaped_session_path string The session path, likely from vim.v.this_session
---@return string session_name
function Lib.escaped_session_path_to_session_name(escaped_session_path)
  return Lib.escaped_session_name_to_session_name(vim.fn.fnamemodify(escaped_session_path, ":t"))
end

---Get the session displayname as a table of components. Index 1 will always be the session
---name (but not file name) with any annotations coming after (like git branch)
---@param escaped_session_name string The session file name. It should not have a path component
---@return table The session name components
function Lib.get_session_display_name_as_table(escaped_session_name)
  -- session name contains a |, split on that and get git branch
  local session_name = Lib.escaped_session_name_to_session_name(escaped_session_name)
  local splits = vim.split(session_name, "|")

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

---Convert a session file name to a display name The result cannot be used with commands
---like SessionRestore/SessionDelete as it might have additional annotations (like a git branch)
---@param escaped_session_name string The session file name. It should not have a path component
---@return string session_display_name The session name suitable for display
function Lib.get_session_display_name(escaped_session_name)
  local splits = Lib.get_session_display_name_as_table(escaped_session_name)

  return table.concat(splits, " ")
end

---Returns if a session is a named session or not (i.e. from a cwd)
---@param session_file_name string The session_file_name. It should not have a path component
---@return boolean Whether the session is a named session (e.g. mysession.vim or one
---generated from a directory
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
  local fd = uv.fs_open(path, "r", 0)
  if not fd then
    return nil, false
  end
  local head = uv.fs_read(fd, 128, 0)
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
  return native, complete
end

---Return nil on failure so callers never treat an unreadable file as extra commands.
---@return boolean? native
function Lib.is_native_session(path)
  return (inspect_script(path, false))
end

---Allow custom scripts on restore. Only newly generated sessions must be native.
---@return boolean
function Lib.is_complete_session(path, require_native)
  local native, complete = inspect_script(path, true)
  return complete and (not require_native or native == true)
end

-- A name ending in x.vim can also be another layout's extra commands.
local function session_stat(path)
  if not vim.endswith(path, ".vim") then
    return nil
  end
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil
  end
  if vim.endswith(path, "x.vim") and not Lib.is_native_session(path) then
    return nil
  end
  return stat
end

---@param session_path string Full filename, including the .vim suffix
---@return boolean
function Lib.is_session_file(session_path)
  return session_stat(session_path) ~= nil
end

---Decodes the contents of session_control_file_path as a JSON object and returns it.
---Returns an empty table if the file doesn't exist or if the contents couldn't be decoded
---@param session_control_file_path string
---@return table Contents of the decoded JSON file, or an empty table
function Lib.load_session_control_file(session_control_file_path)
  -- No file, return empty table
  if vim.fn.filereadable(session_control_file_path) ~= 1 then
    return {}
  end

  local file_lines = vim.fn.readfile(session_control_file_path)
  local content = table.concat(file_lines, " ")

  local success, json = pcall(vim.json.decode, content)

  -- Failed to decode, return an empty table
  if not success or not json then
    return {}
  end

  return json --[[@as table]]
end

local function decode_filename(file)
  if Lib.is_legacy_file_name(file) then
    return (Lib.legacy_unescape_session_name(file):gsub("%.vim$", ""))
  end
  return Lib.escaped_session_name_to_session_name(file)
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
      latest, time = file, stat.mtime
    end
  end
  return latest and decode_filename(latest)
end

---Complete literal prefixes, including characters such as "[" and "%".
---@return string[]
function Lib.complete_session_for_dir(session_dir, arg_lead)
  local names = {}
  if vim.fn.isdirectory(session_dir) == 1 then
    for _, file in ipairs(vim.fn.readdir(session_dir)) do
      if Lib.is_session_file(vim.fs.joinpath(session_dir, file)) then
        local name = decode_filename(file)
        if vim.startswith(name, arg_lead) then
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
---@return table|nil Results of successful commands
---@return boolean failed Whether any hook threw an error
function Lib.run_hook_cmds(cmds, hook_name, arg)
  if Lib.is_empty_table(cmds) then
    return nil, false
  end

  local failed = false
  local results = {}
  for _, cmd in ipairs(cmds) do
    Lib.logger.debug(string.format("Running %s command: %s", hook_name, cmd))
    local success, result

    if type(cmd) == "function" then
      success, result = pcall(cmd, arg)
    else
      ---@diagnostic disable-next-line: param-type-not-match
      success, result = pcall(vim.cmd, cmd)
    end

    if not success then
      failed = true
      Lib.logger.error(string.format("Error running %s. error: %s", cmd, result))
    else
      table.insert(results, result)
    end
  end
  return results, failed
end

---Split any strings on newlines and add each one to the output table
---Also flatten any embedded tables and and their values into the root table
---(non recursive so only one level deep)
---@param input table|nil
---@return table The flattened table
function Lib.flatten_table_and_split_strings(input)
  local output = {}

  if not input then
    return output
  end

  local function add_value_to_output(value)
    Lib.logger.debug("value: ", value)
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
---@field session_name string
---@field display_name_component string
---@field annotation_component string
---@field display_name string
---@field file_name string
---@field path string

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

  return vim.tbl_map(function(file_name)
    local session_name
    local display_name_component

    -- an annotation about the session, added to display_name after any path processing
    local annotation = ""
    if Lib.is_legacy_file_name(file_name) then
      session_name = (Lib.legacy_unescape_session_name(file_name):gsub("%.vim$", ""))
      display_name_component = session_name
      annotation = " (legacy)"
    else
      session_name = Lib.escaped_session_name_to_session_name(file_name)
      display_name_component = session_name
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

    return {
      session_name = session_name,
      -- include the components in case telescope wants to shorten the path
      display_name_component = display_name_component,
      annotation_component = annotation,
      display_name = display_name,
      file_name = file_name,
      path = vim.fs.joinpath(sessions_dir, file_name),
    }
  end, files)
end

---Get the name of the alternate session stored in the session control file
---@return string|nil name of the alternate session, suitable for calls to LoadSession
function Lib.get_alternate_session_name(session_control_conf)
  if not session_control_conf then
    Lib.logger.error("No session_control in config!")
    return nil
  end

  local filepath = vim.fn.expand(session_control_conf.control_dir) .. session_control_conf.control_filename

  if vim.fn.filereadable(filepath) == 0 then
    return nil
  end

  local json = Lib.load_session_control_file(filepath)

  local sessions = {
    current = json.current,
    alternate = json.alternate,
  }

  Lib.logger.debug("get_alternate_session_name", { sessions = sessions, json = json })

  if sessions.current == sessions.alternate then
    Lib.logger.info("Current session is the same as alternate, returning nil")
    return nil
  end

  if not sessions.alternate then
    return nil
  end

  local file_name = vim.fn.fnamemodify(sessions.alternate, ":t")
  if Lib.is_legacy_file_name(file_name) then
    return (Lib.legacy_unescape_session_name(file_name):gsub("%.vim$", ""))
  end
  return Lib.escaped_session_name_to_session_name(file_name)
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

  -- NOTE: By including these in the session name, there's the possibility of a collision
  -- with an actual directory named session_name|branch_name. Meaning, that if someone
  -- created a session in session_name (while branch_name is checked out) and then also
  -- went to edit in a directory literally called session_name|branch_name. the sessions
  -- would collide. Obviously, that's not perfect but I think it's an ok price to pay to
  -- get branch specific sessions and still have a cwd derived text key to identify sessions
  -- that can be used everywhere, including :SessionRestore

  local combined_session_name = session_name .. "|" .. git_branch_name

  if custom_tag then
    combined_session_name = combined_session_name .. "|" .. custom_tag
  end

  return combined_session_name
end

---Run in a libuv worker. Only native scripts determine expiry. Never follow
---symlinks or remove a companion before its primary has been removed.
---@param session_dir string Session directory with a trailing separator
---@param minutes number
---@return string JSON array of removed session filenames
function Lib.purge_old_sessions(session_dir, minutes)
  if minutes <= 0 then
    return "[]"
  end
  -- Workers have a separate Lua state and cannot capture module upvalues.
  local fs = vim.uv
  local scan = fs.fs_scandir(session_dir)
  if not scan then
    return "[]"
  end
  local cutoff = os.time() - minutes * 60
  local removed = {}

  local function regular(path)
    local stat = fs.fs_lstat(path)
    if stat and stat.type == "file" then
      return stat
    end
  end

  local function native(path)
    local fd = fs.fs_open(path, "r", 0)
    if not fd then
      return nil
    end
    local header = fs.fs_read(fd, 128, 0)
    fs.fs_close(fd)
    return header and header:match("^%s*let%s+SessionLoad%s*=%s*1%f[%D]") ~= nil
  end

  local function unchanged(path, before)
    local now = regular(path)
    return now
      and now.ino == before.ino
      and now.dev == before.dev
      and now.size == before.size
      and now.mtime.sec == before.mtime.sec
      and now.mtime.nsec == before.mtime.nsec
  end

  while true do
    local name = fs.fs_scandir_next(scan)
    if not name then
      break
    end
    local path = session_dir .. name
    local stat = name:match("%.vim$") and regular(path)
    if stat and stat.atime.sec < cutoff and native(path) then
      local extra = path:gsub("%.vim$", "x.vim")
      local shada = path .. ".shada"
      local commands, history = regular(extra), regular(shada)
      if unchanged(path, stat) and fs.fs_unlink(path) then
        table.insert(removed, name)
        if commands and native(extra) == false and unchanged(extra, commands) and not fs.fs_lstat(path) then
          fs.fs_unlink(extra)
        end
        if history and unchanged(shada, history) and not fs.fs_lstat(path) then
          fs.fs_unlink(shada)
        end
      end
    end
  end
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
      if buf_ft and vim.tbl_contains(filetypes_to_ignore, buf_ft) then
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

---Parse a session file and generate a summary table, including a
---list of open buffers
---@param session_path string Path to the session file
---@return table|nil Summary containing tabs, windows, buffers, and cwd
function Lib.create_session_summary(session_path)
  if vim.fn.filereadable(session_path) ~= 1 then
    return nil
  end

  local lines = vim.fn.readfile(session_path)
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

  for _, line in ipairs(lines) do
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
    for i, buffer in ipairs(summary.buffers) do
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

    if vim.fn.filereadable(file_name) ~= 1 then
      return { "Active buffer file not found: " .. summary.current_buffer }, nil
    end

    local lines = vim.fn.readfile(file_name)
    local ft = vim.filetype.match({ filename = file_name })
    local filetype = ft or ""

    return lines, filetype
  end

  if type(previewer) == "function" then
    local session_name = Lib.escaped_session_path_to_session_name(session_path)
    local session_filename = vim.fn.fnamemodify(session_path, ":t")
    local session_lines = vim.fn.readfile(session_path)
    local lines, filetype = previewer(session_name, session_filename, session_lines)
    return lines, filetype
  end

  return nil, nil
end

return Lib
