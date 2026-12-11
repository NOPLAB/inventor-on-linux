#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
# shellcheck source=tests/shell/fixtures.sh
source "$(dirname -- "$0")/fixtures.sh"
root="$work/installed"
runner="$root/runner"
base="$root/base"
wrapper="$work/wrapper.sh"
mkdir -p "$runner/runtime/bin" "$runner/lib/wine/"{x86_64-windows,i386-windows} "$base/lib/wine/"{x86_64-windows,i386-windows}
ln -s "$project/tests/shell/fake-wine.sh" "$runner/runtime/bin/wine"
sed "s|/opt/inventor-on-linux|$root|g" "$project/packaging/debian/wine-wrapper.sh" > "$wrapper"
export WINEPREFIX="$work/wrapper prefix"
unset DISPLAY
mkdir -p "$WINEPREFIX/drive_c/windows/"{system32,syswow64}
x64="$WINEPREFIX/drive_c/windows/system32/wintrust.dll"
x86="$WINEPREFIX/drive_c/windows/syswow64/wintrust.dll"
patched="$runner/lib/wine/x86_64-windows/wintrust.dll"
printf 'original 64' > "$x64"
printf 'patched 64' > "$patched"
printf 'stock 32' > "$base/lib/wine/i386-windows/wintrust.dll"
printf 'patched 32' > "$runner/lib/wine/i386-windows/wintrust.dll"
mkdir "$work/bin"
export REAL_CP
REAL_CP=$(command -v cp)
ln -s "$project/tests/shell/mock-copy.sh" "$work/bin/cp"
export PATH="$work/bin:$PATH"

status=0
FAIL_COPY_SOURCE="$x64" bash "$wrapper" test 2>"$work/backup-error.log" || status=$?
[[ $status != 0 && ! -e $FAKE_LOG ]] || fail 'backup failure did not block Wine'
[[ ! -e $x64.inventor-unsafe-original ]] || fail 'copy failure left a partial backup'
[[ $(<"$x64") == 'original 64' ]] || fail 'backup failure overwrote the installed DLL'

status=0
FAIL_COPY_SOURCE="$patched" bash "$wrapper" test 2>"$work/install-error.log" || status=$?
[[ $status != 0 && ! -e $FAKE_LOG ]] || fail 'installation copy failure did not block Wine'
[[ $(<"$x64") == 'original 64' ]] || fail 'copy failure left a partial installed DLL'
[[ $(<"$x64.inventor-unsafe-original") == 'original 64' ]] || fail 'installation failure damaged the backup'

# A pair of concurrent first calls must only back up the unpatched originals.
other="$work/parallel prefix"
mkdir -p "$other/drive_c/windows/"{system32,syswow64}
cp -- "$x64" "$other/drive_c/windows/system32/wintrust.dll"
WINEPREFIX="$other" bash "$wrapper" test &
first=$!; children+=("$first")
WINEPREFIX="$other" bash "$wrapper" test &
second=$!; children+=("$second")
wait "$first"
wait "$second"
[[ $(<"$other/drive_c/windows/system32/wintrust.dll.inventor-unsafe-original") == 'original 64' ]] || fail 'concurrent wrapper calls corrupted the original backup'
[[ $(<"$other/drive_c/windows/syswow64/wintrust.dll.inventor-unsafe-original") == 'stock 32' ]] || fail 'backup from stock runtime was not preserved'
[[ $(<"$other/drive_c/windows/system32/wintrust.dll") == 'patched 64' ]] || fail '64-bit DLL was not installed'
[[ $(<"$other/drive_c/windows/syswow64/wintrust.dll") == 'patched 32' ]] || fail '32-bit DLL was not installed'
[[ $(wc -l < "$FAKE_LOG") == 2 ]] || fail 'both successful wrapper calls must run Wine'
[[ -z $(find "$WINEPREFIX" "$other" -name '*.pending.*' -print -quit) ]] || fail 'wrapper left a staged DLL'
[[ ! -e $x86 ]] || fail 'a failed wrapper invocation reached the next architecture'
