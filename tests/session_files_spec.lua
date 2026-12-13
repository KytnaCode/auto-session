---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")
local uv = vim.uv

describe("Session file ownership", function()
  local function extra()
    return "let g:from_extra = 1"
  end

  before_each(function()
    TL.clearSessionFilesAndBuffers()
    vim.v.this_session = ""
    session.manually_named_session = false
    session.setup({ auto_save = true, save_extra_cmds = { extra } })
    vim.cmd.edit(TL.test_file)
  end)

  it("does not deactivate the same basename in a different directory", function()
    assert.True(session.save_session("project"))
    local active = vim.v.this_session
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir)
    local other = vim.fs.joinpath(dir, "project.vim")
    assert(uv.fs_copyfile(active, other))
    assert.True(session.delete_session_file(other, "project"))
    vim.fn.delete(dir, "d")
    assert.equals(active, vim.v.this_session)
    assert.True(config.auto_save)
  end)

  it("clears the deleted identity even with autosave already off", function()
    assert.True(session.save_session("project"))
    session.disable_auto_save()
    assert.True(session.delete_session("project"))
    assert.equals("", vim.v.this_session)
    assert.False(config.auto_save)
  end)

  it("keeps a replacement installed by a pre-delete hook", function()
    assert.True(session.save_session("project"))
    local path = vim.v.this_session
    config.pre_delete_cmds = {
      function()
        vim.fn.writefile({ "replacement" }, path .. ".new")
        assert(uv.fs_rename(path .. ".new", path))
      end,
    }
    assert.False(session.delete_session("project"))
    assert.same({ "replacement" }, vim.fn.readfile(path))
    assert.equals(1, vim.fn.filereadable(TL.makeSessionPath("projectx")))
  end)

  it("removes commands along with orphaned sessions", function()
    local missing = vim.fn.tempname()
    assert.True(session.save_session(missing))
    local path = vim.v.this_session
    local commands = path:gsub("%.vim$", "x.vim")
    assert.equals(1, vim.fn.filereadable(commands))
    vim.cmd("AutoSession purgeOrphaned")
    assert.equals(0, vim.fn.filereadable(path))
    assert.equals(0, vim.fn.filereadable(commands))
  end)

  it("never adopts a neighboring layout with an annotated or incomplete header", function()
    assert.True(session.save_session("project"))
    local neighbor = TL.makeSessionPath("projectx")
    local lines = { 'let SessionLoad = 1 " custom layout', "unlet SessionLoad" }
    vim.fn.writefile(lines, neighbor)
    assert.False(session.restore_session("project"))
    for _, atomic in ipairs({ false, true }) do
      config.atomic_save = atomic
      assert.False(session.save_session("project"))
      assert.same(lines, vim.fn.readfile(neighbor))
    end
    vim.fn.writefile({ "let SessionLoad =" }, neighbor)
    assert.True(session.delete_session("project"))
    assert.same({ "let SessionLoad =" }, vim.fn.readfile(neighbor))
  end)

  it("accepts ordinary commands that mention SessionLoad", function()
    config.save_extra_cmds = {
      function()
        return "let g:seen = exists('g:SessionLoad')"
      end,
    }
    assert.True(session.save_session("project"))
    assert.True(session.save_session("project"))
    assert.True(session.restore_session("project"))
    assert.equals(1, vim.g.seen)
    vim.g.seen = nil
  end)

  for _, atomic in ipairs({ false, true }) do
    it("protects extra commands from a conflicting name with atomic_save=" .. tostring(atomic), function()
      config.atomic_save = atomic
      assert.True(session.save_session("project"))
      local commands = TL.makeSessionPath("projectx")
      local original = vim.fn.readfile(commands, "b")
      assert.False(session.save_session("projectx"))
      assert.False(session.delete_session("projectx"))
      assert.False(session.restore_session("projectx"))
      assert.same(original, vim.fn.readfile(commands, "b"))
    end)

    it("protects a neighboring session even without extra commands with atomic_save=" .. tostring(atomic), function()
      config.atomic_save = atomic
      assert.True(session.save_session("projectx"))
      local path = vim.v.this_session
      local original = vim.fn.readfile(path, "b")
      config.save_extra_cmds = nil
      assert.False(session.save_session("project"))
      assert.equals(path, vim.v.this_session)
      assert.same(original, vim.fn.readfile(path, "b"))
    end)
  end
end)
