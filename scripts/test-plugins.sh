#!/usr/bin/env bash
# Run from the repository root. Local and hosted tests use the same archives.
set -euo pipefail
group=${1:-all}
case "$group" in all|core) ;; *) echo "Expected all or core" >&2; exit 2 ;; esac

# Abort on an old cache or a link. Never overwrite a developer's checkout.
for dir in .test .test/plugins; do
  if [[ -L "$dir" ]]; then
    echo "Refusing linked test directory $dir" >&2
    exit 1
  fi
  mkdir -p "$dir"
done

check_archive() {
  if command -v sha256sum >/dev/null; then
    sha256sum -c -
  else
    shasum -a 256 -c -
  fi
}

stage=$(mktemp -d .test/install.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
while read -r repo revision digest; do
  digest=${digest%$'\r'}
  [[ $repo =~ ^[[:alnum:]][[:alnum:]_.-]*/[[:alnum:]][[:alnum:]_.-]*$ && $revision =~ ^[a-f0-9]{40}$ && $digest =~ ^[a-f0-9]{64}$ ]] || {
    echo "Invalid test dependency record for $repo" >&2
    exit 1
  }
  name=${repo##*/}
  if [[ $group == core && $name != plenary.nvim ]]; then continue; fi
  dest=".test/plugins/$name"
  if [[ -e "$dest" || -L "$dest" ]]; then
    marker="$dest/.archive-sha256"
    if [[ ! -L "$dest" && -d "$dest/lua" && ! -L "$marker" && -f "$marker" && $(<"$marker") == "$digest" ]]; then
      continue
    fi
    echo "Unexpected test cache at $dest. Move it aside and retry." >&2
    exit 1
  fi

  archive="$stage/$name.tgz"
  curl --proto '=https' -fsSL --retry 3 "https://codeload.github.com/$repo/tar.gz/$revision" -o "$archive"
  printf '%s  %s\n' "$digest" "$archive" | check_archive
  mkdir "$stage/$name"
  tar xzf "$archive" --strip-components=1 -C "$stage/$name"
  printf '%s\n' "$digest" > "$stage/$name/.archive-sha256"
  mv "$stage/$name" "$dest"
done < scripts/test-plugins.lock
