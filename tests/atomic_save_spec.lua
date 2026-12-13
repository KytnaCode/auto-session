---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")
local as = require("auto-session")
local uv = vim.uv

describe("Atomic session saves", function()
  local hooks = {}
  local function record(event, result)
    return function()
      table.insert(hooks, event)
      return result
    end
  end

  as.setup({
    atomic_save = true,
    auto_save = false,
    pre_save_cmds = { record("pre") },
    save_extra_cmds = { record("extra", "let g:restored = 42") },
    post_save_cmds = { record("post") },
  })

  local has_pre = vim.fn.exists("##SessionWritePre") == 1
  if has_pre then
    vim.api.nvim_create_autocmd("SessionWritePre", {
      callback = function()
        table.insert(hooks, "write-pre " .. vim.v.this_session)
      end,
    })
  end
  vim.api.nvim_create_autocmd("SessionWritePost", {
    callback = function()
      table.insert(hooks, "write-post " .. vim.v.this_session)
    end,
  })

  it("publishes before the post events without changing the argument list", function()
    TL.clearSessionFilesAndBuffers()
    hooks = {}
    vim.cmd("args " .. TL.test_file .. " " .. TL.other_file)
    vim.cmd("next")
    local args, idx = vim.fn.argv(), vim.fn.argidx()
    local previous = vim.v.this_session
    assert.True(as.save_session(TL.named_session_name))
    local expected = { "pre", "write-post " .. vim.v.this_session, "extra", "post" }
    if has_pre then
      table.insert(expected, 2, "write-pre " .. previous)
    end
    assert.same(expected, hooks)
    assert.equals(TL.named_session_name .. ".vim", vim.fn.fnamemodify(vim.v.this_session, ":t"))
    assert.same(args, vim.fn.argv())
    assert.equals(idx, vim.fn.argidx())
    TL.assertSessionHasFile(TL.named_session_path, TL.other_file)
  end)

  it("leaves the previous session and companions alone if rename fails", function()
    TL.clearSessionFilesAndBuffers()
    vim.cmd("edit " .. TL.test_file)
    assert.True(as.save_session(TL.named_session_name))
    local path = vim.v.this_session
    local extra = path:gsub("%.vim$", "x.vim")
    local old = vim.fn.readfile(path)
    local files = vim.fn.readdir(TL.session_dir)
    vim.cmd("edit " .. TL.other_file)
    vim.v.this_session = TL.default_session_path
    as.manually_named_session = false
    hooks = {}

    local rename = uv.fs_rename
    uv.fs_rename = function()
      return nil, "injected rename failure"
    end
    local ok, result = pcall(as.save_session, TL.named_session_name)
    uv.fs_rename = rename

    assert.True(ok)
    assert.False(result)
    assert.equals(TL.default_session_path, vim.v.this_session)
    assert.False(as.manually_named_session)
    assert.same(has_pre and { "pre", "write-pre " .. TL.default_session_path } or { "pre" }, hooks)
    assert.same(old, vim.fn.readfile(path))
    assert.same({ "let g:restored = 42" }, vim.fn.readfile(extra))
    assert.same(files, vim.fn.readdir(TL.session_dir))
  end)

  it("does not persist noautocmd when saving options", function()
    vim.opt.sessionoptions:append("options")
    vim.o.eventignore = "BufAdd"
    local ok = as.save_session(TL.named_session_name)
    vim.o.eventignore = ""
    vim.opt.sessionoptions:remove("options")

    assert.True(ok)
    local lines = vim.fn.readfile(TL.named_session_path)
    assert.True(vim.tbl_contains(lines, "set eventignore=BufAdd"))
    assert.False(vim.tbl_contains(lines, "set eventignore=all"))
  end)

  it("reports an extra command write failure after publishing the script", function()
    hooks = {}
    local writefile = vim.fn.writefile
    vim.fn.writefile = function(lines, file, ...)
      if lines[1] == "let g:restored = 42" then
        return -1
      end
      return writefile(lines, file, ...)
    end
    local ok, result = pcall(as.save_session, TL.named_session_name)
    vim.fn.writefile = writefile

    assert.True(ok)
    assert.False(result)
    assert.equals(1, vim.fn.filereadable(vim.v.this_session))
    assert.True(vim.tbl_contains(hooks, "write-post " .. vim.v.this_session))
    assert.equals("extra", hooks[#hooks])
  end)
end)
