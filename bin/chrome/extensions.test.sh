#!/usr/bin/env bash
# Self-check for ./extensions.sh, against a throwaway folder and list.
# What it would get wrong silently: a comment line taken for an id, a file
# Chrome cannot parse, or a typo that writes half the list before failing.
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/extensions.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

check() {  # check <behaviour> <expected> <actual>
	if [ "$2" = "$3" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1"; echo "  expected: $2"; echo "  actual:   $3"; fails=$((fails + 1))
	fi
}

export CHROME_EXTERNAL_EXTENSIONS="$tmp/out"
keepa=neebplgakaahbhdphmkckjjcegoiijjo
onepassword=aeblfdkhhhdcdjpifhhbdiojplfjncoa
store=https://chromewebstore.google.com/detail
# The second URL keeps the store's slug, the way the address bar shows it.
printf '# a comment\n\n%s/%s  Keepa\n%s/1password/%s  1Password\n' \
	"$store" "$keepa" "$store" "$onepassword" >"$tmp/list"

describe_expected_use() {
	CHROME_EXTENSIONS_LIST="$tmp/list" "$script" >/dev/null
	check "one file per URL, short or slugged, comments and blanks skipped" \
		"$onepassword.json $keepa.json" "$(cd "$tmp/out" && echo *)"
	check "the file points Chrome at the Web Store" 'https://clients2.google.com/service/update2/crx' \
		"$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["external_update_url"])' "$tmp/out/$keepa.json")"
	before=$(cat "$tmp/out/$keepa.json")
	CHROME_EXTENSIONS_LIST="$tmp/list" "$script" >/dev/null
	check "idempotent" "$before" "$(cat "$tmp/out/$keepa.json")"
	check "the repo's own list is valid" '0' \
		"$(CHROME_EXTERNAL_EXTENSIONS="$tmp/repo" "$script" >/dev/null 2>&1; echo $?)"
}

describe_bad_input() {
	rm -rf "$tmp/out"
	refuses() {  # refuses <behaviour> <bad line>
		printf '%s/%s  Keepa\n%s  bad\n' "$store" "$keepa" "$2" >"$tmp/bad"
		set +e
		out=$(CHROME_EXTENSIONS_LIST="$tmp/bad" "$script" 2>&1); status=$?
		set -e
		check "$1 refuses" '1' "$status"
		check "  and names the line" '1' "$(grep -c 'not a Chrome Web Store URL' <<<"$out")"
		check "  before writing any of the list" 'no' "$([ -e "$tmp/out" ] && echo yes || echo no)"
	}
	refuses "a bare id, the old format" "$keepa"
	refuses "a store URL with no id" "$store/x"
	refuses "an id on another site" "https://example.com/detail/$keepa"
}

describe_expected_use
describe_bad_input

[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
