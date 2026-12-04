#!/usr/bin/env bash
# Self-contained: a bare origin, a clone per case, then auto-pull.sh over them.
# What it would get wrong silently: losing a change or an untracked file it
# updates over (a rename onto it, an odd name, a file where a folder lands),
# moving a checkout someone is working in, or reporting a failure as a skip.
#
# Run with /bin/bash, which on macOS is the 3.2 that launchd runs it with.
set -euo pipefail
pull="$(cd "$(dirname "$0")" && pwd)/auto-pull.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 HOME="$t"
g() { git -c user.name=t -c user.email=t@t "$@"; }
run() { /bin/bash "$pull" "$@" 2>&1; }

cases="agent kept clashing staged unpushed feature shadowed renamed accented folder quiet locked listed nomain"
states="MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply"
g init -q --bare -b main "$t/origin.git"
g clone -q "$t/origin.git" "$t/seed" 2>/dev/null
echo one >"$t/seed/file" && echo old >"$t/seed/old" && echo other >"$t/seed/other"
g -C "$t/seed" add . && g -C "$t/seed" commit -qm one && g -C "$t/seed" push -q origin main
for name in $cases $states; do g clone -q "$t/origin.git" "$t/$name"; done
echo two >"$t/seed/file" && echo shared >"$t/seed/added" && echo acc >"$t/seed/nastavení.md"
mkdir "$t/seed/dir" && echo x >"$t/seed/dir/x" && g -C "$t/seed" mv old renamed
g -C "$t/seed" add . && g -C "$t/seed" commit -qam two && g -C "$t/seed" push -q origin main

echo local >"$t/kept/other" && echo keep >"$t/kept/untracked"
echo local >"$t/clashing/file"
echo mine >"$t/staged/new" && g -C "$t/staged" add new && echo local >"$t/staged/file"
g -C "$t/unpushed" commit -q --allow-empty -m wip
g -C "$t/feature" switch -qc feature && echo local >"$t/feature/file"
echo mine >"$t/shadowed/added"
echo mine >"$t/renamed/renamed"
echo mine >"$t/accented/nastavení.md"
echo mine >"$t/folder/dir"
touch "$t/locked/.git/index.lock" && echo local >"$t/locked/file"
for state in $states; do mkdir -p "$t/$state/.git" && touch "$t/$state/.git/$state"; done
# A remote whose only branch is master, under a local main that git init made.
g clone -q --bare "$t/origin.git" "$t/master.git" && g -C "$t/master.git" branch -qm main master
g -C "$t/nomain" remote set-url origin "$t/master.git" && g -C "$t/nomain" update-ref -d refs/remotes/origin/main && g -C "$t/nomain" remote set-head origin -d
mkdir "$t/.config" "$t/notgit" && printf '# a comment\n\n  ~/listed  # trailing' >"$t/.config/auto-pull.conf"

fail=0
check() { # behaviour, then a command that is true when it holds
	local behaviour=$1 && shift
	if "$@"; then echo "ok   $behaviour"; else echo "FAIL $behaviour"; fail=1; fi
}
content() { [ "$(cat "$t/$1/$2")" = "$3" ]; }
said() { grep -q "$1" <<<"$out"; }
saved() { [ "$(g -C "$t/$1" show "$(g -C "$t/$1" for-each-ref --format='%(refname)' refs/auto-pull):$2")" = "$3" ]; }
code() { # want, then the arguments to run
	local want=$1 && shift
	out=$(run "$@") && rc=0 || rc=$?
	[ "$rc" = "$want" ]
}

check "updating is a success" code 0 "$t/kept" "$t/clashing" "$t/staged"
check "a change the update does not touch stays in place" content kept other local
check "an untracked file stays" test -f "$t/kept/untracked"
check "a change in the way is updated over" content clashing file two
check "a change in the way is saved under refs/auto-pull" saved clashing file local
check "a staged new file is saved too" saved staged new mine

check "skipping is not a failure" code 0 "$t/unpushed" "$t/feature"
check "unpushed commits are kept" said "unpushed commits on main, skipped"
check "a feature branch is left alone" content feature file local
for state in $states; do
	run "$t/$state" >/dev/null || true
	check "a $state in progress is left alone" content "$state" file one
done

for name in shadowed renamed accented folder; do
	check "a blocked update fails the run: $name" code 1 "$t/$name"
done
check "an untracked file the upstream adds survives" content shadowed added mine
check "an untracked file the upstream renames onto survives" content renamed renamed mine
check "an untracked file with an accented name survives" content accented nastavení.md mine
check "an untracked file where the upstream adds a folder survives" content folder dir mine

run "$t/quiet" >/dev/null && echo local >"$t/quiet/file" && run "$t/quiet" >/dev/null
check "nothing is touched while the remote has not moved" content quiet file local

check "a locked index fails the run" code 1 "$t/locked"
check "a locked index is not reported as a pull" test -z "$(grep '\.\.' <<<"$out")"
check "the change in a locked repo stays in place" content locked file local

check "a missing upstream fails the run" code 1 "$t/nomain"
check "a missing upstream is named, not taken for unpushed commits" said "no origin/main"
check "a missing folder fails the run" code 1 "$t/missing"
check "a folder that is no repo fails the run" code 1 "$t/notgit"
check "a folder inside a repo fails the run" code 1 "$t/kept/dir"

# An ssh remote, with no SSH_AUTH_SOCK, as a systemd user service may start:
# the agent's socket is found, and a stub ssh records what it was handed.
mkdir -p "$t/stub" "$t/run/gcr"
perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local => $ARGV[0], Listen => 1) or die' "$t/run/gcr/ssh"
printf '#!/bin/sh\necho "${SSH_AUTH_SOCK:-}" >"$T/ssh.log"\nfor last; do :; done\nexec sh -c "$last"\n' >"$t/stub/ssh"
chmod +x "$t/stub/ssh"
g -C "$t/agent" remote set-url origin "host:$t/origin.git" && g -C "$t/agent" config core.sshCommand "$t/stub/ssh"
T=$t XDG_RUNTIME_DIR="$t/run" SSH_AUTH_SOCK='' run "$t/agent" >/dev/null || true
check "an ssh remote is fetched without SSH_AUTH_SOCK" content agent file two
check "through the desktop keyring's agent" grep -qx "$t/run/gcr/ssh" "$t/ssh.log"

# toggle, against a fake launchd: launchctl logs its calls, `print` answers
# whether the job is loaded from $t/loaded.
printf '#!/bin/sh\necho "${UNAME:-Darwin}"\n' >"$t/stub/uname"
printf '#!/bin/sh\necho "$*" >>"$T/launchctl.log"\n[ "$1" != print ] || [ -e "$T/loaded" ]\n' >"$t/stub/launchctl"
printf '#!/bin/sh\necho "$*" >>"$T/systemctl.log"\ncase "$*" in *is-active*) [ -e "$T/loaded" ] ;; esac\n' >"$t/stub/systemctl"
chmod +x "$t/stub/uname" "$t/stub/launchctl" "$t/stub/systemctl"
# The job runs ~/projects/landsman/config, so toggle runs from there too.
mkdir -p "$t/projects/landsman" && ln -s "$(cd "$(dirname "$pull")/../.." && pwd)" "$t/projects/landsman/config"
toggle() { : >"$t/launchctl.log" && : >"$t/systemctl.log" && PATH="$t/stub:$PATH" T=$t /bin/bash "${2:-$t/projects/landsman/config/bin/git/auto-pull.sh}" toggle <<<"$1" 2>&1; }
link="$t/Library/LaunchAgents/local.auto-pull.plist"
out=$(toggle n)
check "toggle says it is off" said "auto-pull is off"
check "toggle changes nothing without a yes" test ! -e "$link" -a -z "$(grep -v ^print "$t/launchctl.log")"
out=$(toggle "")
check "an empty answer changes nothing" test ! -e "$link"
out=$(toggle y "$pull") || true
check "a copy other than ~/projects/landsman/config refuses to turn it on" test ! -e "$link" -a -n "$(grep 'turn it on from there' <<<"$out")"
out=$(toggle y)
check "a yes turns it on" test -L "$link" -a -n "$(grep ^bootstrap "$t/launchctl.log")"
touch "$t/loaded" && out=$(toggle y)
check "toggle says it is on" said "auto-pull is on"
check "a yes turns it off" test ! -e "$link" -a -z "$(grep ^bootstrap "$t/launchctl.log")"
# The same against a fake systemd, as on Kubuntu and Omarchy.
rm "$t/loaded" && out=$(UNAME=Linux toggle y)
check "on Linux a yes links the units in" grep -q "^--user link .*auto-pull.service .*auto-pull.timer" "$t/systemctl.log"
check "and starts the timer" grep -qx -- "--user enable --now auto-pull.timer" "$t/systemctl.log"
touch "$t/loaded" && out=$(UNAME=Linux toggle y)
check "on Linux toggle says it is on" said "auto-pull is on"
check "and a yes stops the timer" grep -qx -- "--user disable --now auto-pull.timer" "$t/systemctl.log"

run >/dev/null || true
check "the last line of ~/.config/auto-pull.conf is pulled without a newline" content listed file two

exit $fail
