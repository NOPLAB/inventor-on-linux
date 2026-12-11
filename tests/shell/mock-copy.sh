#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
copy_args=("$@")
if [[ ${copy_args[-2]} == "${FAIL_COPY_SOURCE:-}" ]]; then
  printf 'partial mock write' > "${copy_args[-1]}"
  exit 43
fi
exec "$REAL_CP" "$@"
