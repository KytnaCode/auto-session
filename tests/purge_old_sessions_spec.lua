---@diagnostic disable: undefined-field
local TL = require("tests/test_lib")

describe("Setting purge_after_minutes", function()
  local as = require("auto-session")

  -- old session 10 days ago
  local old_session = 10

  as.setup({
    purge_after_minutes = 60 * 24 * 3,
  })

  TL.clearSessionFilesAndBuffers()
  vim.cmd("e " .. TL.test_file)

  it("does purge old sessions while leaving recent ones", function()
    as.save_session()
    as.save_session(TL.named_session_name)

    assert.equals(1, vim.fn.filereadable(TL.default_session_path))
    assert.equals(1, vim.fn.filereadable(TL.named_session_path))

    -- Make the named session file appear to be 10 days old
    local current_time = os.time()
    local old_time = current_time - (old_session * 24 * 60 * 60) -- 10 days ago in seconds

    -- set the modified and accessed time
    vim.uv.fs_utime(TL.named_session_path, old_time, old_time)

    -- Verify the file's modification time is now old
    local file_time = vim.fn.getftime(TL.named_session_path)
    assert.is_true(file_time < current_time - (old_session * 24 * 60 * 60) + 60) -- Add 60 seconds tolerance

    -- Simulate a new startup with no active session. Observe the actual
    -- deletion so this test does not depend on the worker message format.
    vim.v.this_session = ""
    as.manually_named_session = false
    as.start()
    assert.True(vim.wait(2000, function()
      return vim.uv.fs_lstat(TL.named_session_path) == nil
    end))

    -- The named session should be deleted, but the default session should remain
    assert.equals(1, vim.fn.filereadable(TL.default_session_path))
    assert.equals(0, vim.fn.filereadable(TL.named_session_path))
  end)
end)
