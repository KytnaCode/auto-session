-- One native :restart! transfers one verified layout. No command string or
-- temporary script contains a user-supplied name. An ordinary restart! has
-- no request and keeps the existing automatic startup policy.
local Lib = require("auto-session.lib")
local Storage = require("auto-session.storage")
local M = { outgoing = false }

local key = "NVIM_AUTO_SESSION_RESTART"
if vim.v.startreason == "restart!" then
  M.incoming = vim.env[key]
end
vim.env[key] = nil

local function warn(message)
  vim.notify("AutoSession restart: " .. message, vim.log.levels.WARN)
  return false
end

function M.supported()
  return vim.fn.exists(":restart") == 2 and vim.fn.exists("v:startreason") == 1 and vim.fn.exists("v:exitreason") == 1
end

-- Verify the generation recorded by the writer, not whatever occupies its
-- filename when a post-save hook returns.
function M.capture(request, path, version, manual)
  request.file = vim.fn.fnamemodify(path, ":t")
  request.manual = manual
  request.stamp = Storage.layout_stamp(path)
  assert(Storage.same_version(version, vim.uv.fs_stat(path)), "Restart session was replaced")
end

local function launch(save)
  if Lib.has_modified_buffers() then
    return warn("Save or discard modified buffers first")
  end
  local request = {}
  if not save(nil, request) or request.observer_failed then
    return warn("Empty layout, skipped save or failed write. Staying in this editor. Check :messages.")
  end
  assert(not Lib.has_modified_buffers(), "A save hook left unsaved edits")
  assert(request.stamp == Storage.layout_stamp(vim.v.this_session), "Layout changed after saving")
  vim.env[key] = vim.json.encode(request)
  vim.cmd("restart!")
  return true
end

function M.start(save)
  if not M.supported() then
    return warn("Requires native restart support (Neovim 0.12.5 or newer)")
  end
  if M.outgoing then
    return false
  end
  M.outgoing = true
  local ok, result = pcall(launch, save)
  -- Successful restart exits the process. If Neovim refuses, neither a
  -- stale request nor the exit-save guard may survive the command.
  vim.env[key] = nil
  M.outgoing = false
  if not ok then
    return warn(tostring(result))
  end
  return result
end

function M.restore(payload, session)
  local request = vim.json.decode(payload)
  local name, legacy = Lib.session_identity(request.file)
  assert(
    name and not legacy and type(request.manual) == "boolean" and type(request.stamp) == "string",
    "Invalid restart request"
  )
  -- Never source an arbitrary path from the environment or attempt legacy
  -- migration. A different root or a replaced file fails the stamp check.
  local path = session.get_root_dir() .. request.file
  local previous = session.manually_named_session
  session.manually_named_session = request.manual
  local restored = session.restore_session_file(path, {
    is_startup_autorestore = true,
    is_autorestore = true,
    show_message = false,
    restart_stamp = request.stamp,
  })
  if not restored then
    session.manually_named_session = previous
  end
  return restored
end

return M
