#!/usr/bin/env bash
# Self-contained: the Markdown a file becomes, and the argument checks that run
# before any token is read or any request is sent.
set -euo pipefail
sut="$(cd "$(dirname "$0")" && pwd)/attach.sh"
fails=0

same() {
	if [ "$1" = "$2" ]; then echo "ok   $3"; else echo "FAIL $3: got '$1'" >&2; fails=$((fails + 1)); fi
}

refused() {
	local what=$1
	shift
	if env FORGEJO_TOKEN_REF=op://none bash "$sut" "$@" 2>/dev/null; then
		echo "FAIL $what" >&2
		fails=$((fails + 1))
	else
		echo "ok   $what"
	fi
}

same "$(bash "$sut" markdown shot.png https://x/a)" '![shot.png](https://x/a)' "a screenshot shows inline"
same "$(bash "$sut" markdown SHOT.JPEG https://x/a)" '![SHOT.JPEG](https://x/a)' "the extension is matched in any case"
same "$(bash "$sut" markdown flow.webm https://x/a)" '[flow.webm](https://x/a)' "a recording is a link"

# No token is asked for when the arguments are wrong: `op` would prompt for nothing.
refused "no files is refused before the token" o/r 1
refused "a missing file is refused before the token" o/r 1 /nonexistent.png

if [ "$fails" -eq 0 ]; then echo "attach.sh: all cases pass"; else echo "attach.sh: $fails failing" >&2; exit 1; fi
