# How AutoSession works

Start with the [isolated demo](../CONTRIBUTING.md#try-your-checkout-in-neovim) if you want to step through these examples. The [README](../README.md) covers configuration and normal use.

## Where to start reading

| Question | Entry point | Next stop |
| --- | --- | --- |
| Why did startup skip my project? | [autocmds.lua](../lua/auto-session/autocmds.lua) handles `VimEnter` | [init.lua](../lua/auto-session/init.lua) chooses candidates in `auto_restore_session_at_vim_enter` |
| Which option won? | [config.lua](../lua/auto-session/config.lua) merges user settings and defaults | [health.lua](../lua/auto-session/health.lua) reports configuration and picker selection |
| Why did a command affect this file? | `user_command_handler` dispatches to the functions in `init.lua` | [lib.lua](../lua/auto-session/lib.lua) encodes names and discovers layouts |
| How does a save reach disk? | `save_session` in `init.lua` chooses the writer | [atomic.lua](../lua/auto-session/atomic.lua) stages and renames when enabled |
| Which files can be changed together? | [storage.lua](../lua/auto-session/storage.lua) owns locks, versions and companion names | [managed_files_spec.lua](../tests/managed_files_spec.lua) checks failure paths |
| Who changes sessions when Git switches branches? | [git.lua](../lua/auto-session/git.lua) watches the repository's HEAD | `on_git_watch_event` saves the outgoing branch and requests a restore |
| Where is the alternate layout stored? | [history.lua](../lua/auto-session/history.lua) validates and rotates the two paths | [history_spec.lua](../tests/history_spec.lua) exercises failed updates |
| How is a picker chosen? | [pickers/init.lua](../lua/auto-session/pickers/init.lua) resolves and caches the backend | [Picker adapters](../lua/auto-session/pickers) map selections to core operations |

The `auto_*` functions in `init.lua` decide **whether** automatic work should happen. The underlying `save_session`, `restore_session` and `delete_session` functions implement the operations. A manual command can succeed when an automatic attempt would be filtered out. Start debugging at the layer that made the decision.

## Follow automatic empty cleanup

1. `auto_save_session` applies the normal directory, argument, creation and filetype filters. If configured, `should_autosave(name, empty)` then decides whether to proceed. This check runs before save preparation or deletion. A negative decision emits no completion event.
2. On a successful save, `remember` records the absolute path and script version before post-save hooks. The atomic writer captured this version under the publication lock. Direct writes can only sample the file after the native command returns. A successful restore records the version checked before sourcing.
3. When only blank listed buffers remain, compare the requested target with both that record and `v:this_session`. A bare `:cd` can change the target without changing the active script. A second editor can replace a file at the same path.
4. The shared deletion helper passes the recorded version to `Storage.delete`. It verifies ownership before the hooks and checks the active path and file version under the lock after the hooks. Missing proof leaves the layout alone. See [empty-session tests](../tests/empty_session_spec.lua), including the second editor that publishes before the first exits.

## Follow a delete

Try `:AutoSession delete weekly notes` in the demo after saving that name. Read [delete_failure_spec.lua](../tests/delete_failure_spec.lua) beside the implementation.

1. In [autocmds.lua](../lua/auto-session/autocmds.lua), `user_command_handler` joins the words after the action. The `user_commands` table sends `weekly notes` to `AutoSession.delete_session`.
2. In [init.lua](../lua/auto-session/init.lua), `get_session_file_name` produces `weekly%20notes.vim`. `delete_session` uses the same lookup as restore and directory existence checks. A missing or ambiguous session returns `false`.
3. `delete_session_file` delegates to `Storage.delete`. It snapshots the script and companions, runs `pre_delete_cmds` outside the lock, then acquires the lock and rechecks the primary. A hook can replace a file or let another editor run.
4. If the script changed or its removal failed, deletion stops. The plugin keeps session identity, autosave and companions intact. It skips `post_delete_cmds`. The pre-hook itself may already have side effects.
5. After successful removal, storage attempts to remove unchanged companions and releases the lock. Only a matching active path clears `v:this_session` and the manual-name flag and disables autosave. The caller runs `post_delete_cmds`. The return value reports the primary deletion.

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

Start with `locate` in [init.lua](../lua/auto-session/init.lua). It checks the current basename before computing a legacy candidate. An occupied but unreadable entry also blocks fallback. `Storage.entry` probes a different spelling and compares file identities to detect case folding. A directory scan is only needed when an alias resolves to the same file and realpath cannot supply its stored spelling.

`Lib.session_identity` removes the literal extension and decodes the stem once. Re-encoding must reproduce the exact stem for a current name. Lowercase variants of current escapes are reserved. For a legacy match the platform decoder must recover the requested key. Unix uses percent for slash. Windows drive paths with additional dashes lose component boundaries. Old Git suffixes need a matching saved working directory and the old format cannot represent custom tags. See the [recovery instructions](../README.md#older-session-names).

Discovery, completion, latest and alternate selection share this classification. Hide shadowed legacy rows because pickers restore by key and delete by path. Fzf retains the rows emitted on each reload and refuses duplicate labels. Never infer a new target from a missing history path. [Identity tests](../tests/session_identity_spec.lua) compare on-disk bytes, file IDs and editor state and publish from a second editor during deletion.

Neovim treats `workx.vim` as the extra-command file for `work.vim`. It might also be a native layout named `workx`. The discovery filter inspects ambiguous filenames. The save and restore paths check for conflicts before writing or sourcing. Discovery recognizes native headers. `Lib.is_extra_commands` is more conservative about removal because an incomplete or annotated `SessionLoad` assignment can belong to another layout. Never delete companions just by matching a suffix. [Session ownership tests](../tests/session_files_spec.lua) cover both save modes.

## Startup and transitions

`setup` records the launch arguments before other plugins can rewrite them. [Config.setup](../lua/auto-session/config.lua) copies overrides, converts older plugin settings and merges defaults. The config metatable forwards runtime changes such as disabling autosave to the active options. `:checkhealth auto-session` reports override names, writer and layout type. Keep personal paths and hook values out of this output.

- **Startup.** `VimEnter` calls `start`, optionally waiting for the lazy.nvim window to close. The startup function handles a single directory argument separately from the current-directory and last-session fallback. It owns `no_restore_cmds` so one failed candidate does not trigger a dashboard before the next attempt.
- **Verified restart.** [restart.lua](../lua/auto-session/restart.lua) asks the regular autosave path to write once before invoking native `:restart!`. A skipped save or observer error stops the restart. The outgoing guard suppresses a second write on exit. Plain `:restart` owns its native layout on supported builds.
- **Direct restart.** On `:restart!`, the new editor may run `VimEnter` while the previous server still waits to begin its exit save. The optional `restart_wait_ms` captures the previous PID at module load. `AutoSession.start` polls for parent exit with a timer. A synchronous wait in a scheduled callback can still stall the startup RPC that permits the outgoing editor to save on Neovim 0.12.7. `finish_restart` honors a manual session switch and protects drafts created during the wait. A timeout or draft bypasses expiry as well as restore. See [restart_spec.lua](../tests/restart_spec.lua).
- **Exit.** `VimLeavePre` requests `auto_save_session`. Check launch arguments, automatic settings, directory filters, filetypes and creation policy before investigating write failures. An empty workspace can take the deletion path.
- **Global directory change.** `DirChangedPre` attempts the outgoing save, runs the pre-change hook and clears `v:this_session`. `DirChanged` schedules the incoming restore so terminal windows can be rebuilt. With unsaved edits and an incoming session, the guard skips restore and disables autosave. Directory changes caused by a restore are ignored.
- **Git branch change.** The watcher captures the outgoing branch because Git already reports the new branch when the callback runs. It passes the old directory key to `auto_save_session` without assigning `v:this_session` first. A veto leaves the active identity alone. Replacing a watcher cancels its timer. A queued callback checks its handle before acting. Read [git_watcher_spec.lua](../tests/git_watcher_spec.lua) before changing watcher lifetime.
- **Picker switch.** `autosave_and_restore` compares the target with the directory key. It may attempt an outgoing autosave and still switch if that returns `false`. Restore options apply to the incoming layout. Successful restores update current and alternate paths in the picker control file.

### Picker storage and previews

The restore path calls `history.record` after successfully sourcing a session. The history module takes one nonblocking lock attempt, validates the existing JSON object and rotates the paths only for a different session. `Atomic.write_metadata` stages the new file and checks the previous file version before rename. A failed history update is a warning and leaves the restore result alone. `Lib.get_alternate_session_name` checks membership in the current session root and uses the same discovery rules as the picker.

`Storage.read_regular` checks the opened file against its inspected version and limits the read. Summary and custom preview reads stop at 8 MiB. Active file reads stop at 1 MiB. The fzf-lua file previewer receives a size-checked path and performs its own read. Keep these limits separate from restore validation.

### Following a verified restart

1. The writer checks its original script version and records a stamp for the logical path, primary target, extra commands, ShaDa and registered files, including absent files. The stamp compares filesystem identities and timestamps. It cannot authenticate a file or make untrusted session scripts safe.
2. Before leaving, check the stamp and modified buffers again. The replacement process inherits `NVIM_AUTO_SESSION_RESTART` for one launch. This contains a canonical basename, manual flag and stamp. No user text runs as an Ex command. Discard the variable at module load or if native restart fails.
3. The scheduled startup check waits for the old process without holding a lock. Resolve only the canonical filename inside the configured session root. Check the stamp across restore hooks and sourcing. Never try legacy migration, the current directory or the most recent session on failure. A manual choice during the wait wins.
4. The completion context marks restart writes with `is_restart`. A failed handoff can leave a valid published session. Keep a write outcome separate from the success of the native process transition.

## Save and restore boundaries

### Save

An unnamed save can follow a manually named session through `v:this_session`. Unnamed restore and delete look up the current directory. Keep that distinction when changing `get_session_name` or `get_session_file_name`.

`save_session` rejects recursive calls, resolves the logical name and records the previous identity. Atomic saves check the target before any UI work. An eligible automatic save runs `pre_autosave_cmds` before closing unsupported windows. The unsupported-window pass applies type exemptions, then `preserve_window` to individual candidates. Recheck the window and buffer after the callback because closing one pane can replace another. Both save modes skip modified buffers when closing configured filetypes and run `pre_save_cmds`. See [window policy tests](../tests/preserve_window_spec.lua). Returning `false` vetoes an automatic save. Errors in preparation or collection stop the operation.

Neovim rejects closing the last window with E444. For a named `nofile` panel, `park_panel` temporarily changes `bufhidden` to keep even wipe-on-hide buffers alive. It unlists the panel and switches with `:keepalt` so neither `:badd` nor `:balt` records its name. The caller runs the returned cleanup after the protected save, including vetoes and failures, before reporting completion. Check window ownership and the temporary buffer’s change tick before restoring the view. See [last-panel tests](../tests/last_panel_spec.lua).

Direct saves clear the argument list and invoke `:mksession!`. Atomic saves preserve the list and serialize to a separate file beside the destination. On failure the caller restores unpublished state and runs `save_failed_cmds` with the reentry guard still held. This allows UI cleanup even after a late veto. Filtered requests never enter this lifecycle. See [save_lifecycle_spec.lua](../tests/save_lifecycle_spec.lua).

`save_complete_cmds` runs last, still under the reentry guard. The existing success hook receives a logical name and the failure hook receives its own copy of the failure context. Completion observers receive the final result with separate `success` and `published` fields. Keep observers outside the write decision so a notification error cannot change a completed save. [save_completion_spec.lua](../tests/save_completion_spec.lua) checks the four outcomes and both write modes.

[The atomic writer](../lua/auto-session/atomic.lua) returns two booleans and an optional error. The distinction matters when deciding whether to restore the previous session identity.

| `ok` | `published` | What the caller can assume |
| --- | --- | --- |
| `false` | `false` | Rename did not succeed. Restore the previous naming mode. |
| `false` | `true` | The new script was published. A later event, ownership check or companion operation failed. Keep the published identity and skip the success hook. |
| `true` | `true` | The writer completed. The caller can run `post_save_cmds`. |

The writer suppresses events on the temporary path and emits supported write events around publication. Neovim 0.12.0 lacks `SessionWritePre`. Normally nested events are suppressed. An integration can request them explicitly with `atomic_save.nested_events`. `SessionWritePost` must see the final `v:this_session`. ShaDa and extra commands follow the script.

### Ownership across editors

1. Stage each file outside the lock. Another editor must be able to save while this one is serializing or waiting on a listener.
2. Acquire the directory lock in [storage.lua](../lua/auto-session/storage.lua) only around the final checks and mutation. The lock key folds case and strips trailing x characters. This makes `work.vim`, `workx.vim` and `workxx.vim` share a lock because layouts and commands can overlap.
3. Recheck the destination and neighboring layout before the primary rename. Snapshot the published file under the lock because rename can change its status-change time. The version comparison uses device, inode, length, modification time and status-change time. It does not use access time.
4. Release before notifying write listeners. A synchronous metadata owner may acquire the lock briefly via `with_current_save`. Each built-in companion reacquires it after staging and checks both the published script and its own previous version. A stale writer discards its stage and skips the success hook. A redirected `v:this_session` can leave the disk version unchanged. A rejected listener therefore also sets `listener_error` so the caller sees failure after publication.
5. Every ordinary error unwinds the lock. Killing a writer in this short section may leave a lock directory. Multi-file crash recovery and coordination with programs that ignore these locks are outside the guarantee.

[Atomic save tests](../tests/atomic_save_spec.lua) trace event order. [Concurrent save tests](../tests/concurrent_save_spec.lua) pause a second Neovim midway through a companion write. [Managed file tests](../tests/managed_files_spec.lua) cover stale listeners, permissions, metadata cleanup and failure after publication.

### Legacy migration

`Storage.prepare_migration` snapshots the old layout before pre-restore hooks. A veto leaves all filenames intact. After the hooks, the returned function locks both names in a stable order and handles shared locks once. A legacy delete takes the same locks and aborts if another editor has published the modern name. It uses the same destination checks as picker copies. A command file already at the destination could run on restore even if the old layout never had any commands. Refuse every occupied slot, including registered suffixes.

Link companions first and the layout last, then verify both sets of names. Hard links preserve permissions and fail if a name already exists. Removing the old primary commits the migration. On earlier errors, remove only unchanged links created by this attempt. Ordinary cleanup errors can leave duplicate names. A crash can strand locks or links, so inspect the directory before retrying. See [migration tests](../tests/legacy_companions_spec.lua).

### Restore

`restore_session` resolves the name and handles legacy lookup. `restore_session_file` checks native script markers and conflicting paths before pre-restore hooks, optional LSP shutdown and buffer removal. Validation catches common truncation cases. It does not make scripts safe to execute. Only source trusted files.

`restore_session_file` resolves the absolute path before calling hooks. It protects `load_layout` with `pcall` and clears `restore_in_progress` on return. `restore_guard` snapshots the script and its adjacent commands, including the absence of a command file. Revalidate after callbacks and before and after each source attempt. Keep locks out of user code. A writer can still change a path between a check and the next filesystem operation.

The `started` flag separates an early veto from a potentially partial restore. Once set, a failure disables autosave, clears ownership and leaves branch watching stopped until a successful restore. Read ShaDa before clearing windows. Restore the previous `g:SessionLoad` marker even when the script throws. [Failure and retry tests](../tests/restore_safety_spec.lua) cover these transitions.

During `:source`, `restore_in_progress` prevents a recursive directory switch. Neovim can also source the adjacent extra-command file. When modified buffers survive cleanup, `source_session` temporarily disables `confirm` around each protected source call to avoid silently writing a draft. [The draft test](../tests/restore_confirm_spec.lua) checks memory and disk separately. A `silent!` retry may recover part of a layout. The first error still reaches the configured handler. The default handler disables autosave for most failures. [Restore guard tests](../tests/restore_guard_spec.lua) check that preflight failures leave the existing windows intact.

### Two cleanup paths

`:AutoSession purgeOrphaned` checks directory existence and uses the normal deletion path. For expiry, [Lib.scan_expired](../lua/auto-session/lib.lua) runs in a libuv worker and returns candidate filenames as JSON. The editor processes small batches using the shared lock and ownership rules. `Storage.expire` skips active or busy sessions and rechecks access time before opening a native header. Reading the header can update access time. Latest-session lookup uses modification time. Test both paths if you change file recognition.

## Where to add a change

- **New option.** Update the annotation and default in [config.lua](../lua/auto-session/config.lua). Check automatic and manual behavior separately. Follow the [documentation build steps](../CONTRIBUTING.md#update-the-documentation).
- **New picker action.** Put filesystem behavior in the core. Pass a decoded key or discovered path from each adapter. Test the core result and what remains visible in the [picker UI](../tests/mini-tests/test_ui.lua).
- **New hook.** Decide what runs on veto, failure before publication, failure after publication and success. A post-success hook alone cannot restore temporary UI on every failure. Document the arguments and test their order.
