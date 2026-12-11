#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
runner=/opt/inventor-on-linux/runner
base=/opt/inventor-on-linux/base
if test "${1:-}" = --version || test "${1:-}" = --help; then
  exec "$runner/runtime/bin/wine" "$@"
fi
: "${WINEPREFIX:?Set WINEPREFIX to a dedicated initialized Inventor prefix}"
test -d "$WINEPREFIX/drive_c/windows/system32" || {
  echo 'Initialize the dedicated prefix with inventor-on-linux init-prefix.' >&2
  exit 2
}

atomic_copy() {
  local source=$1 destination=$2 pending status=0
  pending=$(mktemp -- "$destination.pending.XXXXXXXXXX") || return $?
  cp -L --preserve=mode -- "$source" "$pending" && mv -T -- "$pending" "$destination" || status=$?
  if (( status != 0 )); then
    unlink -- "$pending"
    printf 'Could not install Wine DLL file: %s\n' "$destination" >&2
  fi
  return "$status"
}

# Parallel Wine invocations must not save a patched DLL as the original.
# Close the lock fd at the end of this subshell, before starting Wine.
(
  exec 9>>"$WINEPREFIX/.inventor-on-linux-wintrust.lock"
  flock -x 9
  for pair in x86_64-windows:system32 i386-windows:syswow64; do
    arch=${pair%%:*}
    directory="$WINEPREFIX/drive_c/windows/${pair#*:}"
    test -d "$directory" || continue
    target="$directory/wintrust.dll"
    backup="$target.inventor-unsafe-original"
    patched="$runner/lib/wine/$arch/wintrust.dll"
    if ! test -f "$backup"; then
      source="$target"
      if ! test -e "$source"; then source="$base/lib/wine/$arch/wintrust.dll"; fi
      atomic_copy "$source" "$backup"
    fi
    if ! cmp -s "$patched" "$target"; then
      atomic_copy "$patched" "$target"
    fi
  done
)
if test -n "${DISPLAY:-}" && test "${INVENTOR_WINDOW_SHAPE_FIX:-1}" != 0; then
  setsid -f "$runner/bin/inventor-window-shape" >> "$WINEPREFIX/.inventor-window-shape.log" 2>&1
fi
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}wintrust=n"
exec "$runner/runtime/bin/wine" "$@"
