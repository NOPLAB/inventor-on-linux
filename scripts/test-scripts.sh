#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
shopt -s nullglob
for test_script in tests/shell/test-*.sh; do
  printf '%s\n' "$test_script"
  bash "$test_script"
done
