#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
# shellcheck source=tests/shell/fixtures.sh
source "$(dirname -- "$0")/fixtures.sh"
active="$work/active prefix"
configured="$work/configured prefix"
second="$work/second prefix"
active_runner="$work/active runner"
configured_runner="$work/configured runner"
for prefix in "$active" "$configured" "$second"; do make_prefix "$prefix"; done
make_runner "$active_runner"
make_runner "$configured_runner"
ln -s "$active" "$work/prefix-alias"
ln -s "$active_runner" "$work/runner-alias"
# shellcheck disable=SC2016 # Write parameter expansions for the test config.
printf 'INVENTOR_PREFIX=${INVENTOR_PREFIX:-%q}\nINVENTOR_RUNNER=${INVENTOR_RUNNER:-%q}\n' "$configured" "$configured_runner" > "$INVENTOR_CONFIG"
uri='AdSk.IdMgR://callback?code=fixture-only&state=two words'
INVENTOR_PREFIX="$work/prefix-alias" INVENTOR_RUNNER="$work/runner-alias" "$launcher" &
first_pid=$!; children+=("$first_pid")
await_log Inventor.exe
"$callback" "$uri"
grep -Fq -- "$active_runner/bin/wine | $active | $active/$identity_path | $uri |" "$FAKE_LOG" || fail 'callback did not use the live prefix and runner'
[[ -f $active/$ipc_path/AdOAuth2Code-123 && ! -e $configured/$ipc_path/AdOAuth2Code-123 ]] || fail 'IPC was not scoped to the live prefix'
printf 'preserve' > "$active/$ipc_path/AdOAuth2Code-123"
"$callback" "$uri"
[[ $(<"$active/$ipc_path/AdOAuth2Code-123") == preserve ]] || fail 'duplicate callback overwrote an existing IPC event'

INVENTOR_PREFIX="$second" INVENTOR_RUNNER="$active_runner" "$launcher" &
second_pid=$!; children+=("$second_pid")
await_log "| $second | C:"
count=$(wc -l < "$FAKE_LOG")
if "$callback" "$uri"; then fail 'ambiguous callback accepted'; fi
[[ $(wc -l < "$FAKE_LOG") == "$count" ]] || fail 'ambiguous callback started Wine'
grep -qi 'multiple.*sessions' "$INVENTOR_STATE_DIR/logs/callback-status.log" || fail 'ambiguity not logged'
touch "$second/release"
wait "$second_pid"
"$callback" "$uri"
[[ ! -e $configured/$ipc_path/AdOAuth2Code-123 && ! -e $second/$ipc_path/AdOAuth2Code-123 ]] || fail 'stopped session affected routing'
touch "$active/release"
wait "$first_pid"
"$callback" "$uri"
grep -Fq -- "$configured_runner/bin/wine | $configured | $configured/$identity_path | $uri |" "$FAKE_LOG" || fail 'callback did not fall back to configured prefix and runner'
[[ -z $(find "$XDG_RUNTIME_DIR/inventor-on-linux" -mindepth 1 -print -quit) ]] || fail 'session record leaked'

# A reused PID (wrong start time) must not prevent fallback routing.
stale="$XDG_RUNTIME_DIR/inventor-on-linux/session.stale"
mkdir "$stale"
printf '%s\n' "$$" 0 "$(</proc/sys/kernel/random/boot_id)" "$second" "$active_runner" > "$stale/active"
"$callback" "$uri"
[[ ! -e $second/$ipc_path/AdOAuth2Code-123 ]] || fail 'callback used a stale session'

XDG_RUNTIME_DIR="$work/runtime-missing"
unlink "$active/release"
INVENTOR_PREFIX="$active" INVENTOR_RUNNER="$active_runner" "$launcher" &
first_pid=$!; children+=("$first_pid")
cache="$XDG_CACHE_HOME/inventor-on-linux"
for ((attempt=0; attempt<400; attempt++)); do
  records=("$cache"/session.*/active)
  [[ -f ${records[0]} ]] && break
  sleep .05
done
[[ -f ${records[0]} && $(stat -c '%a' "$cache") == 700 ]] || fail 'private cache fallback was not published'
"$callback" "$uri"
kill -TERM "$first_pid"
rc=0; wait "$first_pid" || rc=$?
[[ $rc == 143 && ! -e ${records[0]} ]] || fail 'termination did not remove its cache record'

count=$(wc -l < "$FAKE_LOG")
printf -v oversized '%08200d' 0
for bad in adskidmgr 'another:callback' $'adskidmgr:bad\nvalue' $'adskidmgr:bad\x7fvalue' "adskidmgr:$oversized"; do
  if "$callback" "$bad"; then fail 'invalid URI accepted'; fi
done
if "$callback" "$uri" extra; then fail 'multiple URI arguments accepted'; fi
[[ $(wc -l < "$FAKE_LOG") == "$count" ]] || fail 'invalid callback started Wine'
if grep -Fq 'fixture-only' "$INVENTOR_STATE_DIR/logs/callback-status.log"; then fail 'callback log leaked the code'; fi
