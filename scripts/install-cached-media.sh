#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

argument_error() {
  printf 'install: %s\n' "$1" >&2
  exit 2
}

install_args=()
while (( $# )); do
  arg=$1
  opt=${arg%%=*}
  shift
  case "$arg" in
    --dry-run|--redo) install_args+=("$arg"); continue ;;
  esac
  case "$opt" in
    --prefix|--lang|--prepared-prefix|--no-content)
      argument_error "$opt is fixed by the cached-media installer" ;;
    --from|--only|--app)
      if [[ $arg == *=* ]]; then
        value=${arg#*=}
      else
        [[ $# -gt 0 && $1 != -* ]] || argument_error "$opt requires a value"
        value=$1
        shift
      fi
      case "$opt" in
        --from) [[ $value =~ ^[0-9]+$ ]] || argument_error "$opt expects a step number" ;;
        --only) [[ $value =~ ^[0-9]+(,[0-9]+)*$ ]] || argument_error "$opt expects comma-separated step numbers" ;;
        --app) [[ $value == inventor ]] || argument_error "$opt only accepts inventor" ;;
      esac
      install_args+=("$opt=$value") ;;
    -*) argument_error "unsupported option $arg (allowed: --dry-run, --redo, --from, --only, --app)" ;;
    *) argument_error "unexpected argument '$arg'; IMAGE is fixed to the prepared media" ;;
  esac
done

source "$(dirname -- "$0")/common.sh"
cd "$project_dir"
export WINEPREFIX="$INVENTOR_PREFIX"
export INVENTOR_WINTRUST_PRESERVE_FILE_ERRORS=1
export WINEDEBUG=-all
export INV_LOGDIR="$state_dir/logs"
tools=$(media_tools)
export PATH="$INVENTOR_RUNNER/bin:$tools/bin:$PATH"
if test -z "${XAUTHORITY:-}"; then
  for candidate in "${XDG_RUNTIME_DIR:-/run/user/$UID}"/xauth_*; do
    if test -f "$candidate"; then export XAUTHORITY="$candidate"; break; fi
  done
fi
exec "$tools/bin/python3" "$project_dir/vendor/inventor-linux/scripts/install-from-image.py" \
  "$state_dir/build/install-media" --prefix "$WINEPREFIX" --lang ja-JP --no-content --prepared-prefix "${install_args[@]}"
