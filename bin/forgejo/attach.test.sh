#!/usr/bin/env bash
# Self-contained, with `curl` and `op` stubbed on PATH. What it guards is what
# would go wrong silently: the token sent somewhere else or shown in argv, a
# bad argument asking 1Password for nothing, a filename curl reads as syntax,
# and a missing URL posted as `![](null)` with success reported.
set -euo pipefail
sut="$(cd "$(dirname "$0")" && pwd)/attach.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0

mkdir "$t/bin"
cat >"$t/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_DIR/argv"
default_asset='{"browser_download_url":"https://x/a"}'
previous=
for argument in "$@"; do
	if [ "$previous" = -H ] && [[ $argument == @* ]]; then cat "${argument#@}" >>"$STUB_DIR/headers"; fi
	previous=$argument
done
case "$*" in
	*"${STUB_FAIL_ON:-never}"*) echo '{"message":"type not allowed"}'; exit 22 ;;
	*/assets*) printf '%s' "${STUB_ASSET:-$default_asset}" ;;
	*) cat >"$STUB_DIR/comment"; echo '{"html_url":"https://x/c"}' ;;
esac
STUB
cat >"$t/bin/op" <<'STUB'
#!/bin/sh
touch "$STUB_DIR/op-called"
echo SECRET
STUB
chmod +x "$t/bin/curl" "$t/bin/op"
touch "$t/shot.png" "$t/a;b.png" "$t/second.png"

same() {
	if [ "$1" = "$2" ]; then echo "ok   $3"; else echo "FAIL $3: got '$1'" >&2; fails=$((fails + 1)); fi
}

# Runs the script against the stubs in a fresh state; leaves $rc and $t/err.
run() {
	rm -f "$t/argv" "$t/headers" "$t/comment" "$t/op-called"
	rc=0
	env PATH="$t/bin:$PATH" STUB_DIR="$t" FORGEJO_TOKEN= "$@" >"$t/out" 2>"$t/err" || rc=$?
}

refused() {
	local what=$1 message=$2
	shift 2
	run bash "$sut" "$@"
	if [ "$rc" -eq 2 ] && grep -qF -- "$message" "$t/err" && [ ! -e "$t/op-called" ]; then
		echo "ok   $what"
	else
		echo "FAIL $what: exit $rc, $(cat "$t/err")" >&2
		fails=$((fails + 1))
	fi
}

same "$(bash "$sut" markdown shot.png https://x/a)" '![shot.png](https://x/a)' "a screenshot shows inline"
same "$(bash "$sut" markdown SHOT.JPEG https://x/a)" '![SHOT.JPEG](https://x/a)' "the extension is matched in any case"
same "$(bash "$sut" markdown flow.webm https://x/a)" '[flow.webm](https://x/a)' "a recording is a link"
same "$(bash "$sut" markdown 'x](http://evil).png' https://x/a)" '![x\](http://evil).png](https://x/a)' "a bracket in the name cannot close the label"

refused "no files is refused before the token" "no files" o/r 1
refused "a missing file is refused before the token" "no such file" o/r 1 /nonexistent.png
refused "-m after the files says where it goes" "-m goes before" o/r 1 "$t/shot.png" -m x
refused "a repo with .. is refused" "not an <owner>/<repo>" o/r/../../x 1 "$t/shot.png"
refused "a number with a path is refused" "not an issue number" o/r 1/../../y "$t/shot.png"
run env FORGEJO_URL=http://evil bash "$sut" o/r 1 "$t/shot.png"
same "$rc $(grep -c 'must be https' "$t/err") $([ -e "$t/argv" ] && echo sent || echo unsent)" "2 1 unsent" "a plain http host never gets the token"

run bash "$sut" o/r 7 -m hello "$t/shot.png" "$t/a;b.png"
same "$rc $(cat "$t/out")" "0 https://x/c" "a good run prints the comment URL"
same "$(grep -c SECRET "$t/argv")" 0 "the token is never in curl's argv"
same "$(sort -u "$t/headers")" "Authorization: token SECRET" "the token goes in the header"
same "$(grep -c 'https://git.insuit.cz/api/v1/repos/o/r/issues/7/assets' "$t/argv")" 2 "both files go to the issue's assets"
same "$(grep -cF "attachment=@\"$t/a;b.png\"" "$t/argv")" 1 "a semicolon in a filename stays in the quoted path"
same "$(jq -r .body "$t/comment")" $'hello\n\n![shot.png](https://x/a)\n![a;b.png](https://x/a)' "the comment holds the text and both pictures"

run env STUB_ASSET='{}' bash "$sut" o/r 7 "$t/shot.png"
same "$rc $([ -e "$t/comment" ] && echo posted || echo none)" "1 none" "a missing download URL fails, nothing posted"
same "$(grep -c "upload failed: $t/shot.png" "$t/err")" 1 "the failed file is named"

run env STUB_FAIL_ON=second.png bash "$sut" o/r 7 "$t/shot.png" "$t/second.png"
same "$(grep -c 'type not allowed' "$t/err")" 1 "a failed upload shows Forgejo's reason"
same "$(grep -A1 'already attached' "$t/err" | tail -1)" "  https://x/a" "a failed upload lists what is already attached"

if [ "$fails" -eq 0 ]; then echo "attach.sh: all cases pass"; else echo "attach.sh: $fails failing" >&2; exit 1; fi
