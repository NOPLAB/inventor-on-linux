#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034
project=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
mkdir -p "$project/.work"
work=$(mktemp -d "$project/.work/runtime-test.XXXXXXXX")
children=()
cleanup() {
  local child
  for child in "${children[@]}"; do kill "$child" 2>/dev/null || :; done
  wait || :
  find "$work" -depth -delete
}
trap cleanup EXIT
export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_RUNTIME_DIR="$work/runtime"
export XDG_CACHE_HOME="$work/cache" XDG_DATA_HOME="$work/data" XDG_STATE_HOME="$work/state-home"
export INVENTOR_CONFIG="$work/config.sh" INVENTOR_STATE_DIR="$work/state" FAKE_LOG="$work/wine.log"
mkdir -m 700 "$HOME" "$XDG_RUNTIME_DIR"
unset WINEPREFIX INVENTOR_PREFIX INVENTOR_RUNNER
callback="$project/scripts/adskidmgr-callback.sh"
launcher="$project/scripts/launch-inventor.sh"
identity_path='drive_c/Program Files/Autodesk/AdskIdentityManager/Current/AdskIdentityManager.exe'
license_path='drive_c/Program Files (x86)/Common Files/Autodesk Shared/AdskLicensing/1/AdskLicensingService/AdskLicensingService.exe'
inventor_path='drive_c/Program Files/Autodesk/Inventor 2027/Bin/Inventor.exe'
ipc_path='drive_c/ProgramData/Autodesk/IDSDK/user/interprocess/socket'
make_prefix() {
  local path
  for path in "$identity_path" "$license_path" "$inventor_path"; do
    mkdir -p -- "$1/${path%/*}"
    touch -- "$1/$path"
  done
  mkdir -p -- "$1/$ipc_path"
  touch -- "$1/$ipc_path/IDSDKQuit-v2-123"
}
make_runner() {
  mkdir -p "$1/bin"
  ln -s "$project/tests/shell/fake-wine.sh" "$1/bin/wine"
}
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
await_log() {
  local attempt
  for ((attempt=0; attempt<400; attempt++)); do
    if [[ -f $FAKE_LOG ]] && grep -Fq -- "$1" "$FAKE_LOG"; then return; fi
    sleep .05
  done
  fail "expected fake Wine call: $1"
}
