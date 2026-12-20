-- Picker history is optional. Only successful restores rotate the two paths.
-- A damaged history file must never turn a successful restore into an error.
local Lib = require("auto-session.lib")
local Storage = require("auto-session.storage")
local uv = vim.uv
local M = {}

local function location(options)
  local name = options.control_filename
  assert(
    type(name) == "string" and name ~= "" and not name:find("[/\\:%z]") and not name:match("[%. ]$"),
    "Expected a picker history basename"
  )
  assert(not name:lower():match("%.vim$") and not name:lower():find(".vim.", 1, true), "Reserved session filename")
  return Lib.storage_dir(options.control_dir) .. name
end

-- Bound reads before decoding. Do not follow links or block on a pipe.
-- Refuse unrelated JSON instead of adopting it as writable picker history.
local function load(path)
  local version = Storage.entry(path)
  if not version then
    return {}
  end
  assert(version.type == "file" and version.nlink == 1 and version.size <= 1024 * 1024, "Unsafe history file")
  local flags = bit.bor(uv.constants.O_RDONLY, uv.constants.O_NONBLOCK or 0, uv.constants.O_NOFOLLOW or 0)
  local fd = assert(uv.fs_open(path, flags, 0))
  local same = Storage.same_version(version, uv.fs_fstat(fd))
  local data = same and uv.fs_read(fd, version.size, 0)
  uv.fs_close(fd)
  assert(data and #data == version.size, "Cannot read picker history")
  local result = vim.json.decode(data)
  assert(type(result) == "table" and not vim.islist(result), "Invalid picker history")
  for key, value in pairs(result) do
    assert(
      (key == "current" or key == "alternate") and type(value) == "string" and value ~= "" and not value:find("%z"),
      "Invalid picker history entry"
    )
  end
  return result, version
end

function M.load(path)
  local ok, record = pcall(load, path)
  return ok and record or {}
end

function M.read(options)
  local ok, path = pcall(location, options)
  return ok and M.load(path) or {}
end

local function update(options, session_path)
  local path = location(options)
  Lib.init_dir(vim.fs.dirname(path))
  -- A busy history is expendable. Never delay a restore on a stale lock.
  Storage.locked(path, function()
    local record, version = load(path)
    if record.current ~= session_path then
      record.alternate, record.current = record.current, session_path
      require("auto-session.atomic").write_metadata(path, version, vim.json.encode(record))
    end
  end, true)
end

function M.record(options, session_path)
  local ok, err = pcall(update, options, session_path)
  if not ok then
    Lib.logger.warn("Could not update picker history", err)
  end
end

return M
