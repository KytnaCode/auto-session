---
name: Bug report
about: Report a reproducible problem with this fork
title: "[BUG] "
labels: bug
---

## What happened?

Describe the expected result and the actual behavior. Mention whether this was a startup, exit, manual command or picker action.

## How can we reproduce it?

Include a minimal setup, launch arguments and steps using a disposable session directory. For a storage issue, identify which files changed or went missing. Keep a backup before attempting a reproduction.

## Environment

- AutoSession revision and plugin manager
- Neovim version from `nvim --version` (0.12 or later)
- OS and filesystem, including any network mounts or symlinks
- Output from `:set sessionoptions?` and `:checkhealth auto-session`
- Relevant messages with `log_level = "debug"`

Redact private paths and project data. Avoid uploading session scripts or ShaDa files.
