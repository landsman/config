#!/usr/bin/env bash
# What attach-token.sh would get wrong silently: a token anyone on the machine
# can read, an empty file left by a refused unlock (which attach.ts would then
# send as the token), or a Touch ID prompt on a run where the token is already
# there.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/attach-token.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
rc=0
check() {
	local behaviour=$1
	shift
	if "$@"; then echo "ok   $behaviour"; else echo "FAIL $behaviour"; rc=1; fi
}
# GNU first: GNU stat takes -f too, for the filesystem, and answers something else.
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

mkdir -p "$t/bin"
cat >"$t/bin/op" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$OP_CALLS"
[ -n "${OP_FAILS:-}" ] && exit 1
echo "SECRET"
STUB
chmod +x "$t/bin/op"
run() { HOME="$t/home" PATH="$t/bin:$PATH" OP_CALLS="$t/calls" "$script" "$@"; }
token="$t/home/.config/forgejo-attach/token"

echo "== not there yet"
out=$(run install)
check "reads it from 1Password" grep -q 'read op://Private/Forgejo attachments token/credential' "$t/calls"
check "writes the token" [ "$(cat "$token")" = SECRET ]
check "only the owner can read it" [ "$(mode "$token")" = 600 ]
check "says where" grep -q added <<<"$out"

echo "== already there"
rm "$t/calls"
run install >/dev/null
check "asks 1Password nothing" [ ! -e "$t/calls" ]
check "leaves it as it was" [ "$(cat "$token")" = SECRET ]

echo "== 1Password refuses"
rm "$token"
out=$(OP_FAILS=1 run install)
status=$?
check "still exits 0, so make claude goes on" [ "$status" -eq 0 ]
check "leaves no file behind" [ -z "$(ls -A "$t/home/.config/forgejo-attach")" ]
check "says what to do" grep -q mcp-servers.md <<<"$out"

echo "== no subcommand"
run >/dev/null 2>&1
status=$?
check "refuses, exit 2" [ "$status" -eq 2 ]

[ $rc -eq 0 ] && echo && echo "all passed"
exit $rc
