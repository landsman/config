#!/usr/bin/env bash
# Self-contained: a bare origin, a clone per case, then auto-pull.sh over them.
# What it would get wrong silently: resetting away work a stash cannot give
# back (unpushed commits, a feature branch, a half-done rebase, an untracked
# file the upstream starts to track), losing a change it resets, or reporting
# a failed reset as a pull.
#
# Run with /bin/bash, which on macOS is the 3.2 that launchd runs it with.
set -euo pipefail
pull="$(cd "$(dirname "$0")" && pwd)/auto-pull.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 HOME="$t"
g() { git -c user.name=t -c user.email=t@t "$@"; }
run() { /bin/bash "$pull" "$@" 2>&1; }

g init -q --bare -b main "$t/origin.git"
g clone -q "$t/origin.git" "$t/seed" 2>/dev/null
echo one >"$t/seed/file" && g -C "$t/seed" add file && g -C "$t/seed" commit -qm one && g -C "$t/seed" push -q origin main
for name in dirty staged unpushed feature merging rebasing shadowed locked listed nomain; do
	g clone -q "$t/origin.git" "$t/$name"
done
echo two >"$t/seed/file" && echo shared >"$t/seed/added" && g -C "$t/seed" add added && g -C "$t/seed" commit -qam two && g -C "$t/seed" push -q origin main

echo local >"$t/dirty/file" && echo keep >"$t/dirty/untracked"
echo mine >"$t/staged/new" && g -C "$t/staged" add new
g -C "$t/unpushed" commit -q --allow-empty -m wip
g -C "$t/feature" switch -qc feature && echo local >"$t/feature/file"
touch "$t/merging/.git/MERGE_HEAD"
mkdir "$t/rebasing/.git/rebase-merge"
echo mine >"$t/shadowed/added"
touch "$t/locked/.git/index.lock"
# A remote whose only branch is master, under a local main that git init made.
g clone -q --bare "$t/origin.git" "$t/master.git" && g -C "$t/master.git" branch -qm main master
g -C "$t/nomain" remote set-url origin "$t/master.git" && g -C "$t/nomain" update-ref -d refs/remotes/origin/main && g -C "$t/nomain" remote set-head origin -d
mkdir "$t/.config" && printf '# a comment\n\n  ~/listed  # trailing\n' >"$t/.config/auto-pull.conf"

fail=0
check() { # behaviour, then a command that is true when it holds
	local behaviour=$1 && shift
	if "$@"; then echo "ok   $behaviour"; else echo "FAIL $behaviour"; fail=1; fi
}
content() { [ "$(cat "$t/$1/$2")" = "$3" ]; }
said() { grep -q "$1" <<<"$out"; }

out=$(run "$t/dirty" "$t/staged" "$t/unpushed" "$t/feature" "$t/merging" "$t/rebasing" "$t/shadowed") && rc=0 || rc=$?
check "a local change is reset onto the remote" content dirty file two
check "the reset change is kept in the stash" test "$(g -C "$t/dirty" show 'stash@{0}:file')" = local
check "an untracked file is kept" test -f "$t/dirty/untracked"
check "a staged new file is kept in the stash" test "$(g -C "$t/staged" show 'stash@{0}:new')" = mine
check "unpushed commits are kept" said "unpushed commits on main, skipped"
check "a feature branch is left alone" content feature file local
check "a merge in progress is left alone" content merging file one
check "a rebase in progress is left alone" content rebasing file one
check "an untracked file the upstream adds is not overwritten" content shadowed added mine
check "skipping is not a failure" test "$rc" = 0

out=$(run "$t/locked") && rc=0 || rc=$?
check "a failed reset fails the run" test "$rc" = 1
check "a failed reset is not reported as a pull" said "reset failed"

out=$(run "$t/nomain") && rc=0 || rc=$?
check "a missing upstream is named, not taken for unpushed commits" said "no origin/main"

out=$(run "$t/missing") && rc=0 || rc=$?
check "a missing folder fails the run" test "$rc" = 1

run >/dev/null || true
check "a repo in ~/.config/auto-pull.conf is pulled" content listed file two

exit $fail
