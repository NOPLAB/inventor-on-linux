#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Forward the browser callback to the real Identity Manager without logging its code.
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
mkdir -p "$state_dir/logs"
callback_log() {
  printf '%s %s\n' "$(date -Is)" "$1" >> "$state_dir/logs/callback-status.log"
}
valid_uri() {
  local uri=$1 scheme=${1%%:*} LC_ALL=C
  [[ ${#uri} -le 8192 && $uri = *:* && ! $uri =~ [[:cntrl:]] ]] || return 1
  [[ ${scheme,,} = adskidmgr || ${scheme,,} = adsk.idmgr ]]
}
if [[ $# != 1 ]] || ! valid_uri "$1"; then
  callback_log 'callback rejected: invalid URI'
  exit 2
fi
if select_launch_session; then
  export WINEPREFIX="$session_prefix" INVENTOR_PREFIX="$session_prefix" INVENTOR_RUNNER="$session_runner"
  wine="$INVENTOR_RUNNER/bin/wine"
else
  case $? in
    1) reason=; WINEPREFIX=$(canonical_path "$WINEPREFIX");;
    2) reason='multiple live Inventor sessions';;
    *) reason='session registry unavailable';;
  esac
  if [[ -n ${reason:-} ]]; then
    callback_log "callback rejected: $reason"
    printf 'Cannot deliver Inventor sign-in callback: %s.\n' "$reason" >&2
    exit 1
  fi
fi
callback_log 'callback received'
export WINEDEBUG=-all
if [[ ! -x $wine ]] || ! identity=$(identity_exe) || [[ ! -f $identity ]]; then
  callback_log 'callback failed: Wine runner or Identity Manager unavailable'
  exit 1
fi
shopt -s nullglob
for event in "$WINEPREFIX/drive_c/ProgramData/Autodesk/IDSDK"/*/interprocess/*/IDSDKQuit-v2-*; do
  pid=${event##*IDSDKQuit-v2-}
  [[ $pid =~ ^[0-9]+$ && -f $event && ! -L $event ]] || continue
  directory=$(canonical_path "${event%/*}") || continue
  [[ $directory = "$WINEPREFIX/drive_c/ProgramData/Autodesk/IDSDK/"* ]] || continue
  target="$directory/AdOAuth2Code-$pid"
  [[ ! -e $target && ! -L $target ]] || continue
  pending=$(mktemp -- "$directory/.AdOAuth2Code.XXXXXXXXXX")
  if { printf '\001'; head -c 23 /dev/zero; } > "$pending"; then
    # Publish a complete event, without replacing a concurrent callback's event.
    if ! ln -T -- "$pending" "$target" 2>/dev/null && [[ ! -e $target && ! -L $target ]]; then
      unlink -- "$pending"
      callback_log 'callback failed: could not publish IPC event'
      exit 1
    fi
  else
    unlink -- "$pending"
    exit 1
  fi
  unlink -- "$pending"
done
status=0
"$wine" "$identity" "$1" >/dev/null 2>&1 || status=$?
callback_log "Identity Manager client exit=$status"
exit "$status"
