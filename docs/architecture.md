# How AutoSession works

Start with the [isolated demo](../CONTRIBUTING.md#try-your-checkout-in-neovim) if you want to step through these examples. The [README](../README.md) covers configuration and normal use.

## Where to start reading

| Question | Entry point | Next stop |
| --- | --- | --- |
| Why did startup skip my project? | [autocmds.lua](../lua/auto-session/autocmds.lua) handles `VimEnter` | [init.lua](../lua/auto-session/init.lua) chooses candidates in `auto_restore_session_at_vim_enter` |
| Which option won? | [config.lua](../lua/auto-session/config.lua) merges user settings and defaults | [health.lua](../lua/auto-session/health.lua) reports configuration and picker selection |
| Why did a command affect this file? | `user_command_handler` dispatches to the functions in `init.lua` | [lib.lua](../lua/auto-session/lib.lua) encodes names and discovers layouts |
| How does a save reach disk? | `save_session` in `init.lua` chooses the writer | [atomic.lua](../lua/auto-session/atomic.lua) stages and renames when enabled |
| Who changes sessions when Git switches branches? | [git.lua](../lua/auto-session/git.lua) watches the repository's HEAD | `on_git_watch_event` saves the outgoing branch and requests a restore |
| How is a picker chosen? | [pickers/init.lua](../lua/auto-session/pickers/init.lua) resolves and caches the backend | [Picker adapters](../lua/auto-session/pickers) map selections to core operations |

The `auto_*` functions in `init.lua` decide **whether** automatic work should happen. The underlying `save_session`, `restore_session` and `delete_session` functions implement the operations. A manual command can succeed when an automatic attempt would be filtered out. Start debugging at the layer that made the decision.

## Follow a delete

Try `:AutoSession delete weekly notes` in the demo after saving that name. Read [delete_failure_spec.lua](../tests/delete_failure_spec.lua) beside the two implementation files.

1. In [autocmds.lua](../lua/auto-session/autocmds.lua), `user_command_handler` joins the words after the action. The `user_commands` table sends `weekly notes` to `AutoSession.delete_session`.
2. In [init.lua](../lua/auto-session/init.lua), `get_session_file_name` produces `weekly%20notes.vim`. `delete_session` checks the current encoding first and falls back to the legacy name. A missing session returns `false`.
3. `delete_session_file` takes filesystem snapshots of the script and companions. It runs `pre_delete_cmds` and checks the primary again because a hook can replace a file.
4. If the script changed or its removal failed, deletion stops. The plugin keeps session identity, autosave and companions intact. It skips `post_delete_cmds`. The pre-hook itself may already have side effects.
5. After successful removal, only a matching active path clears `v:this_session` and the manual-name flag. Autosave is disabled for that active deletion. Cleanup attempts to remove unchanged companions, then runs `post_delete_cmds`. The return value reports the primary deletion.

Pickers already have a path. They call `delete_session_file` directly. [Telescope's action](../lua/auto-session/pickers/telescope_actions.lua) passes the result back to `delete_selection` so a failed row remains available for retry. A fix made only in the command handler would miss this path.

## Names, labels and files

For a project at `/work/app` on branch `main`, [Lib.get_session_list](../lua/auto-session/lib.lua) produces a `SessionEntry`. These fields serve different callers.

| Field | Example | Use |
| --- | --- | --- |
| `session_name` | `/work/app\|main` | Logical key for restore and save |
| `display_name_component` | `/work/app` | Project directory for orphan checks |
| `display_name` | `/work/app (branch: main)` | Label for messages and picker rows |
| `file_name` | `%2Fwork%2Fapp%7Cmain.vim` | Encoded basename |
| `path` | `<root_dir>/%2Fwork%2Fapp%7Cmain.vim` | Filesystem operations on the discovered file |

A tag without a branch uses an empty middle field, as in `/work/app||review`. The separator is part of the stored format. A literal pipe in a name can be ambiguous when decoded. Percent encoding makes a basename safe for storage. Use `Lib.escape_string_for_vim` separately when passing the full path to an Ex command.

Neovim treats `workx.vim` as the extra-command file for `work.vim`. It might also be a native layout named `workx`. The discovery filter inspects ambiguous filenames. The save and restore paths check for conflicts before writing or sourcing. Never delete companions just by matching a suffix. [Session ownership tests](../tests/session_files_spec.lua) cover both save modes.

## Startup and transitions

`setup` records the launch arguments before other plugins can rewrite them. [Config.setup](../lua/auto-session/config.lua) copies overrides, converts older plugin settings and merges defaults. The config metatable forwards runtime changes such as disabling autosave to the active options. `:checkhealth auto-session` displays the explicit overrides too.

- **Startup.** `VimEnter` calls `start`, optionally waiting for the lazy.nvim window to close. The startup function handles a single directory argument separately from the current-directory and last-session fallback. It owns `no_restore_cmds` so one failed candidate does not trigger a dashboard before the next attempt.
- **Exit.** `VimLeavePre` requests `auto_save_session`. Check launch arguments, automatic settings, directory filters, filetypes and creation policy before investigating write failures. An empty workspace can take the deletion path.
- **Global directory change.** `DirChangedPre` attempts the outgoing save, runs the pre-change hook and clears `v:this_session`. `DirChanged` schedules the incoming restore so terminal windows can be rebuilt. With unsaved edits and an incoming session, the guard skips restore and disables autosave. Directory changes caused by a restore are ignored.
- **Git branch change.** The watcher captures the outgoing branch because Git already reports the new branch when the callback runs. Replacing a watcher cancels its timer. A queued callback checks its handle before acting. Read [git_watcher_spec.lua](../tests/git_watcher_spec.lua) before changing watcher lifetime.
- **Picker switch.** `autosave_and_restore` compares the target with the directory key. It may attempt an outgoing autosave and still switch if that returns `false`. Restore options apply to the incoming layout. Successful restores update current and alternate paths in the picker control file.

## Save and restore boundaries

### Save

An unnamed save can follow a manually named session through `v:this_session`. Unnamed restore and delete look up the current directory. Keep that distinction when changing `get_session_name` or `get_session_file_name`.

`save_session` checks for name conflicts, closes configured filetypes and runs `pre_save_cmds`. Returning `false` vetoes an automatic save. Pre-save side effects may already have occurred. Direct saves clear the argument list and invoke `:mksession!`. Atomic saves preserve the list and serialize to a separate file beside the destination.

[The atomic writer](../lua/auto-session/atomic.lua) returns two booleans and an optional error. The distinction matters when deciding whether to restore the previous session identity.

| `ok` | `published` | What the caller can assume |
| --- | --- | --- |
| `false` | `false` | Rename did not succeed. Restore the previous naming mode. |
| `false` | `true` | The new script was published. A later event, ownership check or companion operation failed. Keep the published identity and skip the success hook. |
| `true` | `true` | The writer completed. The caller can run `post_save_cmds`. |

The writer suppresses events on the temporary path and emits supported write events around publication when nesting allows. Neovim 0.12.0 lacks `SessionWritePre`. `SessionWritePost` must see the final `v:this_session`. ShaDa and extra commands follow the script. Rechecking file identity after callbacks reduces races but provides no cross-editor lock. See [atomic_save_spec.lua](../tests/atomic_save_spec.lua) and [extra_data_spec.lua](../tests/extra_data_spec.lua).

### Restore

`restore_session` resolves the name and handles legacy lookup. `restore_session_file` checks native script markers and conflicting paths before pre-restore hooks, optional LSP shutdown and buffer removal. Validation catches common truncation cases. It does not make scripts safe to execute. Only source trusted files.

During `:source`, `restore_in_progress` prevents a recursive directory switch. Neovim can also source the adjacent extra-command file. A `silent!` retry may recover part of a layout. The first error still reaches the configured handler. The default handler disables autosave for most failures. [Restore guard tests](../tests/restore_guard_spec.lua) check that preflight failures leave the existing windows intact.

### Two cleanup paths

`:AutoSession purgeOrphaned` checks directory existence and uses the normal deletion path. Age-based cleanup runs in a separate libuv worker after startup. [Lib.purge_old_sessions](../lua/auto-session/lib.lua) cannot close over the editor's Lua state, so it has its own native-header check and returns JSON. It uses access time for expiry. Latest-session lookup uses modification time. Test both paths if you change file recognition.

## Where to add a change

- **New option.** Update the annotation and default in [config.lua](../lua/auto-session/config.lua). Check automatic and manual behavior separately. Follow the [documentation build steps](../CONTRIBUTING.md#update-the-documentation).
- **New picker action.** Put filesystem behavior in the core. Pass a decoded key or discovered path from each adapter. Test the core result and what remains visible in the [picker UI](../tests/mini-tests/test_ui.lua).
- **New hook.** Decide what runs on veto, failure before publication, failure after publication and success. A post-success hook alone cannot restore temporary UI on every failure. Document the arguments and test their order.
