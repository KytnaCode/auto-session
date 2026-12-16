---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local lib = require("auto-session.lib")
local config = require("auto-session.config")
local uv = vim.uv

describe("Literal session identity", function()
  local root, before_hooks
  local function path(name)
    return root .. lib.escape_session_name(name) .. ".vim"
  end

  local function snapshot()
    local files = {}
    for _, file in ipairs(vim.fn.readdir(root)) do
      local stat = assert(uv.fs_lstat(root .. file))
      files[file] = { stat.dev, stat.ino, stat.mode, vim.fn.readfile(root .. file, "b") }
    end
    return {
      files,
      vim.v.this_session,
      session.manually_named_session,
      config.auto_save,
      vim.api.nvim_list_wins(),
      vim.api.nvim_get_current_buf(),
      vim.bo.modified,
      vim.api.nvim_get_current_line(),
    }
  end

  before_each(function()
    root = vim.fn.tempname() .. "/"
    vim.fn.mkdir(root, "p")
    vim.v.this_session = ""
    session.manually_named_session = false
    before_hooks = 0
    local function count()
      before_hooks = before_hooks + 1
    end
    session.setup({
      root_dir = root,
      auto_save = false,
      auto_restore = false,
      atomic_save = { nested_events = true, follow_symlinks = false },
      companion_files = { { suffix = ".notes.json" } },
      pre_delete_cmds = { count },
      pre_restore_cmds = { count },
      save_and_restore_shada = true,
      save_extra_cmds = {
        function()
          return "let g:identity_marker = 1"
        end,
      },
      session_lens = { session_control = { control_dir = root } },
    })
    vim.cmd.edit(TL.test_file)
  end)

  after_each(function()
    config.auto_save = false
    vim.g.identity_marker = nil
    vim.v.this_session = ""
    vim.cmd("silent %bw!")
    vim.fn.delete(root, "rf")
  end)

  for _, operation in ipairs({ "delete", "restore" }) do
    for _, missing in ipairs({ "one%20two", "one/20two" }) do
      it("keeps one two for :AutoSession " .. operation .. " " .. missing, function()
        assert.True(session.save_session("one two"))
        vim.fn.writefile({ "opaque" }, path("one two") .. ".notes.json")
        vim.cmd.vnew()
        vim.api.nvim_set_current_line("unsaved")
        local before = snapshot()
        vim.cmd("AutoSession " .. operation .. " " .. missing)
        assert.same(before, snapshot())
        assert.False(session[operation .. "_session"](missing))
        assert.equals(0, before_hooks)
        assert.is_nil(vim.g.identity_marker)
      end)
    end
  end

  it("keeps multiple escapes, encoded slashes and UTF-8 distinct without directory scans", function()
    local names = { "one two", "one%two", "one/two", "a/b %c", "é [#]+.vim", "one%20two" }
    for _, name in ipairs(names) do
      assert.True(session.save_session(name))
    end
    config.auto_save = true
    local before = snapshot()
    local readdir = vim.fn.readdir
    vim.fn.readdir = function()
      error("unexpected directory scan")
    end
    local ok, err = pcall(function()
      for _, name in ipairs({
        "one/25two",
        "one%25two",
        "one/2Ftwo",
        "one%2Ftwo",
        "one/2ftwo",
        "one%2ftwo",
        "a/2Fb/20/25c",
        "é/20[#]/2B/2Evim",
        "one/2520two",
      }) do
        assert.False(session.restore_session(name), name)
        assert.False(session.delete_session(name), name)
      end
    end)
    vim.fn.readdir = readdir
    assert.True(ok, err)
    assert.same(before, snapshot())
    assert.equals(0, before_hooks)
    for _, name in ipairs(names) do
      assert.True(session.restore_session(name), name)
      -- A sourced Windows script uses backslashes even with 'shellslash'.
      assert.equals(vim.fs.normalize(path(name)), vim.fs.normalize(vim.v.this_session))
    end
    assert.True(session.delete_session("one%20two"))
    assert.equals(1, vim.fn.filereadable(path("one two")))
  end)

  it("does not use untagged or other branch files when the tag changes", function()
    config.git_use_branch_name = function()
      return "feature/a"
    end
    config.custom_session_tag = function()
      return "test%20tag"
    end
    local old = root .. lib.legacy_escape_session_name(vim.fn.getcwd() .. "_feature/a") .. ".vim"
    assert.True(session.save_session("original"))
    assert(uv.fs_copyfile(vim.v.this_session, old))
    config.auto_restore = true
    local before = snapshot()
    assert.False(session.session_exists_for_cwd())
    assert.False(session.auto_restore_session())
    assert.False(session.delete_session())
    assert.same(before, snapshot())
    assert.True(session.save_session(vim.fn.getcwd() .. "|feature/a|test%20tag"))
    assert.True(session.session_exists_for_cwd())
    assert.True(session.restore_session())
    assert.equals(1, vim.fn.filereadable(old))
  end)

  it("never resolves an extra-command slot as a session", function()
    assert.True(session.save_session("one two"))
    local before = snapshot()
    assert.False(session.delete_session("one%20twox"))
    assert.False(session.restore_session("one/20twox"))
    assert.False(session.copy_session_file(path("one two"), "one twox"))
    assert.same(before, snapshot())
  end)

  it("uses the filesystem's spelling for case-only collisions", function()
    assert.True(session.save_session("Case Name"))
    local alias = path("case name")
    local folded = uv.fs_stat(alias) ~= nil
    local before = snapshot()
    assert.False(session.restore_session("case name"))
    assert.False(session.delete_session("case name"))
    if folded then
      assert.False(session.save_session("case name"))
      assert.False(session.copy_session_file(path("Case Name"), "case name"))
      assert.same(before, snapshot())
    else
      assert.True(session.save_session("case name"))
      assert.True(session.delete_session("case name"))
      assert.equals(1, vim.fn.filereadable(path("Case Name")))
    end
  end)

  it("keeps noncanonical hex casing out of automatic selection and cleanup", function()
    local file = "one%2ftwo.vim"
    local bad = root .. file
    vim.cmd("noautocmd mksession! " .. vim.fn.fnameescape(bad))
    vim.v.this_session = ""
    local control = config.session_lens.session_control
    vim.fn.writefile(
      { vim.json.encode({ alternate = vim.fn.fnamemodify(bad, ":p") }) },
      root .. control.control_filename
    )
    local before = snapshot()
    assert.same({}, lib.get_session_list(root))
    assert.same({}, lib.complete_session_for_dir(root, ""))
    assert.is_nil(lib.get_latest_session(root))
    assert.is_nil(lib.get_alternate_session_name(control))
    assert.False(session.autosave_and_restore("one/2ftwo"))
    local old = os.time() - 3600
    assert(uv.fs_utime(bad, old, old))
    assert.same({}, lib.purge_candidates(root, 1, { file }))
    assert.same(before, snapshot())
  end)

  it("reserves ordinary Windows names and refuses lossy drive or dash aliases", function()
    local name, legacy = lib.session_identity("one-two.vim", true)
    assert.equals("one-two", name)
    assert.False(legacy)
    assert.is_nil((lib.session_identity("C++-one-two.vim", true)))
    assert.is_nil((lib.session_identity("C++-one-2F.vim", true)))
    assert.equals("C:/leaf", (lib.session_identity("C++-leaf.vim", true):gsub("\\", "/")))
    assert.equals("C:\\one-two", (lib.session_identity("C%3A%5Cone-two.vim", true)))
    if vim.fn.has("win32") == 1 then
      assert.True(session.save_session("one-two"))
      assert(uv.fs_copyfile(path("one-two"), root .. "C++-one-two.vim"))
      local before = snapshot()
      for _, alias in ipairs({ "one/two", "one\\two", "C:/one/two", "C:\\one-two" }) do
        assert.False(session.delete_session(alias))
        assert.False(session.restore_session(alias))
      end
      assert.same(before, snapshot())
    end
  end)

  if vim.fn.has("win32") == 0 then
    it("does not claim a directory ending in a legacy branch suffix", function()
      config.git_use_branch_name = function()
        return "main"
      end
      local directory = vim.fn.getcwd() .. "_main"
      local old = root .. lib.legacy_escape_session_name(directory) .. ".vim"
      vim.fn.writefile({ "let SessionLoad = 1", "cd " .. vim.fn.fnameescape(directory), "unlet SessionLoad" }, old)
      local before = snapshot()
      assert.False(session.session_exists_for_cwd())
      assert.False(session.restore_session())
      assert.False(session.delete_session())
      assert.same(before, snapshot())
    end)

    it("keeps the legacy layout and active session when an automatic restore is vetoed", function()
      assert.True(session.save_session("active"))
      assert(uv.fs_copyfile(path("active"), root .. "legacy%project.vim"))
      config.pre_restore_cmds = {
        function()
          return false
        end,
      }
      config.auto_save, config.auto_restore = true, true
      local before = snapshot()
      assert.False(session.auto_restore_session("legacy/project"))
      assert.same(before, snapshot())
    end)

    it("shows only the current layout until the old name is unshadowed", function()
      local name = "legacy/project"
      local old = root .. "legacy%project.vim"
      assert.True(session.save_session(name))
      assert(uv.fs_copyfile(path(name), old))
      local info = assert(uv.fs_stat(old))
      assert.same({ name }, lib.complete_session_for_dir(root, "legacy"))
      local rows = lib.get_session_list(root)
      assert.equals(1, #rows)
      assert.equals(path(name), rows[1].path)
      assert.True(session.delete_session(name))
      assert.equals(info.ino, uv.fs_stat(old).ino)
      assert.False(session.restore_session("legacy%project"))
      assert.True(session.restore_session(name))
      assert.equals(info.ino, uv.fs_stat(path(name)).ino)
      assert.is_nil(uv.fs_stat(old))
    end)

    it("does not remove a legacy file if another editor creates the current name during a hook", function()
      local old = root .. "legacy%project.vim"
      assert.True(session.save_session("active"))
      assert(uv.fs_copyfile(path("active"), old))
      local version = assert(uv.fs_stat(old))
      local child = root .. "writer.lua"
      vim.fn.writefile({
        "vim.opt.rtp:prepend(arg[1])",
        "local s = require('auto-session')",
        "s.setup({ root_dir = arg[2], auto_save = false, atomic_save = true })",
        "assert(s.save_session('legacy/project'))",
      }, child)
      local result
      config.pre_delete_cmds = {
        function()
          result = vim
            .system({
              vim.v.progpath,
              "--headless",
              "-n",
              "-i",
              "NONE",
              "-u",
              "NONE",
              "-l",
              child,
              vim.fn.getcwd(),
              root,
            })
            :wait(15000)
        end,
      }
      assert.False(session.delete_session("legacy/project"))
      assert.equals(0, result.code, result.stderr)
      assert.True(lib.is_complete_session(path("legacy/project"), true))
      assert.equals(version.ino, uv.fs_stat(old).ino)
      assert.equals(path("active"), vim.v.this_session)
    end)

    it("does not fall through occupied names or adopt linked legacy files", function()
      assert.True(session.save_session("active"))
      local old = root .. "legacy%project.vim"
      assert(uv.fs_link(path("active"), old))
      local before = snapshot()
      assert.False(session.delete_session("legacy/project"))
      assert.False(session.restore_session("legacy/project"))
      assert.same(before, snapshot())
      assert(uv.fs_unlink(old))
      assert(uv.fs_copyfile(path("active"), old))
      local modern = path("legacy/project")
      assert(uv.fs_symlink(root .. "missing", modern))
      assert.False(session.delete_session("legacy/project"))
      assert.False(session.restore_session("legacy/project"))
      assert.False(session.save_session("legacy/project"))
      assert.equals(root .. "missing", uv.fs_readlink(modern))
      assert(uv.fs_unlink(modern))
      assert(uv.fs_copyfile(old, modern))
      assert(uv.fs_chmod(modern, 292))
      before = snapshot()
      assert.False(session.save_session("legacy/project"))
      assert.same(before, snapshot())
    end)
  end
end)
