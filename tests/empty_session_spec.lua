---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local config = require("auto-session.config")
local uv = vim.uv

describe("Automatic empty-session cleanup", function()
  local dir, path
  before_each(function()
    dir = vim.fn.tempname() .. "/"
    vim.fn.mkdir(dir, "p")
    vim.v.this_session = ""
    session.manually_named_session = false
    session.setup({ root_dir = dir, atomic_save = true, companion_files = { { suffix = ".notes" } } })
    vim.cmd.edit(TL.test_file)
    assert.True(session.save_session())
    path = vim.v.this_session
    vim.fn.writefile({ "original" }, path .. ".notes")
  end)

  after_each(function()
    config.auto_save = false
    vim.cmd("silent %bw!")
    vim.v.this_session = ""
    vim.fn.delete(dir, "rf")
  end)

  local function expect_preserved(file)
    local original = vim.fn.readfile(file, "b")
    local active = vim.v.this_session
    vim.cmd("silent %bw!")
    assert.False(session.auto_save_session())
    assert.same(original, vim.fn.readfile(file, "b"))
    assert.same({ "original" }, vim.fn.readfile(file .. ".notes"))
    assert.equals(active, vim.v.this_session)
    assert.True(config.auto_save)
  end

  it("does not delete the new directory's session after :cd", function()
    local original = vim.fn.getcwd()
    local previous = vim.fn.fnamemodify(dir, ":p")
    vim.api.nvim_set_current_dir(previous)
    assert.True(session.save_session())
    local other = vim.v.this_session
    vim.api.nvim_set_current_dir(original)
    assert.equals(other, vim.v.this_session)
    expect_preserved(path)
  end)

  it("does not adopt a newer publication when the first editor exits", function()
    assert.True(session.restore_session())
    local script = dir .. "publish.lua"
    vim.fn.writefile({
      "vim.opt.rtp:prepend(vim.fn.getcwd())",
      "local session = require('auto-session')",
      "session.setup({ root_dir = arg[1], atomic_save = true, auto_save = false })",
      "vim.cmd.edit(arg[2])",
      "assert(session.save_session())",
    }, script)
    local child = vim
      .system({
        vim.v.progpath,
        "--headless",
        "-u",
        "NONE",
        "-i",
        "NONE",
        "-l",
        script,
        dir,
        TL.other_file,
      }, { text = true })
      :wait(10000)
    assert.equals(0, child.code, child.stderr)
    TL.assertSessionHasFile(path, TL.other_file)
    expect_preserved(path)
    -- An explicit delete still acts on the file the user selected.
    assert.True(session.delete_session())
    assert.is_nil(uv.fs_stat(path .. ".notes"))
  end)

  it("does not treat a native assignment to v:this_session as ownership", function()
    assert.True(session.save_session("separate"))
    vim.v.this_session = path
    session.manually_named_session = false
    expect_preserved(path)
  end)

  it("rechecks active identity after delete hooks", function()
    config.pre_delete_cmds = {
      function()
        vim.v.this_session = dir .. "elsewhere.vim"
      end,
    }
    vim.cmd("silent %bw!")
    assert.False(session.auto_save_session())
    assert.equals(1, vim.fn.filereadable(path))
    assert.equals(1, vim.fn.filereadable(path .. ".notes"))
  end)

  it("checks policy before either cleanup or preparation and leaves manual saves alone", function()
    local calls, prepared = {}, false
    config.should_autosave = function(name, empty)
      table.insert(calls, { name = name, empty = empty })
      return false
    end
    config.pre_autosave_cmds = {
      function()
        prepared = true
      end,
    }
    assert.False(session.auto_save_session())
    expect_preserved(path)
    assert.True(session.save_session("named"))
    assert.False(session.auto_save_session())
    assert.equals(1, vim.fn.filereadable(dir .. "named.vim"))
    assert.same({ { empty = false }, { empty = true }, { name = "named", empty = true } }, calls)
    assert.False(prepared)
  end)

  it("can skip blank saves even when deletion is disabled", function()
    config.auto_delete_empty_sessions = false
    local nested
    config.should_autosave = function(_, empty)
      nested = session.auto_save_session()
      return not empty
    end
    expect_preserved(path)
    assert.False(nested)
  end)

  it("fails closed on a policy error", function()
    config.should_autosave = function()
      error("policy failure")
    end
    expect_preserved(path)
  end)

  for _, atomic in ipairs({ false, true }) do
    it("refreshes ownership on save and restore with atomic_save=" .. tostring(atomic), function()
      config.atomic_save = atomic
      config.should_autosave = function()
        return true
      end
      for _, restore in ipairs({ false, true }) do
        config.auto_save = true
        vim.cmd.edit(TL.test_file)
        assert.True(session.save_session("my work"))
        if restore then
          assert.True(session.save_session("another"))
          assert.True(session.restore_session("my work"))
        end
        local active = vim.v.this_session
        vim.cmd("silent %bw!")
        assert.False(session.auto_save_session())
        assert.is_nil(uv.fs_stat(active))
        assert.equals("", vim.v.this_session)
        assert.False(config.auto_save)
      end
    end)
  end
end)
