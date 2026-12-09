#!/usr/bin/env bash
# Self-check for ./loopback.sh merge. What it would get wrong silently: drop the
# other keys of a daemon.json (the engine then starts without its config), or
# overwrite a file that is not JSON.
set -eu

script="$(cd "$(dirname "$0")" && pwd)/loopback.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0

check() {  # check <behaviour> <expected> <actual>
	if [ "$2" = "$3" ]; then echo "ok   $1"; else
		echo "FAIL $1"; echo "  expected: $2"; echo "  actual:   $3"; fails=$((fails + 1)); fi
}

"$script" merge "$t/new.json" >/dev/null
check "a missing file gets the key" 127.0.0.1 "$(jq -r .ip "$t/new.json")"

echo '{"builder": {"gc": {"enabled": true}}, "experimental": false}' > "$t/kept.json"
check "an existing file reports set" set "$("$script" merge "$t/kept.json")"
check "it gets the key" 127.0.0.1 "$(jq -r .ip "$t/kept.json")"
check "its other keys stay" 'true false' "$(jq -r '"\(.builder.gc.enabled) \(.experimental)"' "$t/kept.json")"
check "a second run changes nothing" unchanged "$("$script" merge "$t/kept.json")"

echo '{"ip": "0.0.0.0"}' > "$t/open.json"
"$script" merge "$t/open.json" >/dev/null
check "an explicit 0.0.0.0 is replaced" 127.0.0.1 "$(jq -r .ip "$t/open.json")"

echo 'not json' > "$t/broken.json"
"$script" merge "$t/broken.json" >/dev/null 2>&1 && rc=0 || rc=$?
check "a file that is not JSON fails" yes "$([ "$rc" -ne 0 ] && echo yes || echo no)"
check "and is left as it was" 'not json' "$(cat "$t/broken.json")"

exit "$fails"
