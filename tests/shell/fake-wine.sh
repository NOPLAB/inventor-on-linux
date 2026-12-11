#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
printf '%s | %s | %s | %s | %s\n' "$0" "$WINEPREFIX" "$1" "${2:-}" "${XAUTHORITY:-}" >> "$FAKE_LOG"
case "$1" in
  *Inventor.exe)
    while [[ ! -f $WINEPREFIX/release ]]; do sleep .05; done
    ;;
esac
