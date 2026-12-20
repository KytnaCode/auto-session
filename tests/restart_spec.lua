---@diagnostic disable: undefined-field
describe("Restart coordination", function()
  it("validates the optional wait in milliseconds", function()
    local config = require("auto-session.config")
    for _, value in ipairs({ -1, 1.5, "500", true }) do
      assert.has_error(function()
        config.setup({ restart_wait_ms = value })
      end)
    end
    config.setup({ restart_wait_ms = 0 })
    config.setup({ restart_wait_ms = 1000 })
  end)

  -- Neovim 0.12.0 has :restart but no :restart! or v:startreason.
  if vim.fn.has("linux") ~= 1 or vim.fn.exists("v:startreason") ~= 1 then
    return
  end

  local function restart(mode)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    for _, name in ipairs({ "first", "second" }) do
      vim.fn.writefile({ name }, dir .. "/" .. name .. ".txt")
    end
    local process = vim
      .system({
        vim.v.progpath,
        "--headless",
        "-n",
        "-i",
        "NONE",
        "-u",
        vim.fn.fnamemodify("tests/fixtures/restart.lua", ":p"),
      }, {
        cwd = dir,
        env = { SESSION_RESTART_CASE = mode, SESSION_RESTART_PLUGIN = vim.fn.getcwd() },
        text = true,
      })
      :wait(15000)
    assert.equals(0, process.code, process.stderr)
    local report = dir .. "/report"
    assert.True(
      vim.wait(8000, function()
        return vim.fn.getfsize(report) > 0
      end),
      process.stderr
    )
    local result = vim.json.decode(vim.fn.readfile(report)[1])
    result.saves = vim.fn.filereadable(dir .. "/saves") == 1 and vim.fn.readfile(dir .. "/saves") or {}
    vim.fn.delete(dir, "rf")
    return result
  end

  for _, mode in ipairs({ "verified", "verified-direct", "verified-tag" }) do
    it("writes once and restores the exact outgoing identity with " .. mode, function()
      local result = restart(mode)
      assert.same({ "true" }, result.saves)
      assert.equals(1, result.restored)
      assert.equals(0, result.skipped)
      assert.equals(2, result.commands)
      assert.equals("second.txt", result.current)
      assert.is_nil(result.handoff)
      if mode == "verified-tag" then
        assert.matches("saved%.vim$", result.filename)
        assert.False(result.manual)
      else
        assert.equals("my%20%2520%20%7C%20review.vim", result.filename)
        assert.True(result.manual)
      end
    end)
  end

  for _, mode in ipairs({ "verified-dirty", "verified-replaced" }) do
    it("blocks fallback to the directory session when " .. mode, function()
      local result = restart(mode)
      assert.same({ "true" }, result.saves)
      assert.equals(0, result.restored)
      assert.equals(1, result.skipped)
      assert.False(result.autosave)
      assert.equals("", result.filename)
      if mode == "verified-dirty" then
        assert.True(result.modified)
        assert.equals("new draft", result.line)
      end
    end)
  end

  it("lets plain native restart own its layout", function()
    local result = restart("plain")
    assert.same({}, result.saves)
    assert.equals(0, result.restored)
    assert.equals(0, result.skipped)
  end)

  it("restores the outgoing script and commands after a delayed exit save", function()
    local result = restart("wait")
    assert.equals(0, result.immediate)
    assert.False(result.pending_save)
    assert.equals(1, result.restored)
    assert.equals(0, result.skipped)
    assert.equals(2, result.tabs)
    assert.equals(2, result.commands)
    assert.equals("second.txt", result.current)
    assert.True(result.autosave)
  end)

  it("leaves the incoming editor safe if the old server is still saving at timeout", function()
    local result = restart("timeout")
    assert.equals(0, result.restored)
    assert.equals(1, result.skipped)
    assert.False(result.autosave)
    assert.is_nil(result.commands)
  end)

  it("preserves a draft scheduled while the outgoing editor saves", function()
    local result = restart("dirty")
    assert.equals(0, result.restored)
    assert.False(result.autosave)
    assert.True(result.modified)
    assert.equals("new draft", result.line)
  end)

  it("keeps a manual session chosen while startup is pending", function()
    local result = restart("manual")
    assert.equals(0, result.restored)
    assert.True(result.autosave)
    assert.equals("manual.txt", result.current)
  end)

  it("retains immediate startup by default and honors disabled restore", function()
    local normal = restart("default")
    assert.equals(1, normal.immediate)
    local disabled = restart("disabled")
    assert.equals(1, disabled.immediate)
    assert.equals(0, disabled.restored)
    assert.True(disabled.autosave)
  end)
end)
