#!/usr/bin/env bash
# Self-contained: a bare origin, a clone per case, then auto-pull.sh over them.
# What it would get wrong silently: resetting away work git cannot give back
# (unpushed commits, a feature branch, a half-done rebase), or keeping an
# untracked file it was never meant to touch.
set -euo pipefail
pull="$(cd "$(dirname "$0")" && pwd)/auto-pull.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 HOME="$t"
g() { git -c user.name=t -c user.email=t@t "$@"; }

g init -q --bare -b main "$t/origin.git"
g clone -q "$t/origin.git" "$t/seed" 2>/dev/null
echo one >"$t/seed/file" && g -C "$t/seed" add file && g -C "$t/seed" commit -qm one && g -C "$t/seed" push -q origin main
for name in dirty unpushed feature rebasing listed; do g clone -q "$t/origin.git" "$t/$name"; done
echo two >"$t/seed/file" && g -C "$t/seed" commit -qam two && g -C "$t/seed" push -q origin main

echo local >"$t/dirty/file" && echo keep >"$t/dirty/untracked"
g -C "$t/unpushed" commit -q --allow-empty -m wip
g -C "$t/feature" switch -qc feature && echo local >"$t/feature/file"
touch "$t/rebasing/.git/MERGE_HEAD"
printf '# a comment\n\n~/listed  # trailing\n' >"$t/.config.list" && mkdir -p "$t/.config" && mv "$t/.config.list" "$t/.config/auto-pull.conf"

fail=0
check() { # behaviour, then a command that is true when it holds
	local behaviour=$1 && shift
	if "$@"; then echo "ok   $behaviour"; else echo "FAIL $behaviour"; fail=1; fi
}
content() { [ "$(cat "$t/$1/file")" = "$2" ]; }

out=$(bash "$pull" "$t/dirty" "$t/unpushed" "$t/feature" "$t/rebasing" "$t/missing" 2>&1) && rc=0 || rc=$?
check "a local change is reset onto the remote" content dirty two
check "an untracked file is kept" test -f "$t/dirty/untracked"
check "the discarded file is named" grep -q "discarding changes to file" <<<"$out"
check "unpushed commits are kept" grep -q "unpushed commits on main, skipped" <<<"$out"
check "a feature branch is left alone" content feature local
check "a merge in progress is left alone" content rebasing one
check "a missing folder fails the run" test "$rc" = 1

bash "$pull" >/dev/null 2>&1 || true
check "a repo in ~/.config/auto-pull.conf is pulled" content listed two

exit $fail
