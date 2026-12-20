-- A standalone :PlenaryBustedFile can inherit the user's data directory.
-- Refuse to set up or clean sessions until the isolated init has run.
local data = vim.fn.stdpath("data")
assert(vim.g.auto_session_test_data == data, "Run the tests with make and scripts/minimal_init.lua")

local function check_directories()
  local parent = vim.fs.dirname(data)
  for _, path in ipairs({ vim.fs.dirname(parent), parent, data, data .. "/sessions", data .. "/auto_session" }) do
    local stat, _, code = vim.uv.fs_lstat(path)
    assert(code == "ENOENT" or stat and stat.type == "directory", "Unsafe test directory: " .. path)
  end
end
check_directories()

local asLib = require("auto-session.lib")
local M = {}

-- Real headless launches skip automatic session management. Enable it
-- only inside test processes so startup and exit policies can be exercised.
vim.fn.setenv("AUTOSESSION_UNIT_TESTING", "1")

function M.escapeSessionName(session_name)
  return asLib.percent_encode(session_name)
end

function M.legacyEscapeSessionName(session_name)
  if vim.fn.has("win32") == 1 then
    -- Derive expected legacy paths independently of the plugin encoder.
    local temp = session_name:gsub(":", "++")
    if not vim.o.shellslash then
      temp = temp:gsub("\\", "-")
    end
    return temp:gsub("/", "-")
  else
    return session_name:gsub("/", "%%")
  end
end

function M.makeSessionPath(session_name)
  return M.session_dir .. M.escapeSessionName(session_name) .. ".vim"
end

M.tests_base_dir = "tests"

M.test_file = M.tests_base_dir .. "/test_files/test.txt"
M.other_file = M.tests_base_dir .. "/test_files/other.txt"

-- scripts/minimal_init.lua points stdpath("data") inside this checkout.
M.session_dir = data .. "/sessions/"

M.session_control_dir = data .. "/auto_session/"

-- Construct the session name for the current directory
M.default_session_name = vim.fn.getcwd()

M.default_session_path = M.makeSessionPath(M.default_session_name)
M.default_session_path_legacy = M.session_dir .. M.legacyEscapeSessionName(M.default_session_name) .. ".vim"

M.default_session_control_name = "session_control.json"
M.default_session_control_path = M.session_control_dir .. M.default_session_control_name

M.named_session_name = "mysession"
M.named_session_path = M.session_dir .. M.named_session_name .. ".vim"

function M.fileHasString(path, text)
  for _, line in ipairs(vim.fn.readfile(path)) do
    if line:find(text, 1, true) then
      return true
    end
  end
  return false
end

function M.sessionHasFile(path, file)
  local count = 0
  for _, line in ipairs(vim.fn.readfile(path)) do
    if line:find("badd ", 1, true) and line:gsub("\\", "/"):find(file:gsub("\\", "/"), 1, true) then
      count = count + 1
    end
  end
  return count == 1
end

function M.assertSessionHasFile(session_path, file)
  ---@diagnostic disable-next-line: undefined-field
  assert.equals(true, M.sessionHasFile(session_path, file))
end

function M.assertSessionDoesNotHaveFile(session_path, file)
  ---@diagnostic disable-next-line: undefined-field
  assert.equals(false, M.sessionHasFile(session_path, file))
end

---Only remove generated files within the test directory.
local function clear_files(dir)
  if vim.fn.isdirectory(dir) == 0 then
    return
  end
  for _, name in ipairs(vim.fn.readdir(dir)) do
    if name:match("%.vim$") or name:match("%.vim%.shada$") or name == M.default_session_control_name then
      vim.fn.delete(vim.fs.joinpath(dir, name))
    end
  end
end

---Clear session directory, session control file, and delete all buffers
function M.clearSessionFilesAndBuffers()
  check_directories()
  clear_files(M.session_dir)
  clear_files(M.session_control_dir)
  vim.cmd("silent %bw")
end

function M.createFile(file_path)
  vim.cmd("ene | w " .. file_path:gsub("%%", "\\%%") .. " | bw")
  assert.True(vim.fn.filereadable(file_path) ~= 0)
end

return M
