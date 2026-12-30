#!/usr/bin/env bash
# What notify.sh would get wrong silently: a new finding nobody hears about, an
# old one repeated daily, or a check that failed taken for a clean one. The
# real check.sh runs, over a fake brew; osascript and open only record.
set -euo pipefail
notify=$(cd "$(dirname "$0")" && pwd)/notify.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0
mkdir -p "$tmp/bin"

cat >"$tmp/bin/brew" <<EOF
#!/usr/bin/env bash
if [ "\${2:-}" = --help ]; then exit 0; fi
if [ "\$1" = outdated ]; then cat "$tmp/outdated"; exit 0; fi
cat "$tmp/answer"
EOF
cat >"$tmp/bin/osascript" <<EOF
#!/usr/bin/env bash
[ ! -e "$tmp/mute" ] || exit 1
echo "\$*" >>"$tmp/calls"
EOF
cat >"$tmp/bin/open" <<EOF
#!/usr/bin/env bash
echo "open \$*" >>"$tmp/calls"
EOF
cat >"$tmp/bin/osacompile" <<'EOF'
#!/usr/bin/env bash
mkdir -p "$2/Contents/Resources"
EOF
printf '#!/bin/sh\n' | tee "$tmp/bin/plutil" >"$tmp/bin/codesign"
chmod +x "$tmp/bin/"*
# HOME stays: jq may be a mise shim, which needs its config.
ln -s "$(command -v jq)" "$tmp/bin/jq"

# run <answer> [formula with an upgrade]; sets calls and code
run() {
	printf '%s' "$1" >"$tmp/answer"
	if [ -n "${2:-}" ]; then
		echo "{\"formulae\": [{\"name\": \"$2\", \"current_version\": \"9.0\"}]}" >"$tmp/outdated"
	else
		echo '{"formulae": []}' >"$tmp/outdated"
	fi
	: >"$tmp/calls"
	code=0
	env -u SEVERITY XDG_STATE_HOME="$tmp/state" AUDIT_ICON="$tmp/icon" PATH="$tmp/bin:/usr/bin:/bin" "$notify" >"$tmp/out" 2>&1 || code=$?
	calls=$(cat "$tmp/calls")
}
check() { # behaviour, exit code wanted, text wanted in the calls ('' = no calls)
	if [ "$code" = "$2" ] && { [ -n "$3" ] || [ -z "$calls" ]; } && [[ "$calls" == *"$3"* ]]; then
		echo "ok   $1"
	else
		echo "FAIL $1: exit $code, calls: $calls, output: $(cat "$tmp/out")"
		failures=1
	fi
}
refute() { # behaviour, text that must not be in the calls
	if [[ "$calls" != *"$2"* ]]; then echo "ok   $1"; else echo "FAIL $1: $calls"; failures=1; fi
}
finding() { # formula, id
	echo "{\"formula\": \"$1\", \"version\": \"1.0\", \"vulnerabilities\": [{\"id\": \"$2\", \"severity\": \"HIGH\"}]}"
}
answer() { local IFS=,; echo "{\"findings\": [$*], \"skipped_formulae\": []}"; }

foo=$(finding libfoo CVE-0000-0001)
bar=$(finding libbar CVE-0000-0002)

run "$(answer)"
check "a clean answer says nothing" 0 ""
run "$(answer "$foo")"
check "a new finding with no fix is notified" 0 "libfoo. No upgrade yet."
refute "and the app stays closed" "open "
run "$(answer "$foo")"
check "the same finding is not repeated" 0 ""
run "$(answer "$foo")" libfoo
check "an upgrade turning up for a known finding opens the app in the background" 0 "open -g -a Homebrew"
run "$(answer "$foo")" libfoo
check "and that is not repeated either" 0 ""
run "$(answer "$foo" "$bar")" libfoo
check "only the new one is named" 0 "vulnerabilities: 1 libbar. No upgrade yet."
refute "an old upgrade does not open the app again" "open "
run "$(answer "$foo" "$(finding libfoo CVE-0000-0003)" "$bar")"
check "a second vulnerability in a known formula is new" 0 "vulnerabilities: 1 libfoo."

run 'not json'
check "a check that failed is notified" 1 "could not run"
run 'not json'
check "once, not daily" 1 ""
run "$(answer "$foo" "$(finding libfoo CVE-0000-0003)" "$bar")"
check "a failed check does not forget what was reported" 0 ""
run 'not json'
check "a failure after it worked again is notified again" 1 "could not run"

run "$(answer)"
touch "$tmp/mute"
run "$(answer "$foo")"
check "a notification that did not go out fails the run" 1 ""
rm "$tmp/mute"
run "$(answer "$foo")"
check "and is tried again next time" 0 "libfoo"

# From here on Homebrew's icon exists, so the app that carries it gets built.
touch "$tmp/icon"
run "$(answer "$foo" "$bar")"
check "the run that builds the app notifies through it" 0 "AUDIT_TEXT=libbar. No upgrade yet. $tmp/state/audit-notify/Homebrew audit.app"
check "and plainly too, macOS drops the app's own until it is allowed" 0 "display notification"
run "$(answer "$foo" "$bar" "$(finding libbaz CVE-0000-0004)")"
check "later runs use the app" 0 "AUDIT_TEXT=libbaz."
refute "and only the app" "display notification"
exit "$failures"
