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
# find answers for every app except the one named in $tmp/quit.
printf '#!/bin/sh\ncase "$1" in front) echo ASN ;; find) grep -qx "${2#bundleid=}" "%s/quit" 2>/dev/null || echo ASN ;; *) echo "bundleID=\\"$(cat "%s/front")\\"" ;; esac\n' "$tmp" "$tmp" >"$tmp/bin/lsappinfo"
printf '#!/bin/sh\necho "$2" >"%s/activated"\n' "$tmp" >"$tmp/bin/open"
printf '#!/bin/sh\necho Darwin\n' >"$tmp/bin/uname"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" TMPDIR="$tmp"
hook() { # hook save|restore <tool call id>, with the JSON a hook gets on stdin
	echo "{\"session_id\":\"s\",\"tool_use_id\":\"$2\",\"tool_name\":\"mcp__x\"}" | bash "$script" focus "$1"
}
focus() { # focus <app in front at save> <app in front at restore>
	rm -f "$tmp/activated"
	echo "$1" >"$tmp/front"; hook save call1
	echo "$2" >"$tmp/front"; hook restore call1
	cat "$tmp/activated" 2>/dev/null || true
}
check "the instance took the focus, it goes back" com.mitchellh.ghostty "$(focus com.mitchellh.ghostty com.google.Chrome.canary)"
check "the focus never moved, nothing happens" "" "$(focus com.mitchellh.ghostty com.mitchellh.ghostty)"
check "I was watching the instance, it stays" "" "$(focus com.google.Chrome.canary com.google.Chrome.canary)"
check "I moved elsewhere meanwhile, nothing happens" "" "$(focus com.mitchellh.ghostty com.apple.Safari)"

rm -f "$tmp/activated"
echo com.mitchellh.ghostty >"$tmp/front"; hook save first
echo com.google.Chrome.canary >"$tmp/front"; hook save second
hook restore second; hook restore first
check "a parallel call does not erase the first one's app" com.mitchellh.ghostty "$(cat "$tmp/activated" 2>/dev/null)"

rm -f "$tmp/activated"
echo com.mitchellh.ghostty >"$tmp/front"; hook save call2
echo com.mitchellh.ghostty >"$tmp/quit"
echo com.google.Chrome.canary >"$tmp/front"; hook restore call2
rm "$tmp/quit"
check "an app I quit meanwhile is not relaunched" "" "$(cat "$tmp/activated" 2>/dev/null)"
check "restore leaves no file behind" "" "$(ls "$tmp/ai-e2e-focus")"

echo '{}' | bash "$script" focus save && status=0 || status=$?
check "no call id, no error" "0" "$status"

echo '{"tool_use_id":"x"}' | bash "$script" focus nonsense 2>/dev/null && status=0 || status=$?
check "an unknown focus command fails" "2" "$status"

[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
