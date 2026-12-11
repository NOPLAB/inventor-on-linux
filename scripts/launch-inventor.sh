#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
INVENTOR_RUNNER=$(canonical_path "$INVENTOR_RUNNER")
lock_prefix "$WINEPREFIX"
launch_session='' inventor_pid='' identity_pid='' licensing_pid='' readiness_pid=''
# Called by the EXIT trap.
# shellcheck disable=SC2329
cleanup_launch() {
  if [[ -n $launch_session ]]; then
    [[ ! -e $launch_session/active ]] || unlink -- "$launch_session/active"
    [[ ! -e $launch_session/.pending ]] || unlink -- "$launch_session/.pending"
    rmdir -- "$launch_session"
  fi
  local pid
  for pid in "$inventor_pid" "$readiness_pid" "$identity_pid" "$licensing_pid"; do
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || :; fi
  done
  for pid in "$inventor_pid" "$readiness_pid" "$identity_pid" "$licensing_pid"; do
    if [[ -n $pid ]]; then wait "$pid" 2>/dev/null || :; fi
  done
}
trap 'cleanup_launch' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export INVENTOR_WINTRUST_PRESERVE_FILE_ERRORS=1
export WINEDEBUG="${WINEDEBUG:--all}"
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}msquic=;dxgi,d3d11,d3d12,d3d12core=n,b"
wine="$INVENTOR_RUNNER/bin/wine"
[[ -x $wine ]] || { printf 'Wine runner not found: %s\n' "$wine" >&2; exit 1; }
if ! identity=$(identity_exe) || [[ ! -f $identity ]]; then
  echo 'Identity Manager not installed. Check AdskIdentityManager in the selected prefix.' >&2
  exit 1
fi
if ! licensing=$(licensing_exe) || [[ ! -f $licensing ]]; then
  echo 'Autodesk Licensing Service not installed. Check AdskLicensing in the selected prefix.' >&2
  exit 1
fi
bin="$WINEPREFIX/drive_c/Program Files/Autodesk/Inventor 2027/Bin"
[[ -f $bin/Inventor.exe ]] || { echo 'Inventor 2027 not installed in the selected prefix.' >&2; exit 1; }
timeout=${INVENTOR_LICENSING_TIMEOUT:-30}
if ! [[ $timeout =~ ^[1-9][0-9]{0,2}$ ]] || (( timeout > 120 )); then
  echo 'INVENTOR_LICENSING_TIMEOUT must be an integer from 1 to 120 seconds.' >&2
  exit 2
fi
python=${INVENTOR_MEDIA_TOOLS:+$INVENTOR_MEDIA_TOOLS/bin/}python3
command -v "$python" >/dev/null || { echo 'Python 3 is needed to wait for Autodesk Licensing Service.' >&2; exit 1; }

# Resolve local files relative to the caller, not Inventor's Bin directory.
# Run winepath through the selected loader, not another Wine on PATH.
args=()
for arg in "$@"; do
  if [[ -f $arg ]]; then
    path=$(canonical_path "$arg")
    if ! converted=$("$wine" winepath -w "$path" {prefix_lock_fd}>&-) || [[ -z $converted ]]; then
      printf 'winepath could not convert: %s\n' "$path" >&2
      exit 1
    fi
    args+=("${converted%$'\r'}")
  elif [[ $arg = [/-]* || $arg = [a-zA-Z]:* || $arg = \\* || -z $arg ]]; then
    args+=("$arg")
  else
    path=$(canonical_path "$arg")
    args+=("$path")
  fi
done
mkdir -p "$state_dir/logs"
# Inventor may not create this profile setting under Wine (startup error 82).
wine_user=${INVENTOR_WINE_USER:-${USER:-}}
if [[ -z $wine_user ]]; then wine_user=$(id -un); fi
realdwg_settings="$WINEPREFIX/drive_c/users/$wine_user/AppData/Roaming/Autodesk/Inventor 2027/RealDWGSettings.xml"
if ! test -e "$realdwg_settings" && test -d "$WINEPREFIX/drive_c/Program Files/Common Files/Autodesk Shared/RealDWG Shared 2027"; then
  mkdir -p "$(dirname "$realdwg_settings")"
  { printf '\xff\xfe'; printf '%s\r\n' '<?xml version="1.0" encoding="utf-16" standalone="no" ?>' '<RealDWGSettings InstallDirectory="C:\Program Files\Common Files\Autodesk Shared\RealDWG Shared 2027"></RealDWGSettings>' | iconv -f UTF-8 -t UTF-16LE; } > "$realdwg_settings"
fi
publish_launch_session || { echo 'Could not publish the Inventor launch session.' >&2; exit 1; }
started=$(date +%s%N)
# Don't pass the lock fd to Wine: its wineserver and helpers may outlive us.
"$wine" "$identity" {prefix_lock_fd}>&- > "$state_dir/logs/identity-runtime.log" 2>&1 &
identity_pid=$!
"$wine" "$licensing" {prefix_lock_fd}>&- > "$state_dir/logs/licensing-runtime.log" 2>&1 &
licensing_pid=$!
data="$WINEPREFIX/drive_c/ProgramData/Autodesk/AdskLicensingService/AdskLicensingService.data"
"$python" "$project_dir/scripts/wait-licensing.py" "$data" "$started" "$identity_pid" "$licensing_pid" "$timeout" {prefix_lock_fd}>&- &
readiness_pid=$!
status=0
wait "$readiness_pid" || status=$?
readiness_pid=''
if (( status == 3 )); then
  # The services are alive but the endpoint has not answered yet: keep the
  # previous behaviour (start Inventor) rather than blocking sign-in.
  printf 'Warning: starting Inventor before Autodesk Licensing Service answered; see %s/logs.\n' "$state_dir" >&2
elif (( status != 0 )); then
  printf 'Inventor startup failed; see the runtime logs in %s/logs.\n' "$state_dir" >&2
  exit "$status"
fi

cd -- "$bin"
"$wine" 'C:\Program Files\Autodesk\Inventor 2027\Bin\Inventor.exe' "${args[@]}" {prefix_lock_fd}>&- &
inventor_pid=$!
status=0
wait "$inventor_pid" || status=$?
inventor_pid=
exit "$status"
