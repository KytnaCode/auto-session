# AutoSession

Save a Neovim workspace when you quit and reopen it the next time you start in the same directory. A session remembers files, windows, tabs and other layout details from `'sessionoptions'`.

**Requires Neovim 0.12 or newer.** This is the independently maintained [abhi-k9 fork](https://github.com/abhi-k9/auto-session) of [rmagatti/auto-session](https://github.com/rmagatti/auto-session).

<!-- panvimdoc-ignore-start -->

[First session](#first-session) · [Commands](#commands) · [Configuration](#configuration) · [Troubleshooting](#troubleshooting) · [Contributor guide](CONTRIBUTING.md) · [Code walkthrough](docs/architecture.md)

<!-- panvimdoc-ignore-end -->

## Installation

Choose one installation method. Load AutoSession before `VimEnter` so it can capture startup arguments. Both examples opt into atomic saves. The plugin works without a picker dependency.

### lazy.nvim

Add this spec to [lazy.nvim](https://github.com/folke/lazy.nvim), for example in `lua/plugins/auto-session.lua` if you import the `plugins` directory. Lazy calls `setup` with `opts`.

```lua
return {
  "abhi-k9/auto-session",
  lazy = false,
  init = function()
    vim.opt.sessionoptions:append("localoptions")
  end,
  opts = {
    suppressed_dirs = { "~", "~/Downloads", "/" },
    atomic_save = true,
  },
}
```

### vim.pack

Add this to `init.lua` and confirm the installation on first launch. With another plugin manager, install `abhi-k9/auto-session` there and omit the `vim.pack.add` line.

```lua
vim.pack.add({ "https://github.com/abhi-k9/auto-session" })
vim.opt.sessionoptions:append("localoptions")
require("auto-session").setup({ atomic_save = true })
```

### Nix flake

Add this repository as a flake input, the plugin is available at `auto-session.packages.${system}.default` and
`auto-session.packages.${system}.auto-session`. To see supported systems check
[package-systems.nix](./nix/package-systems.nix).

```nix
{
  inputs = {
    nixpkgs.url = "...";

    auto-session = {
      url = "github:abhi-k9/auto-session";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {auto-session, ...}: {
    # Package available at `auto-session.packages.${system}.default` or `auto-session.packages.${system}.auto-session`.
  };
}
```

If you customize `'sessionoptions'`, include `buffers` to reopen hidden buffers and `localoptions` for filetypes and highlighting. Check the effective settings with `:checkhealth auto-session`.

### Migration

Replace the plugin source, update the lockfile and keep your existing `root_dir`. Load only one copy of AutoSession. The fork reads existing Neovim session scripts and recognizes older session filenames. Back up your session directory before changing naming or cleanup settings.

## First session

**Write modified files before restoring.** Session scripts record how to reopen files. They do not store unsaved edits. Restoring normally wipes existing buffers, including modified ones. Use `preserve_buffer_on_restore` to keep selected buffers.

1. In a project with two existing files, start `nvim` with no file arguments. Use `:edit README.md` and `:vsplit Makefile`, substituting two files from your project.
2. Run `:AutoSession save`, then `:echo v:this_session`. You should see the full path of a `.vim` script in the session directory.
3. Quit with `:qa` and run `nvim` again from the same directory. Both windows should reopen. If they do not, run `:checkhealth auto-session` and check the startup rules below.
4. Try `:AutoSession save weekly notes` to create a named layout. Further unnamed saves and autosaves now update `weekly notes`. Use `:AutoSession restore weekly notes` to load it explicitly.

To go back to the directory layout, run `:AutoSession restore` without a name. The picker is available through `:AutoSession search`. Inside Neovim, `:help auto-session-commands` opens the command reference.

## Commands

| Command | Effect |
| --- | --- |
| `:AutoSession save [name]` | Save under the given name, the active manual name or the current directory. |
| `:AutoSession restore [name]` | Load a name or the current directory. |
| `:AutoSession restart` | Save once and reopen that exact layout in a new editor. Requires native restart support. |
| `:AutoSession search` | Open the session picker. |
| `:AutoSession delete [name]` | Delete a name or the current directory's session. |
| `:AutoSession deletePicker` | Choose a session to delete using `vim.ui.select`. |
| `:AutoSession disable` | Turn off autosave for this process. |
| `:AutoSession enable` | Turn autosave back on. Directory and argument filters still apply. |
| `:AutoSession toggle` | Toggle autosave. |
| `:AutoSession purgeOrphaned` | Delete directory sessions whose directories no longer exist. |

Square brackets indicate optional arguments. Names can contain spaces. Use the full logical name without the `.vim` extension.

**Deleting a named session** requires its name, even when it is active. For example, `:AutoSession delete weekly notes` targets that layout. Bare `:AutoSession delete` targets the directory session. Deleting the active session clears `v:this_session` and disables autosave to avoid immediately recreating it.

## Startup and exit

- `nvim` tries the working directory. Enable `auto_restore_last_session` to try the most recently saved session if that fails.
- `nvim .` or `nvim path/to/project` tries that directory. If no session loads and the directory differs from the working directory, autosave is disabled to protect the original workspace.
- File arguments and multiple arguments skip automatic restore and save by default. Set `args_allow_files_auto_save` to `true` or a predicate to allow autosave. To skip automatic restore with any arguments, set `args_allow_single_directory = false`.
- Piped input and ordinary headless runs skip automatic saves and restores. Manual commands and Lua calls remain available.
- On exit, `auto_create = false` restricts autosave to existing sessions. With the default `auto_delete_empty_sessions = true`, an editor with only blank, unmodified, unnamed listed buffers can delete its own unchanged layout. AutoSession skips cleanup when the target differs from the active path, another editor replaced the file or this editor cannot prove ownership.

### Filter automatic saves and empty cleanup

Use `should_autosave(name, empty)` for a policy that must run before either automatic action. The first argument is `nil` for the ordinary directory session or the logical name for a named session. The second argument tells you whether only blank buffers remain. Return exactly `true` to continue. A false or missing result, or a Lua error, skips the operation. Manual saves and explicit deletes remain available.

```lua
require("auto-session").setup({
  should_autosave = function(name, empty)
    -- Preserve the last useful layout and keep a named template unchanged.
    return not empty and name ~= "template"
  end,
})
```

Keep this predicate free of side effects. A filtered request runs no save, completion or delete hooks. For a hook that prepares the UI only when writing a layout, use `pre_autosave_cmds`. Existing integrations that use a preparation hook to suppress saves should move the policy into `should_autosave` to cover empty cleanup too.

### Restarting Neovim

Save your edits first, including hidden buffers. Run `:AutoSession restart` on Neovim 0.12.5 or newer with native restart support. This keeps a manual name such as `weekly notes` even if a different session exists for the same directory. The command takes no arguments. The equivalent Lua call is `require("auto-session").restart()`.

The command uses the normal autosave filters, preparation hooks and companion writers. Disabled autosave, a suppressed directory, an empty layout, unsaved edits, a veto or a failed save leaves you in the current editor. It never deletes an empty session. Check `:messages` for details. A late failure can leave a new script on disk, so check the companions before retrying.

The new editor restores the requested layout once, even if ordinary startup restore is off. It waits up to `restart_wait_ms` for the old editor to exit (five seconds when set to zero for this command). A manual save or restore during the wait takes precedence. A timeout, new edits, a changed script or companion, or a failed restore stops the handoff and disables autosave. There is no fallback to the current directory or latest session. Save any drafts, check the files, then use `:AutoSession restore` or `:AutoSession restore weekly notes` and `:AutoSession enable`.

Native commands remain available. AutoSession does not remap `ZR`.

- Plain `:restart` on builds with the native protocol lets Neovim save and restore its own temporary layout. AutoSession skips its automatic exit save and startup hooks for that restart.
- Direct `:restart!` skips Neovim's own layout. AutoSession retains its ordinary exit and startup policies. Set `restart_wait_ms = 5000` to wait for the outgoing process without blocking startup. The default `0` starts immediately. Process exit alone cannot confirm a successful save or identify a manual session.
- On older builds such as 0.12.0, the new command reports that native restart support is missing. Existing startup and exit behavior is unchanged.

### Common setups

Merge these options into the existing `opts` or `setup` table. Choose the row that fits your workflow.

| Goal | Options |
| --- | --- |
| Require an existing session for autosave | `auto_create = false` |
| Choose what to restore at startup, then save on exit | `auto_restore = false` |
| Keep a saved layout after closing its final buffer | `should_autosave = function(_, empty) return not empty end` |
| Save an empty layout instead of deleting it | `auto_delete_empty_sessions = false` |
| Turn off automatic saving and restoring | `auto_restore = false, auto_save = false` |

With `auto_create = false`, create the first layout with `:AutoSession save`. With only `auto_restore = false`, exiting can still overwrite a previous layout.

Set `enabled = false` to disable automatic management, including startup cleanup. To avoid loading the plugin altogether, use your plugin manager's condition setting.

## Directories and Git

`suppressed_dirs` excludes paths from automatic restore and save. A nonempty `allowed_dirs` limits autosave. Manual commands are still available.

```lua
require("auto-session").setup({
  allowed_dirs = { "~/work", "~/work/**", "$HOME/projects/*" },
  suppressed_dirs = { "~/work/tmp", "~/work/tmp/**" },
  resolve_symlinks = true,
})
```

Filters match the whole normalized path. Use `*` for one component, `?` for one character and `**` for recursive matches. List the root explicitly to include it alongside its descendants. Matching does not enumerate the directory tree. `resolve_symlinks` makes a directory and its symlink share a session name.

- `cwd_change_handling = true` saves before a global `:cd` and schedules a restore in the new directory. Window-local and tab-local changes are ignored. If there are unsaved changes and an incoming session, AutoSession skips the restore and disables autosave. Write your edits before running `:AutoSession restore` and `:AutoSession enable`.
- `single_session_mode = true` keeps one active layout across directories. Enabling directory change handling disables this mode.
- `git_use_branch_name = true` adds the current Git branch to directory session names. Enable `git_auto_restore_on_branch_change` as well to watch Git HEAD. If the new branch has no session, save one there. Use directory sessions for branch tracking. If a policy rejects the outgoing save, the attempt leaves the active session name intact. An incoming restore can still change the active layout.
- `custom_session_tag` can return an additional label, for example the current tmux workspace name.

## Session picker

`:AutoSession search` tries Telescope, fzf-lua, Snacks and then `vim.ui.select`. Choose a backend through `session_lens.picker`. Set `load_on_setup = false` for a non-Telescope backend.

```lua
require("auto-session").setup({
  session_lens = {
    picker = "snacks",
    load_on_setup = false,
    picker_opts = { preset = "dropdown", preview = false },
    mappings = { delete_session = { "i", "<C-d>" } },
  },
})
```

In Telescope, fzf-lua and Snacks, press `<CR>` to open, `<C-s>` to switch to the alternate session, `<C-d>` to delete or `<C-y>` to copy. Copy creates a new layout only. It refuses occupied names and names with existing companion files. The built-in select fallback supports choosing a session to open. Use `:AutoSession deletePicker` to delete with that UI.

`picker_opts` supplies Telescope theme options, the Snacks layout or fzf-lua's `winopts`. Choose `previewer = "summary"` or `"active_buffer"`, or pass a function returning lines and an optional filetype. The Telescope extension also exposes `:Telescope session-lens`.

Picker summaries and custom preview functions read session scripts up to 8 MiB. Active file previews accept regular files up to 1 MiB. These limits affect previews only. Opening a trusted session still uses the native script.

### Alternate session history

After a successful restore, AutoSession records the current and previous script paths in `stdpath('data')/auto_session/session_control.json`. A save alone leaves this history unchanged. Under `session_lens.session_control`, `control_dir` accepts a directory with or without a trailing separator. Use a plain filename such as `session_control.json` for `control_filename`. Reserve `.vim` and `.vim.*` names for session files.

If the alternate shortcut stops working, check that both sessions are still in the configured root. A busy lock, read-only path, linked file, malformed JSON or history larger than 1 MiB can prevent an update. Your restored layout remains usable. After closing other editors, move the history file aside and restore two distinct sessions to rebuild it. Keep the old file private because it can contain project paths.

## Storage

Sessions live under `vim.fn.stdpath("data") .. "/sessions/"` by default. Storage directories accept `~` and `$VAR`. Brackets and other glob characters are literal. File names use percent encoding. **Keep this directory private and trusted.** Neovim executes session scripts and their extra commands.

For `work.vim`, Neovim automatically sources `workx.vim` if present. AutoSession reserves that path for extra commands and custom data. Avoid pairs of names such as `work` and `workx`. A first-line assignment to `SessionLoad` in a neighboring file reserves it even if the header has a comment or is incomplete. Rename overlapping layouts outside Neovim after backing them up. A native session ending in `x` is valid when it has no conflicting neighbor.

`save_and_restore_shada = true` stores registers, marks and history in `work.vim.shada`. This sets `'shadafile'` to `NONE` to prevent automatic use of the global file.

### Older session names

Use the logical name in commands. For example, `:AutoSession restore one two` opens `one%20two.vim`. The literal name `one%20two` has its own file, `one%2520two.vim`. Asking for `one%20two` or `one/20two` cannot delete or migrate the session named `one two`. Match the saved capitalization even on a case-insensitive volume.

An exact current filename wins. Only a missing file allows a legacy lookup. A recoverable older layout such as `legacy%project.vim` on Unix migrates on restore of `legacy/project`. The script, extra commands, ShaDa and registered companions move together. Delete can remove that older layout directly. Pickers hide an older layout while its current counterpart exists. Expiry and orphan cleanup skip recognized legacy files.

Some old names cannot be recovered automatically. Current percent escapes take precedence, including reserved lowercase hex variants. On Windows, `one-two.vim` belongs to `one-two`. A drive name such as `C++-src-app.vim` might represent either a nested path or a folder containing a dash. AutoSession leaves ambiguous fallbacks alone. A custom tag never adopts an untagged legacy file.

To recover an older layout, close all writers and back up the whole session directory. Inspect the script as text, especially its saved directory and buffers. Only restore trusted scripts. Choose a fresh name and print its basename with `:lua print(require("auto-session.lib").escape_session_name("recovered") .. ".vim")`. Check that every destination is free, including neighboring layouts. Move the matching `x.vim`, `.vim.shada` and registered companions first, then the `.vim` script. Keep the backup until you have verified the restored layout. Use the same steps on filesystems without hard links.

### Atomic saves

The default `atomic_save = false` uses `:mksession!` directly. It clears the argument list to avoid reopening closed files. An interruption during overwrite can leave an incomplete script.

Set `atomic_save = true` to stage and check a script beside the session, then rename it into place. A failure before the rename preserves the old script and its companions. The live argument lists stay intact, so restoring can reopen files still in those lists.

Use a table to change either of these defaults. The table itself enables atomic saving.

```lua
require("auto-session").setup({
  atomic_save = {
    follow_symlinks = false, -- Reject a symlink at the primary session path
    nested_events = true,    -- Also notify write listeners on exit and directory changes
  },
})
```

- By default the writer follows primary symlinks and respects Neovim's event nesting rules. `SessionWritePre` runs only on versions that support it. `SessionWritePost` sees the final `v:this_session`.
- Replacement requires a writable directory and a same-filesystem rename. The writer refuses read-only, special or multiply linked files. It preserves Unix permission bits on replacement. Other metadata, including ACLs, can change.
- Each file has its own rename. The session script is published first, then ShaDa and extra commands. A failed follow-up returns `false` and skips `post_save_cmds`. The new layout can coexist with older companions. Back up important data separately.
- Editors using atomic saves coordinate final changes to the same session name. The last script rename wins. A delayed writer that loses ownership reports failure and leaves the newer session alone. Direct writes, other programs and aliases for the same target can bypass this protection.
- A forced exit can leave a hidden `.auto-session-*` file. If a save reports a busy `.save-*.lock` directory, retry first. Only remove the exact empty lock directory in the error after confirming that no editor is using it. The plugin never takes over a lock based on age.

### Restore and cleanup

AutoSession checks for empty scripts and incomplete native session markers before closing windows or running restore hooks. It checks the script and neighboring commands again after preparation and around sourcing. A change during cleanup can still leave a partial layout. This check cannot detect every invalid command. Hand-written scripts remain supported. On a sourcing error, `continue_restore_on_error` controls a best-effort retry. The default error handler disables autosave for most errors to protect the original layout.

- A corrupt per-session ShaDa file stops restore before window cleanup. Back up the file, move it aside and retry. A failed restore after teardown starts disables autosave. Check the layout and unsaved edits before running `:AutoSession enable`.
- To keep modified buffers, set `preserve_buffer_on_restore = function(buf) return vim.bo[buf].modified end`. While sourcing a layout with a preserved edit, AutoSession temporarily disables `'confirm'` so a silent prompt cannot accept a write. Neovim may refuse to re-edit that file. Review the draft before enabling autosave again.
- Manual deletion and `purgeOrphaned` remove the main script first. If that fails, the companions and active identity stay intact. After success, cleanup attempts to remove unchanged companion files. Check removable drives and network mounts before purging orphaned directories.
- `purge_after_minutes` is off by default. A positive value enables background cleanup at startup. For example, `14400` means ten days. Cleanup uses filesystem access times, which may be disabled or delayed. A background scan finds candidates. Cleanup skips the current session, busy names and symlinks. It only removes companions after deleting a native script. Expiry runs without delete hooks.

## Lua API

```lua
local session = require("auto-session")

-- Show a restore action on a dashboard only when a session exists.
if session.session_exists_for_cwd() then
  vim.keymap.set("n", "<leader>sr", "<cmd>AutoSession restore<CR>")
end

vim.keymap.set("n", "<leader>ss", "<cmd>AutoSession search<CR>")
vim.keymap.set("n", "<leader>sw", function()
  session.autosave_and_restore("weekly notes", { show_message = false })
end)
```

`save_session(name, opts)`, `restore_session(name, opts)` and `delete_session(name)` accept an optional name. Use `restore_session` for a direct restore. `autosave_and_restore` attempts an eligible outgoing autosave when switching away from the directory session and forwards options to the restore. It can still switch if autosave skips or fails. To switch only after a successful save, write any modified files first. This example handles both a `false` result and an exception from `save_session`.

```lua
local session = require("auto-session")
local ok, saved = pcall(session.save_session)
if not ok then
  vim.notify(tostring(saved), vim.log.levels.ERROR)
elseif not saved then
  vim.notify("Save failed. Keeping the current layout.", vim.log.levels.WARN)
else
  session.restore_session("weekly notes")
end
```

For a statusline, call `require("auto-session.lib").current_session_name(true)` to show the last path component with any branch or tag. Omit `true` for the full name.

## Hooks

Hooks accept lists of Ex commands and Lua functions. Merge the options you need into one setup call.

- `pre_autosave_cmds` runs for eligible automatic saves, before window cleanup. Its argument is the logical session name. Return `false` to veto the save before cleanup.
- `pre_save_cmds` and `pre_restore_cmds` receive the session name. Returning `false` cancels an automatic operation. Explicit saves and restores ignore that veto.
- `post_save_cmds` and `post_restore_cmds` run after success. Restore and delete hooks can receive a display label with branch or tag annotations. Use `vim.v.this_session` after restore to find the actual script. In both save modes, the first exception during preparation stops later hooks and prevents publication. Collection errors stop the remaining work after publication.
- `save_failed_cmds` runs once after a veto or save failure. Its argument includes `name`, `path` when known, `is_autosave`, `is_restart`, `published`, `reason` (`"veto"` or `"error"`) and an optional `error` message.
- `save_complete_cmds` runs once after `post_save_cmds` or `save_failed_cmds` for each save attempt. The result adds `success` and allows `reason = "success"`. Filtered autosaves and recursive requests run no save hooks. An observer error is logged and leaves the save result unchanged.
- `pre_delete_cmds` runs before the delete attempt. Its return value does not cancel deletion. `post_delete_cmds` follows successful deletion of the primary script.
- `no_restore_cmds` runs when automatic restore finds no usable session. Its argument is `true` at startup, `false` on later attempts and absent for piped input.
- With directory change handling, `pre_cwd_changed_cmds` runs after the outgoing autosave attempt. `post_cwd_changed_cmds` follows the scheduled restore attempt.
- `save_extra_cmds` functions receive the session name and return an Ex command, a list of commands or `nil`. Neovim runs these commands when it sources the saved layout. Returning no commands or custom data clears stale commands after a successful collection.

### Cleanup after a save

Use one completion hook for work that must run on every outcome. Keep existing success or failure hooks for tasks specific to those outcomes. Avoid registering the same cleanup twice. For example, temporarily change an option while serializing and restore it only if the preparation hook ran.

```lua
local previous
require("auto-session").setup({
  atomic_save = true,
  pre_save_cmds = {
    function()
      previous = vim.o.sessionoptions
      vim.opt.sessionoptions:remove("folds")
    end,
  },
  save_complete_cmds = {
    function(result)
      if previous then
        vim.o.sessionoptions = previous
        previous = nil
      end
      if result.published and not result.success then
        vim.notify("Check session companions before restoring", vim.log.levels.WARN)
      end
    end,
  },
})
```

| Outcome | `reason` | `success` | `published` |
| --- | --- | --- | --- |
| Save finished | `success` | true | true |
| Automatic save vetoed | `veto` | false | false |
| Preparation or primary write failed | `error` | false | false |
| Follow-up failed after the script was saved | `error` | false | true |

`published` reports whether the writer completed the primary write. Another editor can replace that version. With direct writes an interrupted overwrite can also damage a file even when the write failed.

### Keep selected windows

If the last window contains an unsupported named `nofile` panel, automatic saves temporarily replace it with a blank buffer. This keeps its name out of the session so a plugin can reuse it after restore. The panel returns after the save attempt unless a hook replaced the window or edited its buffer. An explicit `:AutoSession save` keeps the existing layout. Use a pre-save hook for panels that need special handling on manual saves too.

On automatic saves, `close_unsupported_windows` skips terminals, buffers with unsaved edits and files readable on disk. Its type lists add exemptions. The optional `preserve_window(win, buf)` predicate runs only for the remaining candidates. Return true to keep a particular pane. A thrown error aborts preparation. For example, to keep ordinary buffers and windows that your configuration marks explicitly, use

```lua
require("auto-session").setup({
  close_unsupported_windows = {
    preserve_buftypes = { "" },
    preserve_window = function(win, buf)
      return vim.w[win].keep_for_session == true or vim.b[buf].keep_for_session == true
    end,
  },
})
```

The separate `close_filetypes_on_save` list applies to both manual and automatic saves and can still close an exempt pane. Both cleanup steps skip modified buffers. Session scripts store layouts, so save your edits before quitting.

### Quickfix example

Save quickfix entries by file name because buffer numbers change across processes. Leave entries without a valid buffer unassociated with a file.

```lua
require("auto-session").setup({
  close_unsupported_windows = { preserve_buftypes = { "quickfix" } },
  save_extra_data = function()
    local list = vim.fn.getqflist({ items = 1, title = 1 })
    if #list.items == 0 then
      return nil
    end
    for _, item in ipairs(list.items) do
      local buf = item.bufnr
      if buf and buf > 0 and vim.api.nvim_buf_is_valid(buf) then
        item.filename = vim.api.nvim_buf_get_name(buf)
      end
      item.bufnr = nil
    end
    return vim.json.encode(list)
  end,
  restore_extra_data = function(_, data)
    vim.fn.setqflist({}, "r", vim.json.decode(data))
    vim.cmd.copen()
  end,
})
```

`save_extra_data(name)` returns a string or `nil`. `restore_extra_data(name, data)` receives the original string. Use the same pattern for breakpoints or other plugin state.

### Optional companion files

Use `save_extra_data` for small values. If another component already owns a separate file, register its literal suffix to include it in cleanup. For example, `.notes.json` belongs to `work.vim.notes.json` when the layout is `work.vim`. Only register files you own. No extra metadata is managed by default.

```lua
local session = require("auto-session")
session.setup({
  atomic_save = true,
  companion_files = {
    { suffix = ".notes.json" }, -- Remove with the session, keep across saves
  },
})
```

Registration covers deletion, orphan cleanup, expiry, legacy migration and picker copy conflicts. Deletion skips links and files changed during a hook. Atomic saves refuse linked or non-regular metadata before notifying its owner. Suffixes must begin with a dot and contain only letters, digits, underscores, hyphens and dots. Paths, duplicates, `.shada` and names ending in `.vim` are rejected.

To retire old metadata after an atomic replacement, add `clear_on_save = true` or a function that receives the session name and returns a boolean. The decision runs before writing. Cleanup runs after the script rename and before `SessionWritePost`. A custom owner remains responsible for the file contents and format.

For an existing synchronous `SessionWritePost` listener, wrap its final update in `session.with_current_save(function(path) ... end)`. The callback receives the logical script path while the session lock is held. Stage large writes beforehand. Keep this callback short and avoid prompts, scheduled work and further session operations. Raise an error if the update fails so the writer reports failure and runs recovery.

| Return value | What the listener should do |
| --- | --- |
| `true` | The callback ran. Do not repeat it. |
| `false` | The session changed or the guarded update failed. Discard the pending update. Completion reports `published = true` and `success = false`. |
| `nil` | Outside an atomic post event, for example a native `:mksession`. Apply your usual policy. |

## Troubleshooting

| Check | What to look for |
| --- | --- |
| `:verbose command AutoSession` | The command exists after setup. If it is missing, check your plugin spec and restart. |
| `:pwd` and `:args` | The directory and file arguments may point to a different workflow than expected. |
| `:echo v:this_session` | The active script path. An empty string means no script is active. |
| `:checkhealth auto-session` | The writer, layout type, picker, explicit option names and configuration warnings. |

- Inspect the session directory locally with `:lua print(require('auto-session').get_root_dir())`. Redact paths, session names, hook errors and project details before sharing logs.
- Run `:set sessionoptions?` and `:messages`. Set `log_level = "debug"` temporarily to see how AutoSession chose a name or skipped an operation.
- If startup does nothing, confirm the plugin loads before `VimEnter` and check the launch arguments and directory filters. If a dashboard replaces your layout, add its filetype to `bypass_save_filetypes` or show it from `no_restore_cmds`.
- If a layout will not load, back up the script and companions before trying a manual restore. To test outside the plugin, use `:source` only with trusted scripts. Resolve errors before running `:AutoSession enable`.
- To isolate editor integrations, set `close_filetypes_on_save` or supply `close_unsupported_windows` with `preserve_filetypes` and `preserve_buftypes`. For language server conflicts, `lsp_stop_on_restore = true` stops clients before non-startup restores.

## Configuration

These defaults and Lua types come from `lua/auto-session/config.lua`. Pass only your overrides to `setup` or to lazy.nvim's `opts`. The [upstream wiki](https://github.com/rmagatti/auto-session/wiki) has additional integration examples that may differ from this fork.

### Defaults

<!-- config:start -->

```lua
local defaults = {
  -- Saving / restoring
  enabled = true, -- Enable automatic session management
  auto_save = true, -- Save on exit
  should_autosave = nil, -- Optional policy before empty-session deletion and save preparation
  atomic_save = false, -- Enable atomic replacement with true or an options table
  auto_restore = true, -- Restore on startup
  restart_wait_ms = 0, -- Opt in to waiting for the previous editor on :restart!
  auto_create = true, -- Allow new sessions on autosave, or supply a predicate
  auto_restore_last_session = false, -- Try the most recently saved session if startup restore fails
  cwd_change_handling = false, -- Save and restore on global directory changes
  single_session_mode = false, -- Keep one session across directories. Incompatible with cwd_change_handling

  -- Filtering
  suppressed_dirs = nil, -- Skip auto-save and auto-restore for matching paths
  allowed_dirs = nil, -- Limit auto-save to matching paths
  bypass_save_filetypes = nil, -- Skip auto-save when all windows match these filetypes
  close_filetypes_on_save = { "checkhealth" }, -- Close these filetypes before saving
  close_unsupported_windows = true, -- Close non-file windows on auto-save, or specify exceptions
  preserve_buffer_on_restore = nil, -- Return true to keep a buffer during restore

  -- Git / Session naming
  git_use_branch_name = false, -- Include the Git branch, or supply a branch lookup function
  git_auto_restore_on_branch_change = false, -- Watch Git HEAD. Requires git_use_branch_name
  custom_session_tag = nil, -- Return an extra tag for a directory session
  resolve_symlinks = false, -- Resolve directory names and single-directory launch arguments

  -- Deleting
  auto_delete_empty_sessions = true, -- Delete only the unchanged active layout when all listed buffers are blank
  purge_after_minutes = nil, -- Remove inactive native sessions at startup

  -- Saving extra data
  companion_files = nil, -- Optional metadata suffixes to clean up with a session
  save_extra_data = nil, -- Return a string to store with the session
  restore_extra_data = nil, -- Receive the session name and stored string

  -- Argument handling
  args_allow_single_directory = true, -- Allow startup restore for a single directory argument
  args_allow_files_auto_save = false, -- Allow auto-save with file or mixed arguments, or supply a predicate

  -- Misc
  log_level = "error", -- Use debug, info, warn, error or the corresponding vim.log.levels value
  root_dir = vim.fn.stdpath("data") .. "/sessions/", -- Directory containing trusted session scripts
  show_auto_restore_notif = false, -- Notify after an automatic restore
  restore_error_handler = nil, -- Return false to disable auto-save after a restore error
  continue_restore_on_error = true, -- Retry sourcing with silent! after an error
  lsp_stop_on_restore = false, -- Stop LSP clients or run a callback before non-startup restores
  save_and_restore_shada = false, -- Use per-session registers, marks and history
  lazy_support = true, -- Wait for the lazy.nvim window to close on startup
  legacy_cmds = true, -- Register deprecated Session* and Autosession commands

  ---@type SessionLens
  session_lens = {
    picker = nil, -- Detect telescope, fzf, snacks or select
    load_on_setup = true, -- Register :Telescope session-lens during setup
    picker_opts = nil, -- Telescope options, Snacks layout or fzf-lua winopts
    previewer = "summary", -- Use summary, active_buffer or a preview function
    shorten_paths = true, -- Display the home directory as ~

    ---@type SessionLensMappings
    mappings = {
      -- Mode can be a string or a table, e.g. {"i", "n"} for both insert and normal mode
      delete_session = { "i", "<C-d>" }, -- mode and key for deleting a session from the picker
      alternate_session = { "i", "<C-s>" }, -- mode and key for swapping to alternate session from the picker
      copy_session = { "i", "<C-y>" }, -- mode and key for copying a session from the picker
    },

    ---@type SessionControl
    session_control = {
      control_dir = vim.fn.stdpath("data") .. "/auto_session/", -- Store the current and alternate session paths here
      control_filename = "session_control.json", -- Picker history filename
    },
  },
}
```

<!-- config:end -->

### Types

<!-- types:start -->

```lua
---@class AutoSession.Config
---
---Saving / restoring
---@field enabled? boolean
---@field auto_save? boolean
---@field should_autosave? fun(name:string|nil, empty:boolean): boolean Return true to allow an automatic save or empty cleanup
---@field atomic_save? boolean|AutoSession.AtomicOptions
---@field auto_restore? boolean
---@field restart_wait_ms? integer
---@field auto_create? boolean|fun(): should_create_session:boolean
---@field auto_restore_last_session? boolean
---@field cwd_change_handling? boolean
---@field single_session_mode? boolean
---
---Filtering
---@field suppressed_dirs? string[]
---@field allowed_dirs? string[]
---@field bypass_save_filetypes? string[]
---@field close_filetypes_on_save? string[]
---@field close_unsupported_windows? boolean|AutoSession.CloseUnsupportedWindowsOpts
---@field preserve_buffer_on_restore? fun(bufnr:number): preserve_buffer:boolean
---
---Git / Session naming
---@field git_use_branch_name? boolean|fun(path:string?): branch_name:string|nil
---@field git_auto_restore_on_branch_change? boolean
---@field custom_session_tag? fun(session_name:string): tag:string|nil
---@field resolve_symlinks? boolean
---
---Deleting
---@field auto_delete_empty_sessions? boolean
---@field purge_after_minutes? number
---
---Saving extra data
---@field companion_files? AutoSession.Companion[]
---@field save_extra_data? fun(session_name:string): extra_data:string|nil
---@field restore_extra_data? fun(session_name:string, extra_data:string)
---
---Argument handling
---@field args_allow_single_directory? boolean
---@field args_allow_files_auto_save? boolean|fun(): allow_auto_save:boolean
---
---Misc
---@field log_level? "debug"|"info"|"warn"|"error"|integer
---@field root_dir? string
---@field show_auto_restore_notif? boolean
---@field restore_error_handler? fun(error_msg:string): keep_auto_save:boolean
---@field continue_restore_on_error? boolean
---@field lsp_stop_on_restore? boolean|fun()
---@field save_and_restore_shada? boolean
---@field lazy_support? boolean
---@field legacy_cmds? boolean
---
---@field session_lens? SessionLens
---
---Hooks
---@field pre_autosave_cmds? (string|fun(session_name:string): boolean|nil)[] Run before automatic window cleanup
---@field save_failed_cmds? (string|fun(failure:AutoSession.SaveFailure))[] Recover after a veto or a failed save
---@field save_complete_cmds? (string|fun(result:AutoSession.SaveCompletion))[] Called last on success, veto or error
---@field pre_save_cmds? (string|fun(session_name:string): boolean|nil)[] Return false to veto an automatic save
---@field post_save_cmds? (string|fun(session_name:string))[] Called after a successful save
---@field pre_restore_cmds? (string|fun(session_name:string): boolean|nil)[] Return false to veto an automatic restore
---@field post_restore_cmds? (string|fun(session_name:string))[] Called after a successful restore
---@field pre_delete_cmds? (string|fun(session_name:string))[] Called before the delete attempt
---@field post_delete_cmds? (string|fun(session_name:string))[] Called after the primary script is removed
---@field no_restore_cmds? (string|fun(is_startup:boolean?))[] Called if automatic restore did not load a session
---@field pre_cwd_changed_cmds? (string|fun())[] Called after the outgoing autosave attempt
---@field post_cwd_changed_cmds? (string|fun())[] Called after the incoming restore attempt
---@field save_extra_cmds? (string|fun(session_name:string): string|string[]|nil)[] Return commands to run when the session loads
---
---@class AutoSession.CloseUnsupportedWindowsOpts
---@field preserve_filetypes? string[]
---@field preserve_buftypes? string[]
---@field preserve_window? fun(winid:integer, bufnr:integer): boolean Return true to keep a specific window
---
---@class AutoSession.Companion
---@field suffix string Literal extension appended to the full session filename
---@field clear_on_save? boolean|fun(name:string): boolean Clear old metadata on atomic publication
---
---@class AutoSession.AtomicOptions
---@field nested_events? boolean Emit write events inside autocmds (default false)
---@field follow_symlinks? boolean Follow primary session links (default true)
---
---@class AutoSession.SaveContext
---@field name? string
---@field path? string
---@field is_autosave boolean
---@field is_restart boolean True for a save requested by :AutoSession restart
---@field published boolean Whether the writer published the main script
---@field error? string
---
---@class AutoSession.SaveFailure : AutoSession.SaveContext
---@field reason "error"|"veto"
---
---@class AutoSession.SaveCompletion : AutoSession.SaveContext
---@field reason "success"|"error"|"veto"
---@field success boolean Whether the save succeeded, including companion writes
---
---Picker options
---@class SessionLens
---@field picker? "telescope"|"snacks"|"fzf"|"select"
---@field load_on_setup? boolean
---@field picker_opts? table
---@field previewer? 'summary'|'active_buffer'|fun(session_name:string, session_filename:string, session_lines:string[]):lines:string[],filetype:string?
---@field shorten_paths? boolean
---@field mappings? SessionLensMappings
---@field session_control? SessionControl
---
---@class SessionLensMappings
---@field delete_session? table
---@field alternate_session? table
---@field copy_session? table
---
---@class SessionControl
---@field control_dir? string
---@field control_filename? string
```

<!-- types:end -->

## Development

Start with the [contributor guide](https://github.com/abhi-k9/auto-session/blob/main/CONTRIBUTING.md) for a clean checkout, isolated test runs and local help generation. The [code walkthrough](https://github.com/abhi-k9/auto-session/blob/main/docs/architecture.md) traces a command through session naming, hooks and disk operations.

From the repository root, `make tests/delete_failure_spec.lua` runs a focused regression and `make test` runs the Plenary and mini.test suites. After editing the README or option comments in `lua/auto-session/config.lua`, run `make docs` with panvimdoc installed as described in the guide.
