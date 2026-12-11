#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Source from a script, after enabling set -euo pipefail.
project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
config_file="${INVENTOR_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/inventor-on-linux/config.sh}"
if test -f "$config_file"; then source "$config_file"; fi
if test -f "$project_dir/config.local.sh"; then source "$project_dir/config.local.sh"; fi
if test -f "$project_dir/package-defaults.sh"; then source "$project_dir/package-defaults.sh"; fi
export INVENTOR_STATE_DIR="${INVENTOR_STATE_DIR:-$project_dir}"
state_dir="$INVENTOR_STATE_DIR"
export INVENTOR_PREFIX="${INVENTOR_PREFIX:-${WINEPREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/inventor-on-linux/prefix}}"
case "$INVENTOR_PREFIX" in /*) ;; *) echo 'Use an absolute Wine prefix path.' >&2; exit 2 ;; esac
export WINEPREFIX="$INVENTOR_PREFIX"
export INVENTOR_WINTRUST_PRESERVE_FILE_ERRORS=1
export INVENTOR_RUNNER="${INVENTOR_RUNNER:-$project_dir/result}"
wine="$INVENTOR_RUNNER/bin/wine"
if ! test -r "${XAUTHORITY:-}" || ! test -f "${XAUTHORITY:-}"; then
  runtime=${XDG_RUNTIME_DIR:-/run/user/$UID}
  [[ $runtime = /* ]] || runtime=/run/user/$UID
  for candidate in "$runtime"/xauth_*; do
    if [[ -r $candidate && -f $candidate ]]; then export XAUTHORITY="$candidate"; break; fi
  done
fi
# Use the per-user runtime directory when available. Never use a shared /tmp
# path for callback routing. The cache fallback can outlive a boot.
private_session_dir() {
  local runtime=${XDG_RUNTIME_DIR:-/run/user/$UID} base dir
  if [[ $runtime = /* && -d $runtime && -O $runtime ]]; then
    base=$runtime
  else
    base=${XDG_CACHE_HOME:-$HOME/.cache}
    [[ $base = /* ]] || base=$HOME/.cache
  fi
  dir=$base/inventor-on-linux
  (umask 077; mkdir -p -- "$dir") || return 1
  [[ ! -L $dir && -d $dir && -O $dir && $(stat -c '%a' -- "$dir") == 700 ]] || {
    echo 'Inventor session directory must be user-owned and private (0700).' >&2
    return 1
  }
  printf '%s\n' "$dir"
}

# /proc start time distinguishes a stale record from a reused PID. The boot
# ID handles the same PID/start-time combination after a reboot.
process_start() {
  local stat
  local -a fields
  [[ $1 =~ ^[1-9][0-9]*$ && -O /proc/$1 ]] || return 1
  { IFS= read -r stat < "/proc/$1/stat"; } 2>/dev/null || return 1
  read -r -a fields <<< "${stat##*) }"
  [[ ${fields[0]:-} != Z && -n ${fields[19]:-} ]] || return 1
  printf '%s\n' "${fields[19]}"
}

canonical_path() {
  # Preserve embedded/trailing newlines during realpath, then reject them:
  # session records are line-oriented and must not be ambiguous.
  local path
  IFS= read -r -d '' path < <(realpath -mz -- "$1") || return 1
  [[ $path != *$'\n'* ]] || { echo 'Inventor paths must not contain newlines.' >&2; return 1; }
  printf '%s\n' "$path"
}

publish_launch_session() {
  local dir start boot
  dir=$(private_session_dir) || return 1
  start=$(process_start "$$") || return 1
  boot=$(</proc/sys/kernel/random/boot_id)
  launch_session=$(mktemp -d -- "$dir/session.XXXXXXXXXX") || return 1
  printf '%s\n' "$$" "$start" "$boot" "$WINEPREFIX" "$INVENTOR_RUNNER" > "$launch_session/.pending" &&
    mv -T -- "$launch_session/.pending" "$launch_session/active"
}

# 0 = selected, 1 = none, 2 = ambiguous, 3 = cannot read the registry.
select_launch_session() {
  local dir path record boot start
  local -a fields
  dir=$(private_session_dir) || return 3
  boot=$(</proc/sys/kernel/random/boot_id)
  local count=0
  for path in "$dir"/session.*; do
    record=$path/active
    [[ ! -L $path && ! -L $record && -f $record && -O $record ]] || continue
    { mapfile -t fields < "$record"; } 2>/dev/null || continue
    [[ ${#fields[@]} == 5 && ${fields[2]} == "$boot" ]] || continue
    start=$(process_start "${fields[0]}") || continue
    [[ $start == "${fields[1]}" && ${fields[3]} = /* && ${fields[4]} = /* ]] || continue
    count=$((count + 1))
    (( count == 1 )) || return 2
    # Read by the callback after this helper succeeds.
    # shellcheck disable=SC2034
    session_prefix=${fields[3]}
    # shellcheck disable=SC2034
    session_runner=${fields[4]}
  done
  (( count == 1 ))
}

# The inode is shared by all local entry points, even when a symlink or a
# different XDG configuration names the same prefix. Never unlink the lock:
# another process may already have it open. Keep the fd in the caller.
lock_prefix() {
  local path=$1 lock
  [[ $path = /* ]] || { echo 'Use an absolute Wine prefix path.' >&2; return 2; }
  WINEPREFIX=$(canonical_path "$path") || return 1
  INVENTOR_PREFIX=$WINEPREFIX
  [[ -d $WINEPREFIX ]] || { printf 'Wine prefix does not exist: %s\n' "$WINEPREFIX" >&2; return 1; }
  lock=$WINEPREFIX/.inventor-on-linux.lock
  command -v flock >/dev/null || { echo 'Missing command: flock' >&2; return 1; }
  if [[ -L $lock ]] || ! exec {prefix_lock_fd}>>"$lock"; then
    printf 'Cannot open Wine prefix lock: %s\n' "$lock" >&2
    return 1
  fi
  local status=0
  flock -en -E 75 "$prefix_lock_fd" || status=$?
  case $status in
    0) return 0;;
    75) printf 'Wine prefix is busy: %s\n' "$WINEPREFIX" >&2;;
    *) printf 'Cannot lock Wine prefix: %s\n' "$WINEPREFIX" >&2;;
  esac
  exec {prefix_lock_fd}>&-
  return "$status"
}

identity_exe() {
  local root="$WINEPREFIX/drive_c/Program Files/Autodesk/AdskIdentityManager"
  if [[ -f $root/Current/AdskIdentityManager.exe ]]; then
    printf '%s\n' "$root/Current/AdskIdentityManager.exe"
  elif [[ -d $root ]]; then
    find "$root" -mindepth 2 -maxdepth 2 -name AdskIdentityManager.exe -type f | sort -V | tail -1
  else
    return 1
  fi
}
licensing_exe() {
  local root="$WINEPREFIX/drive_c/Program Files (x86)/Common Files/Autodesk Shared/AdskLicensing"
  if [[ -f $root/Current/AdskLicensingService/AdskLicensingService.exe ]]; then
    printf '%s\n' "$root/Current/AdskLicensingService/AdskLicensingService.exe"
  elif [[ -d $root ]]; then
    find "$root" -path '*/AdskLicensingService/AdskLicensingService.exe' -type f | sort -V | tail -1
  else
    return 1
  fi
}
media_tools() {
  if test -n "${INVENTOR_MEDIA_TOOLS:-}"; then printf '%s\n' "$INVENTOR_MEDIA_TOOLS";
  else nix build "$project_dir#media-tools" --no-link --print-out-paths; fi
}
dxvk_tools() {
  if test -n "${INVENTOR_DXVK:-}"; then printf '%s\n' "$INVENTOR_DXVK";
  else nix build "$project_dir#dxvk" --no-link --print-out-paths; fi
}
