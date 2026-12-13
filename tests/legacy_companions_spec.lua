---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local session = require("auto-session")
local storage = require("auto-session.storage")
local uv = vim.uv

describe("Legacy companion migration", function()
  local dir, old, new
  local function files(path)
    return { storage.extra_path(path), path .. ".shada", path .. ".notes", path }
  end
  before_each(function()
    dir = vim.fn.tempname() .. "/"
    vim.fn.mkdir(dir, "p")
    session.setup({
      root_dir = dir,
      auto_save = false,
      companion_files = { { suffix = ".notes" } },
    })
    session.manually_named_session = false
    vim.cmd.edit(TL.test_file)
    assert.True(session.save_session())
    new = files(vim.v.this_session)
    old = files(dir .. TL.legacyEscapeSessionName(vim.fn.getcwd()) .. ".vim")
    assert(uv.fs_rename(new[4], old[4]))
    vim.fn.writefile({ "let g:migrated = 'ours'" }, old[1])
    vim.fn.writefile({ "opaque" }, old[2], "b")
    vim.fn.writefile({ "notes" }, old[3])
    vim.v.this_session = ""
  end)

  after_each(function()
    vim.g.migrated = nil
    vim.cmd("silent %bw!")
    vim.fn.delete(dir, "rf")
  end)

  local function contents(paths)
    return vim.tbl_map(function(file)
      return vim.fn.readfile(file, "b")
    end, paths)
  end

  it("moves commands, ShaDa and registered metadata before opening the layout", function()
    local original = contents(old)
    assert.True(session.restore_session())
    assert.equals("ours", vim.g.migrated)
    assert.same(original, contents(new))
    assert.equals(4, #vim.fn.readdir(dir))
    assert.equals(new[4], vim.v.this_session)
  end)

  for index, kind in ipairs({ "commands", "ShaDa", "registered metadata" }) do
    it("refuses orphan " .. kind .. " even with no corresponding legacy file", function()
      assert(uv.fs_unlink(old[index]))
      vim.fn.writefile({ "let g:migrated = 'orphan'" }, new[index])
      local before = vim.fn.readdir(dir)
      assert.False(session.restore_session())
      assert.is_nil(vim.g.migrated)
      assert.same(before, vim.fn.readdir(dir))
      assert.same({ "let g:migrated = 'orphan'" }, vim.fn.readfile(new[index]))
    end)
  end

  it("preserves the entire old set if publication fails after linking companions", function()
    local before = contents(old)
    local link = uv.fs_link
    local attempted = false
    uv.fs_link = function(from, to)
      if to == new[4] then
        attempted = true
        return nil, "injected migration failure"
      end
      return link(from, to)
    end
    local ok, result = pcall(session.restore_session)
    uv.fs_link = link
    assert.True(attempted)
    assert.True(ok)
    assert.False(result)
    assert.same(before, contents(old))
    assert.equals(4, #vim.fn.readdir(dir))
    assert.True(session.restore_session())
  end)

  it("does not roll back over an independently replaced destination", function()
    local link = uv.fs_link
    uv.fs_link = function(from, to)
      if to == new[4] then
        assert(uv.fs_unlink(new[1]))
        vim.fn.writefile({ "independent" }, new[1])
      end
      return link(from, to)
    end
    local ok, result = pcall(session.restore_session)
    uv.fs_link = link
    assert.True(ok)
    assert.False(result)
    assert.same({ "independent" }, vim.fn.readfile(new[1]))
    assert.equals(1, vim.fn.filereadable(old[4]))
    assert.is_nil(uv.fs_stat(new[4]))
  end)

  it("leaves both names alone if either is locked", function()
    for _, fileset in ipairs({ old, new }) do
      storage.locked(fileset[4], function()
        assert.False(session.restore_session())
      end)
      assert.equals(1, vim.fn.filereadable(old[4]))
      assert.is_nil(uv.fs_stat(new[4]))
    end
  end)
end)
