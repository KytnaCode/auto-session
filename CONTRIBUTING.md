# Contributing to AutoSession

This guide takes you from a fresh checkout to a focused test and a local Neovim session. For installation and configuration, see the [README](README.md). To follow a command across modules, open the [code walkthrough](docs/architecture.md).

## Run one regression

Use **Neovim 0.12 or later**, Git, curl and GNU Make. The shell examples assume Bash. Use a disposable checkout in a path without spaces for the test harness. Run commands from its root.

```sh
git clone https://github.com/abhi-k9/auto-session.git
cd auto-session
nvim --version
make tests/delete_failure_spec.lua
```

On first use, Make runs [scripts/lazy_init.lua](scripts/lazy_init.lua) to download lazy.nvim and the test dependencies. This needs network access. Later runs reuse `.test/plugins`. You do not need to install AutoSession in your personal configuration.

Expect an error message saying `Failed to delete session: mysession`. [The regression](tests/delete_failure_spec.lua) deliberately makes the primary delete fail, checks all three files, restores the real delete function and retries. Look for **one success, zero failures, zero errors** and a zero exit status.

For a first change, follow `:AutoSession delete weekly notes` in the [deletion walkthrough](docs/architecture.md#follow-a-delete). To find the implementation and its callers with Git, run

```sh
git grep -n 'delete_session_file' -- lua tests
```

## Try your checkout in Neovim

Use this shell function from the repository root. It starts a clean interactive editor and puts configuration, session data, state and cache under `.test/manual`. This keeps the picker history isolated too.

```sh
autosession_demo() {
  local root="$PWD/.test/manual"
  XDG_CONFIG_HOME="$root/config" XDG_DATA_HOME="$root/data" \
  XDG_STATE_HOME="$root/state" XDG_CACHE_HOME="$root/cache" \
    nvim --clean \
      --cmd 'lua vim.opt.runtimepath:prepend(vim.fn.getcwd())' \
      --cmd 'lua vim.opt.sessionoptions:append("localoptions")' \
      --cmd 'lua require("auto-session").setup({ atomic_save = true })'
}
autosession_demo
```

1. Run `:edit README.md` and `:vsplit Makefile`. Keep the files unmodified.
2. Run `:AutoSession save` and `:echo v:this_session`. The path should be under `.test/manual/data/nvim/sessions/`.
3. Quit with `:qa`. Run `autosession_demo` again from the same checkout. Both windows should return.
4. Run `:AutoSession save weekly notes`, then `:AutoSession delete weekly notes`. Check `:echo v:this_session` again. It should be empty and autosave should be disabled. The directory session should still appear in `:AutoSession search`.

Restart the demo after changing Lua source. Neovim caches required modules and AutoSession registers commands and autocmds once per process. Add `log_level = "debug"` to the demo's setup table and inspect `:messages` to follow automatic decisions. Use `:verbose autocmd auto_session_group` to inspect startup and exit handlers.

## Choose a test

| Change | First test to run |
| --- | --- |
| Commands or names with spaces | `make tests/cmds_spec.lua` |
| Empty exits, stale editors and automatic policy | `make tests/empty_session_spec.lua` |
| Per-window exceptions and edited drafts | `make tests/preserve_window_spec.lua` |
| Logical names, case collisions, discovery and concurrent legacy deletion | `make tests/session_identity_spec.lua` |
| Legacy name migration and destination conflicts | `make tests/legacy_companions_spec.lua` |
| Restore races, thrown callbacks and corrupt ShaDa | `make tests/restore_safety_spec.lua` |
| File ownership, collisions, orphan cleanup | `make tests/session_files_spec.lua` |
| Saving, rename failures, event order | `make tests/atomic_save_spec.lua` |
| Automatic preparation, vetoes and recovery | `make tests/save_lifecycle_spec.lua` |
| Completion results or callback order | `make tests/save_completion_spec.lua` |
| Restart timing or interrupted startup | `make tests/restart_spec.lua` |
| Locks, ShaDa, metadata and companion ownership | `make tests/managed_files_spec.lua` |
| Two editors or interrupted command writes | `make tests/concurrent_save_spec.lua` |
| Restoring preserved edits with `confirm` | `make tests/restore_confirm_spec.lua` |
| Incomplete scripts or restore options | `make tests/restore_guard_spec.lua` |
| Extra commands and custom data | `make tests/extra_data_spec.lua` |
| Launch arguments and symlinks | `make tests/args_single_dir_enabled_spec.lua` |
| Directory changes with unsaved edits | `make tests/cwd_modified_spec.lua` |
| Globs and directory filters | `make tests/directory_filters_spec.lua` |
| Session discovery or age-based cleanup | `make tests/session_discovery_spec.lua` |
| Git branch watching | `make tests/git_watcher_spec.lua` |
| Picker actions | `make tests/picker_copy_spec.lua` and `make mini-tests` |

To reproduce the stale-editor case interactively, use two instances of the demo in the same checkout. Save a layout in A. In B, open a different file and save the directory session. In A, close all unmodified buffers with `:%bwipeout` and quit. Restart the demo. B's file should still be present. Repeat with one editor and no second save to check that closing all buffers can still delete an unchanged owned layout.

### How the runners work

- `make plenary-tests` runs `tests/*_spec.lua` sequentially. Each spec file gets a fresh editor. Cases inside one file share Lua state, buffers, commands and configuration. The single-file Make targets use the Plenary fork listed in [scripts/lazy_init.lua](scripts/lazy_init.lua).
- [scripts/minimal_init.lua](scripts/minimal_init.lua) points Neovim's standard paths into `.test` and loads the plugin and dependencies. [tests/test_lib.lua](tests/test_lib.lua) provides fixture paths and enables automatic session handling for headless tests. Ordinary headless launches skip automatic handling.
- `make mini-tests` runs [the picker tests](tests/mini-tests/test_ui.lua) in child Neovim processes. Install the `fzf` executable on `PATH` to include fzf-lua coverage. The suite skips those cases when it cannot find the binary. Snacks provides the interactive implementation for the `vim.ui.select` tests.
- `make test` runs both suites. Run one suite at a time in a checkout. Concurrent runs can delete each other's fixtures. To test another Neovim build, put its `bin` directory first on `PATH` so child editors use it too.

### Write a regression

1. Add the smallest failing case to a relevant spec, or create `tests/<feature>_spec.lua`. Run its Make target before making the fix.
2. Start with `require("tests/test_lib")`. Use `TL.clearSessionFilesAndBuffers()` between independent fixtures. Check the surrounding spec first because some cases intentionally reuse saved files.
3. Prefer saving a real layout. For a failure case, stub only the operation and path that should fail. Restore the original function before assertions, including when the operation throws. [The atomic save tests](tests/atomic_save_spec.lua) show the `pcall` pattern.
4. Check both the files and editor state. Consider `v:this_session`, autosave, hook order and a successful retry. Use `vim.wait` with a bounded predicate for scheduled work.
5. Run the focused test again, then the full suite. If the change touches persistence, exercise both `atomic_save` settings.

For cross-process bugs, follow [concurrent_save_spec.lua](tests/concurrent_save_spec.lua). It starts another headless Neovim with `-u NONE -i NONE`, shares only a disposable session directory and waits for a file signal at a precise write boundary. Cover both a resumed writer and a killed writer where supported. Keep plugin-specific fixtures in the consuming configuration. The core suite must run without any user configuration.

The [restart fixture](tests/fixtures/restart.lua) launches real `:restart!` pairs on Linux builds exposing `v:startreason`. Run it with Neovim 0.13 or newer to exercise the delayed save, timeout, dirty buffer and default behavior. On Neovim 0.12.0 the spec checks configuration validation only. The two processes use a temporary directory to report which tabs and extra commands were actually restored.

### Troubleshooting the harness

| Symptom | Next check |
| --- | --- |
| A plugin module is missing after an interrupted download | Run `make lazy` to retry installation, then rerun the spec. |
| The UI suite ran fewer cases than expected | Check `fzf --version` in the same shell. |
| A case only fails in the full suite | Check shared files, restored stubs, current directory and active session state. |
| Changes seem to have no effect | In the demo, inspect `:lua print(vim.inspect(vim.api.nvim_get_runtime_file("lua/auto-session/init.lua", true)))`. The first path should be your checkout. |

`make clean` removes the entire `.test` directory, including downloaded dependencies, demo sessions and any local panvimdoc checkout there. Keep anything you need before running it. It does not clean every ignored fixture under `tests/`.

## Update the documentation

Edit usage text in [README.md](README.md). For an option change, edit both the type annotation and default in [config.lua](lua/auto-session/config.lua). Keep hook fields on `AutoSession.Config`. Add a focused test and update any setup warnings or health checks.

`make readme` copies the types and defaults into the marked README sections. Edits inside those markers are overwritten. [The generator](scripts/update_readme.lua) reads the annotation block through the next blank line and scans braces in the defaults table.

To rebuild Neovim help, install Pandoc with Lua support and clone [panvimdoc](https://github.com/kdheepak/panvimdoc) once. The local target uses Bash and sed.

```sh
git clone --depth 1 https://github.com/kdheepak/panvimdoc.git .test/panvimdoc
make docs
git diff -- README.md doc/auto-session.txt
```

If panvimdoc is already available elsewhere, use `make docs PANVIMDOC=/path/to/panvimdoc.sh`. The script needs the surrounding panvimdoc checkout. The target runs `make readme` first, generates `doc/auto-session.txt` and rebuilds ignored `doc/tags`. Open `:help auto-session-commands` in the demo to inspect the result. A second run should produce no further changes. Keep the flags aligned with [the documentation workflow](.github/workflows/docgen.yml).

## Reproduce fork CI

Pull requests, pushes to `main` and manual runs verify the checkout with read-only permissions. Linux runs both suites on Neovim 0.12.0 and 0.13.0 with fzf available. Windows and macOS run the session file and recovery regressions on 0.13.0. To repeat those checks locally, run the following from a clean checkout.

```sh
make tests/atomic_save_spec.lua tests/concurrent_save_spec.lua \
  tests/delete_failure_spec.lua tests/restore_safety_spec.lua \
  tests/managed_files_spec.lua tests/restart_spec.lua
```

On macOS, run `export TMPDIR="$(cd "$TMPDIR" && pwd -P)"` first. This lets the injected rename failure compare the same physical path as the session writer.

Keep the workflow's dependency revisions aligned with `scripts/lazy_init.lua`. During CI the runner populates `.test/plugins` directly. The docs job runs `make docs` with pinned panvimdoc and fails on a diff. Include regenerated files in your PR. To check the workflow files themselves, run `actionlint` from the repository root.

## Before sharing changes

```sh
make test
stylua --check lua scripts tests
git diff --check
git status --short
```

Include generated README and help changes with the source that explains them. In the review description, give the reproduction, the expected result, and which Neovim versions and operating systems you actually ran. Identify simulated filesystem errors separately. [The test workflow](.github/workflows/tests.yml) describes the CI matrix.

Keep cached plugins, test sessions, private paths and ShaDa data out of commits. For this fork, check that your proposed change targets `abhi-k9/auto-session`.
