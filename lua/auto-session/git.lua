local AutoSession = require("auto-session")
local Config = require("auto-session.config")
local Lib = require("auto-session.lib")

local uv = vim.uv

local M = {}

M.uv_git_watcher = nil

---@param cwd string current working directory
---@param towatch string file to watch, should be something like .git/HEAD
---@return string
local function resolve_watch_path(cwd, towatch)
  local git_path = towatch:gsub("^%.git[/\\]", "")
  local out = vim.fn.systemlist({ "git", "-C", cwd, "rev-parse", "--path-format=absolute", "--git-path", git_path })

  if vim.v.shell_error ~= 0 or not out[1] or out[1] == "" then
    return vim.fs.normalize(vim.fs.joinpath(cwd, towatch))
  end

  return vim.fs.normalize(out[1])
end

function M.on_git_watch_event(cwd, current_branch)
  local new_branch = Lib.get_git_branch_name(cwd, Config.git_use_branch_name)

  if not new_branch or not current_branch or new_branch == current_branch then
    return
  end

  Lib.logger.debug("Git: branch changed, cur: " .. current_branch .. ", new: " .. new_branch)

  -- HEAD already names the incoming branch. Build the outgoing directory
  -- key from the captured branch so autosave cannot overwrite the new one.
  -- Branch switching uses directory keys even if a manual session was open.
  if Config.auto_save then
    local custom_tag = Config.custom_session_tag and Config.custom_session_tag(cwd) or nil
    local session_name = Lib.combine_session_name_with_git_and_tag(cwd, current_branch, custom_tag, false)

    -- Set vim.v.this_session to one named for current_branch (otherwise it would save to new_branch)
    -- And set manually_named_session = true so we use that name
    vim.v.this_session = AutoSession.get_root_dir() .. Lib.escape_session_name(session_name) .. ".vim"
    AutoSession.manually_named_session = true
    AutoSession.auto_save_session()

    -- We don't want to keep using this name so clear the flag here
    AutoSession.manually_named_session = false
  end

  if Lib.has_modified_buffers() then
    vim.ui.select({ "Yes", "No" }, {
      prompt = 'Unsaved changes! Really restore session for branch: "' .. new_branch .. '"?',
      format_item = function(item)
        return item
      end,
    }, function(choice)
      if choice == "Yes" then
        AutoSession.auto_restore_session()
      else
        AutoSession.disable_auto_save()
        vim.notify(
          "Session restore cancelled. Auto-save disabled.\nAfter saving your changes, run :AutoSession restore\nto load the session for branch: "
            .. new_branch
        )
      end
    end)
  else
    -- No modified buffers, proceed with auto-restore
    AutoSession.auto_restore_session()
  end
end

-- Each watcher owns its debounce timer. Stop both before switching roots,
-- and ignore queued callbacks whose handle is no longer current.
local cancel_pending

function M.stop_watcher()
  if M.uv_git_watcher then
    M.uv_git_watcher:stop()
    M.uv_git_watcher:close()
    M.uv_git_watcher = nil
    cancel_pending()
    cancel_pending = nil
  end
end

---Watch the repository HEAD, including worktrees and nested directories.
---@param cwd string
---@param towatch string
function M.start_watcher(cwd, towatch)
  M.stop_watcher()
  local current_branch = Lib.get_git_branch_name(cwd, Config.git_use_branch_name)
  local watch_path = resolve_watch_path(cwd, towatch)
  local watcher = assert(uv.new_fs_event())
  M.uv_git_watcher = watcher

  local on_change
  on_change, cancel_pending = Lib.debounce(function(err)
    if watcher ~= M.uv_git_watcher then
      return
    end
    if err then
      Lib.logger.error("Error watching Git HEAD: " .. err)
      M.stop_watcher()
      return
    end
    M.on_git_watch_event(cwd, current_branch)
    -- Git may replace the watched inode. A restore can already have
    -- installed a different watcher, which must retain ownership.
    if watcher == M.uv_git_watcher then
      M.start_watcher(cwd, towatch)
    end
  end, { ms = 100 })
  local _, err = watcher:start(watch_path, {}, on_change)
  if err then
    M.stop_watcher()
    Lib.logger.debug("Could not watch Git HEAD: " .. err)
  end
end

return M
