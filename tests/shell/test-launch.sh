#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
# shellcheck source=tests/shell/fixtures.sh
source "$(dirname -- "$0")/fixtures.sh"
export INVENTOR_PREFIX="$work/launch prefix" INVENTOR_RUNNER="$work/runner"
make_prefix "$INVENTOR_PREFIX"
make_runner "$INVENTOR_RUNNER"
cli="$project/scripts/inventor-on-linux.sh"
license="$INVENTOR_PREFIX/$license_path"
mv "$license" "$work/licensing.exe"
if "$launcher" > "$work/missing.log" 2>&1; then fail 'missing Licensing Service accepted'; fi
grep -Fq 'Autodesk Licensing Service not installed.' "$work/missing.log" || fail 'missing service was not diagnosed'
[[ ! -e $FAKE_LOG ]] || fail 'Wine ran before both services were validated'
mv "$work/licensing.exe" "$license"

mv "$INVENTOR_PREFIX/$identity_path" "$work/identity.exe"
if "$launcher" > "$work/missing.log" 2>&1; then fail 'missing Identity Manager accepted'; fi
grep -Fq 'Identity Manager not installed.' "$work/missing.log" || fail 'missing Identity Manager was not diagnosed'
[[ ! -e $FAKE_LOG ]] || fail 'Wine ran before both services were validated'
mv "$work/identity.exe" "$INVENTOR_PREFIX/$identity_path"

if FAKE_EXIT_SERVICE=1 timeout 5 "$launcher" > "$work/dead.log" 2>&1; then fail 'dead service accepted'; fi
grep -Fq 'exited before Inventor launch' "$work/dead.log" || fail 'dead service was not diagnosed promptly'
if grep -Fq 'C:\Program Files\Autodesk\Inventor' "$FAKE_LOG"; then fail 'started Inventor after child died'; fi

# A listening endpoint in an old .data file alone does not establish readiness.
WINEPREFIX="$INVENTOR_PREFIX" python3 "$project/tests/shell/fake-licensing.py" &
stale_listener=$!; children+=("$stale_listener")
data="$INVENTOR_PREFIX/drive_c/ProgramData/Autodesk/AdskLicensingService/AdskLicensingService.data"
for ((attempt=0; attempt<100; attempt++)); do
  [[ -f $data ]] && break
  sleep .05
done
[[ -f $data ]] || fail 'fixture did not publish the old endpoint'
export INVENTOR_LICENSING_TIMEOUT=1
# A live but silent service only delays the launch: reported, not fatal.
touch "$INVENTOR_PREFIX/release"  # let the fake Inventor exit at once
FAKE_LOG="$work/timeout-wine.log" FAKE_NO_ENDPOINT=1 timeout 10 "$launcher" > "$work/timeout.log" 2>&1 ||
  fail 'readiness timeout blocked the launch'
unlink "$INVENTOR_PREFIX/release"
grep -Fq 'Timed out waiting for Autodesk Licensing Service' "$work/timeout.log" || fail 'readiness timeout was not diagnosed'
grep -Fq 'Warning: starting Inventor before' "$work/timeout.log" || fail 'readiness timeout warning missing'
grep -Fq 'C:\Program Files\Autodesk\Inventor' "$work/timeout-wine.log" || fail 'Inventor did not start after readiness timeout'
unset INVENTOR_LICENSING_TIMEOUT

mkdir -p "$INVENTOR_PREFIX/drive_c/Program Files/Common Files/Autodesk Shared/RealDWG Shared 2027"
mkdir "$work/caller"
cd "$work/caller"
touch 'two words.ipt' "$work/good-xauth" "$XDG_RUNTIME_DIR/xauth_decoy"
export XAUTHORITY="$work/good-xauth"
# A terminal can legitimately omit USER.
unset USER
"$launcher" 'two words.ipt' /silent -example &
launch_pid=$!; children+=("$launch_pid")
await_log 'C:\Program Files\Autodesk\Inventor'
grep -Fq "winepath | -w | $XAUTHORITY" "$FAKE_LOG" || fail 'winepath did not use the launch runner/environment'
grep -Fq "Z:$work/caller/two words.ipt | $XAUTHORITY | /silent | -example" "$FAKE_LOG" || fail 'file or option arguments changed incorrectly'
[[ -f "$INVENTOR_PREFIX/drive_c/users/$(id -un)/AppData/Roaming/Autodesk/Inventor 2027/RealDWGSettings.xml" ]] || fail 'USER fallback used the wrong profile'

ln -s "$INVENTOR_PREFIX" "$work/alias"
for command in launch init-prefix setup-dxvk disable-addins repair-vc-runtime restore-prefix; do
  args=("$command")
  [[ $command != restore-prefix ]] || args+=("$work/alias")
  if INVENTOR_PREFIX="$work/alias" timeout 5 "$cli" "${args[@]}" > "$work/busy.log" 2>&1; then fail "$command ignored prefix lock"; fi
  grep -Fq 'Wine prefix is busy' "$work/busy.log" || fail "$command did not contend for the prefix lock"
done
kill -TERM "$launch_pid"
status=0; wait "$launch_pid" || status=$?
[[ $status == 143 ]] || fail 'launcher did not propagate its termination status'
INVENTOR_PREFIX="$work/alias" "$cli" disable-addins || fail 'prefix lock leaked into a child process'

# init-prefix must run its own DXVK setup while still holding a single lock.
mkdir -p "$INVENTOR_RUNNER/share/inventor-unsafe" "$work/dxvk/"{x64,x32}
printf '%s\n' "$INVENTOR_RUNNER" > "$INVENTOR_RUNNER/share/inventor-unsafe/base-wine"
ln -s wine "$INVENTOR_RUNNER/bin/wineboot"
ln -s wine "$INVENTOR_RUNNER/bin/wineserver"
for arch in x64 x32; do
  for dll in d3d11 dxgi; do printf '%s\n' "$arch" > "$work/dxvk/$arch/$dll.dll"; done
done
new_prefix="$work/new prefix"
INVENTOR_PREFIX="$new_prefix" INVENTOR_DXVK="$work/dxvk" timeout 5 "$cli" init-prefix
[[ $(<"$new_prefix/drive_c/windows/system32/dxgi.dll") == x64 ]] || fail 'init-prefix did not complete its DXVK setup'
