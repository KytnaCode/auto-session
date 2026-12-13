---@diagnostic disable: undefined-field
-- Spawn a second editor without loading any test plugins or user config.
-- Signal after writing a partial command, before publishing it. A lock
-- around the collector or write would prevent the parent from saving.
local session = require("auto-session")
local child = [[
  local root, dir = unpack(arg)
  vim.opt.rtp:prepend(root)
  local session = require("auto-session")
  session.setup({
    root_dir = dir,
    atomic_save = true,
    auto_save = false,
    save_extra_cmds = { function() return "let g:writer = 'child'" end },
  })
  local write = vim.fn.writefile
  vim.fn.writefile = function(lines, file, ...)
    if lines[1] == "let g:writer = 'child'" then
      assert(write({ "let g:writer =" }, file, "b") == 0)
      assert(write({}, dir .. "ready") == 0)
      assert(vim.wait(15000, function() return vim.uv.fs_stat(dir .. "resume") ~= nil end, 10))
    end
    return write(lines, file, ...)
  end
  assert(session.save_session("shared") == false)
]]

describe("Two editors sharing one session", function()
  local dir, job, extra
  before_each(function()
    dir = vim.fn.tempname() .. "/"
    vim.fn.mkdir(dir, "p")
    extra = dir .. "sharedx.vim"
    session.setup({
      root_dir = dir,
      atomic_save = true,
      auto_save = false,
      save_extra_cmds = {
        function()
          return "let g:writer = 'parent'"
        end,
      },
    })
    assert.True(session.save_session("shared"))
    local script = dir .. "child.lua"
    vim.fn.writefile(vim.split(child, "\n"), script)
    job = vim.system({
      vim.v.progpath,
      "--headless",
      "--noplugin",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "-l",
      script,
      vim.fn.getcwd(),
      dir,
    }, { text = true })
    assert.True(vim.wait(8000, function()
      return vim.uv.fs_stat(dir .. "ready") ~= nil
    end, 10))
  end)

  after_each(function()
    if job and not job:is_closing() then
      job:kill(9)
      job:wait(5000)
    end
    vim.v.this_session = ""
    vim.fn.delete(dir, "rf")
  end)

  it("discards a slow writer's commands after the parent publishes", function()
    assert.True(session.save_session("shared"))
    local script = vim.fn.readfile(vim.v.this_session, "b")
    vim.fn.writefile({}, dir .. "resume")
    local result = job:wait(10000)
    assert.equals(0, result.code, result.stderr)
    assert.same(script, vim.fn.readfile(vim.v.this_session, "b"))
    assert.same({ "let g:writer = 'parent'" }, vim.fn.readfile(extra))
  end)

  if vim.fn.has("win32") == 0 then
    it("keeps complete commands on SIGKILL and allows an immediate retry", function()
      job:kill(9)
      assert.equals(9, job:wait(5000).signal)
      assert.same({ "let g:writer = 'parent'" }, vim.fn.readfile(extra))
      assert.True(session.save_session("shared"))
    end)
  end
end)
