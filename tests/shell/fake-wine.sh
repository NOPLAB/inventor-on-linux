#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
printf -v entry '%s | %s | %s | %s | %s' "$0" "$WINEPREFIX" "$1" "${2:-}" "${XAUTHORITY:-}"
if (( $# > 2 )); then printf -v extra ' | %s' "${@:3}"; entry+=$extra; fi
printf '%s\n' "$entry" >> "$FAKE_LOG"
case "$1" in
  -i)
    mkdir -p "$WINEPREFIX/drive_c/windows/"{system32,syswow64}
    touch "$WINEPREFIX/user.reg"
    ;;
  winepath) printf 'Z:%s\r\n' "$3";;
  *AdskIdentityManager.exe)
    if (( $# == 1 )); then exec sleep 60; fi
    ;;
  *AdskLicensingService.exe)
    if [[ ${FAKE_EXIT_SERVICE:-0} == 1 ]]; then exit 9; fi
    if [[ ${FAKE_NO_ENDPOINT:-0} == 1 ]]; then exec sleep 60; fi
    exec python3 "$(dirname -- "$(readlink -f -- "$0")")/fake-licensing.py"
    ;;
  *Inventor.exe)
    while [[ ! -f $WINEPREFIX/release ]]; do sleep .05; done
    ;;
esac
