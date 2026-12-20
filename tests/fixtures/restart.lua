-- Both editors load this file. No configuration or plugin manager is shared.
local root = vim.fn.getcwd() .. "/"
local mode = vim.env.SESSION_RESTART_CASE
local incoming = vim.v.startreason == "restart!"
vim.opt.rtp:prepend(vim.env.SESSION_RESTART_PLUGIN)
vim.env.AUTOSESSION_UNIT_TESTING, vim.env.NVIM = "1", nil
vim.o.sessionoptions = "buffers,curdir,tabpages"
local session = require("auto-session")
local config = require("auto-session.config")
local leaving, restores, skips = false, 0, 0

-- Never leave a headless server behind if an assertion fails.
vim.defer_fn(function()
  config.auto_save = false
  vim.cmd("qa!")
end, 10000)

local wait = mode == "timeout" and 10 or 5000
session.setup({
  root_dir = root .. "sessions/",
  atomic_save = true,
  auto_restore = mode ~= "disabled",
  restart_wait_ms = mode ~= "default" and wait or nil,
  pre_save_cmds = {
    function()
      if leaving then
        vim.uv.sleep(300)
      end
    end,
  },
  save_extra_cmds = {
    function()
      return "let g:saved_tabs = " .. #vim.api.nvim_list_tabpages()
    end,
  },
  post_restore_cmds = {
    function()
      restores = restores + 1
    end,
  },
  no_restore_cmds = {
    function()
      skips = skips + 1
    end,
  },
})

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    local pending_save
    if incoming and mode == "wait" then
      config.auto_delete_empty_sessions = false
      pending_save = session.auto_save_session()
    end
    local immediate = restores + skips
    local function report()
      if not incoming then
        vim.cmd.edit("first.txt")
        assert(session.save_session())
        vim.cmd.tabedit("second.txt")
        leaving = true
        vim.cmd("restart!")
        return
      end
      -- Wait for an actual decision. A scheduled callback can run before
      -- the previous editor finishes its exit save.
      if mode == "manual" then
        if not session.auto_save_session() then
          vim.defer_fn(report, 10)
          return
        end
      elseif restores + skips == 0 then
        vim.defer_fn(report, 10)
        return
      end
      local result = {
        immediate = immediate,
        pending_save = pending_save,
        restored = restores,
        skipped = skips,
        autosave = config.auto_save,
        tabs = #vim.api.nvim_list_tabpages(),
        commands = vim.g.saved_tabs,
        current = vim.fn.expand("%:t"),
        modified = vim.bo.modified,
        line = vim.api.nvim_get_current_line(),
      }
      config.auto_save = false
      vim.fn.writefile({ vim.json.encode(result) }, root .. "report")
      vim.cmd("qa!")
    end
    vim.schedule(function()
      if incoming and mode == "dirty" then
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "new draft" })
      end
      if incoming and mode == "manual" then
        vim.cmd.edit("manual.txt")
        assert(session.save_session("chosen"))
      end
      report()
    end)
  end,
})
