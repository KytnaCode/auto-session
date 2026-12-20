local Config = require("auto-session.config")
local Lib = require("auto-session.lib")
local AutoSession = require("auto-session")

local function is_available()
  if vim.fn.exists(":FzfLua") ~= 2 then
    return false
  end

  local ok, fzf = pcall(require, "fzf-lua")
  return ok and fzf
end

local function on_session_selected(session)
  -- Defer session loading function to fix issue with Fzf and terminal sessions:
  -- https://github.com/rmagatti/auto-session/issues/391
  vim.defer_fn(function()
    AutoSession.autosave_and_restore(session.session_name)
  end, 50)
end

local function on_session_deleted(session)
  AutoSession.delete_session_file(session.path, session.display_name)
end

local function on_alternate_session(_)
  vim.schedule(function()
    local alternate_session_name = Lib.get_alternate_session_name(Config.session_lens.session_control)
    if alternate_session_name then
      AutoSession.autosave_and_restore(alternate_session_name)
    end
  end)
end

local function on_copy_session(session)
  local new_name = vim.fn.input("New session name: ", session.session_name)
  if not new_name or new_name == "" or new_name == session.session_name then
    return
  end
  AutoSession.copy_session_file(session.path, new_name)
end

---Map Vim-style modifier keys to fzf-lua notation
---@param config_keymap? string|table|nil Mapping from Config.session_lens.mappings
---@return string # keymap suitable for fzf-lua
local function config_to_fzf_key_binding(config_keymap)
  if not config_keymap then
    return ""
  end

  -- only support insert mode keymaps for now
  local key = type(config_keymap) == "table" and config_keymap[2] or config_keymap

  ---@cast key string

  key = key:gsub("<[cC]%-", "ctrl-")
  key = key:gsub("<[sS]%-", "shift-")
  key = key:gsub("<[aA]%-", "alt-")
  key = key:gsub("<[mM]%-", "alt-")

  -- Remove angle brackets
  key = key:gsub("[<>]", "")

  return key
end

local function open_session_picker()
  local keymaps = Config.session_lens.mappings or {}

  local fzf_lua = require("fzf-lua")
  local fzf_path = require("fzf-lua.path")

  -- Fzf returns text, not the row object. Keep the rows we showed and
  -- refuse duplicate labels instead of picking a file by directory order.
  local rows = {}
  local function find_session_by_display_name(selected)
    local row = selected and rows[selected[1]]
    if not row then
      Lib.logger.error("Unknown or ambiguous session label. Use the full session name.")
      return nil
    end
    return row
  end
  local function action(callback)
    return function(selected)
      local row = find_session_by_display_name(selected)
      if row then
        callback(row)
      end
    end
  end

  local previewer
  local preview

  if Config.session_lens.previewer == "active_buffer" then
    -- Pass the active file to fzf-lua's file previewer so it can infer
    -- syntax from the filename. Other previews supply lines directly.
    local SessionPreviewer = require("fzf-lua.previewer.builtin").buffer_or_file:extend()

    -- Translate from session display name to session file name for preview
    function SessionPreviewer:entry_to_file(entry_str)
      local session = find_session_by_display_name({ entry_str })

      if not session or not session.path then
        return nil
      end

      local summary = Lib.create_session_summary(session.path)
      if not summary or not summary.current_buffer then
        return nil
      end

      local file_name = Lib.resolve_filename_path(summary.current_buffer, summary.cwd)

      if not Lib.can_preview_file(file_name) then
        return nil
      end
      ---@diagnostic disable-next-line: undefined-field
      return fzf_path.entry_to_file(file_name, self.opts)
    end

    previewer = {
      _ctor = function()
        return SessionPreviewer:new()
      end,
    }
  else
    preview = function(items)
      if not items or #items == 0 then
        return ""
      end

      local session = find_session_by_display_name({ items[1] })
      if not session or not session.path then
        return "No session found"
      end

      local preview_lines = Lib.get_session_preview(session.path, Config.session_lens.previewer)
      if not preview_lines then
        return "No preview available"
      end

      return table.concat(preview_lines, "\n")
    end
  end

  fzf_lua.fzf_exec(function(fzf_cb)
    local sessions = Lib.get_session_list(AutoSession.get_root_dir())
    rows = {}
    for _, session in ipairs(sessions) do
      local label = session.display_name
      rows[label] = rows[label] == nil and session or false
      fzf_cb(label)
    end
    fzf_cb()
  end, {
    fzf_opts = {
      ["--prompt"] = "Sessions> ",
    },
    _headers = { "actions" },
    actions = {
      ["default"] = action(on_session_selected),
      [config_to_fzf_key_binding(keymaps.delete_session)] = {
        fn = action(on_session_deleted),
        header = "delete",
        reload = true,
      },
      [config_to_fzf_key_binding(keymaps.alternate_session)] = {
        fn = on_alternate_session,
        header = "alternate",
      },
      [config_to_fzf_key_binding(keymaps.copy_session)] = {
        fn = action(on_copy_session),
        header = "copy",
        reload = true,
      },
    },
    winopts = vim.tbl_extend("force", {
      preview = {
        hidden = true,
      },
    }, Config.session_lens.picker_opts or {}),

    -- for previews where we set the lines directly
    preview = preview,

    -- for previews that use a filename
    previewer = previewer,
  })
end

---@type Picker
local M = {
  is_available = is_available,
  open_session_picker = open_session_picker,
}

return M
