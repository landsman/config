#!/usr/bin/env bash
# Self-check for ./ai-e2e.sh device-id against a throwaway data directory,
# and for focus save|restore against stubbed lsappinfo, open and uname.
# `start` is not exercised: it would open a browser.
# shellcheck disable=SC2016 # the focus stubs expand their own variables, when run
set -eu

script="$(cd "$(dirname "$0")" && pwd)/ai-e2e.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
export HOME="$tmp"

check() { # check <name> <expected output> <actual output>
	if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "  got: $3"; fails=$((fails + 1)); fi
}

check "no data directory, no id" "" "$(bash "$script" device-id)"

ext="$tmp/.chrome-ai-e2e/Default/Local Extension Settings/fcoeoabgfenejglbffodgkkbkcdhcgfn"
mkdir -p "$ext"
old=11111111-2222-3333-4444-555555555555
new=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
# LevelDB keeps every write, so the file holds the old value before the new one.
printf '\x01\x02bridgeDeviceId\x00"%s"\x03 other bytes \x04bridgeDeviceId\x00"%s"\x05' "$old" "$new" > "$ext/000003.log"
check "the newest id wins" "$new" "$(bash "$script" device-id)"

bash "$script" nonsense 2>/dev/null && status=0 || status=$?
check "an unknown command fails" "2" "$status"

# The app in front is whatever $tmp/front says; open records what it activates.
mkdir "$tmp/bin"
printf '#!/bin/sh\n[ "$1" = front ] && echo ASN || echo "bundleID=\\"$(cat "%s/front")\\""\n' "$tmp" >"$tmp/bin/lsappinfo"
printf '#!/bin/sh\necho "$2" >"%s/activated"\n' "$tmp" >"$tmp/bin/open"
printf '#!/bin/sh\necho Darwin\n' >"$tmp/bin/uname"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" TMPDIR="$tmp"
focus() { # focus <app in front at save> <app in front at restore>
	rm -f "$tmp/activated"
	echo "$1" >"$tmp/front"; bash "$script" focus save
	echo "$2" >"$tmp/front"; bash "$script" focus restore
	cat "$tmp/activated" 2>/dev/null || true
}
check "the instance took the focus, it goes back" com.mitchellh.ghostty "$(focus com.mitchellh.ghostty com.google.Chrome.canary)"
check "the focus never moved, nothing happens" "" "$(focus com.mitchellh.ghostty com.mitchellh.ghostty)"
check "I was watching the instance, it stays" "" "$(focus com.google.Chrome.canary com.google.Chrome.canary)"
check "I moved elsewhere meanwhile, nothing happens" "" "$(focus com.mitchellh.ghostty com.apple.Safari)"

bash "$script" focus nonsense 2>/dev/null && status=0 || status=$?
check "an unknown focus command fails" "2" "$status"

[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
