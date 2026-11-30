#!/usr/bin/env bash
# Keeps a checkout on what its remote has: fetch, then hard-reset onto the
# upstream. Run every 5 minutes by launchd on macOS and a systemd user timer on
# Linux.
#
# A change to a tracked file is reset, because the remote is the truth, but
# first it is kept as a stash entry, `git stash list` names it auto-pull.
# Untracked files stay. Skipped, because a reset would lose what a stash cannot
# give back:
#   - a branch other than the remote's default, which someone is working on;
#   - commits the upstream does not have;
#   - a merge, rebase, cherry-pick or revert half done;
#   - an untracked or ignored file the upstream now tracks, which the reset
#     would overwrite.
#
# The repos are bin/git/auto-pull.conf, one path per line, plus
# ~/.config/auto-pull.conf for a repo that may not be named in this one.
#
# usage: auto-pull.sh             pull every repo in both lists
#        auto-pull.sh <repo>...   pull those repos only
#        auto-pull.sh on          run it every 5 minutes, again after a reboot
#        auto-pull.sh off         stop that, also after a reboot
set -euo pipefail

# Never wait: a prompt or a stalled connection unattended is a job that never
# runs again, since neither launchd nor systemd starts a second copy.
export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60
ssh_options="-o BatchMode=yes -o ConnectTimeout=30 -o ServerAliveInterval=15 -o ServerAliveCountMax=2"

pull() { # repo
	# Every git call checks its own result: pull runs on the left of `||`,
	# where bash ignores set -e.
	local repo=$1 branch default upstream before stash ssh
	cd "$repo" 2>/dev/null || { echo "$repo: no such folder"; return 1; }
	branch=$(git symbolic-ref -q --short HEAD) || { echo "$repo: detached HEAD, skipped"; return 0; }
	# origin/HEAD is set by clone; a repo created by `git init` falls back to main.
	default=$(git symbolic-ref -q --short refs/remotes/origin/HEAD) || default=origin/main
	[ "origin/$branch" = "$default" ] || { echo "$repo: on $branch, not ${default#origin/}, skipped"; return 0; }
	for state in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD; do
		[ ! -e "$(git rev-parse --git-path "$state")" ] || { echo "$repo: ${state} in progress, skipped"; return 0; }
	done
	# The repo's own ssh command, a deploy key say, with our options added.
	ssh=$(git config core.sshCommand) || ssh=ssh
	GIT_SSH_COMMAND="$ssh $ssh_options" git fetch -q origin || { echo "$repo: fetch failed"; return 1; }
	upstream=$(git rev-parse -q --verify "$default^{commit}") || { echo "$repo: no $default, skipped"; return 1; }
	[ "$(git rev-list --count "$upstream..HEAD")" = 0 ] || { echo "$repo: unpushed commits on $branch, skipped"; return 0; }
	before=$(git rev-parse HEAD)
	# A file the upstream adds that is already on disk is untracked or ignored here.
	overwritten=$(git diff --name-only --diff-filter=A HEAD "$upstream" | while IFS= read -r file; do
		if [ -e "$file" ] || [ -L "$file" ]; then echo "$file"; fi
	done)
	[ -z "$overwritten" ] || { echo "$repo: upstream adds $(echo "$overwritten" | paste -sd ' ' -), already on disk here, skipped"; return 0; }
	# stash create keeps the index and the work tree, a staged new file included.
	stash=$(git stash create) || { echo "$repo: stash failed"; return 1; }
	if [ -n "$stash" ]; then
		git stash store -m "auto-pull $(date '+%F %T')" "$stash" || { echo "$repo: stash failed"; return 1; }
		echo "$repo: reset $(git diff --name-only HEAD "$stash" | paste -sd ' ' -), kept as $(git rev-parse --short "$stash") in git stash list"
	fi
	git reset -q --hard "$upstream" || { echo "$repo: reset failed"; return 1; }
	[ "$before" = "$upstream" ] || echo "$repo: ${before:0:7}..${upstream:0:7}"
}

repos() { # every path in both lists, ~ expanded, comments and blank lines dropped
	# ponytail: no mapfile and no arrays, launchd runs macOS's bash 3.2.
	cat "$(cd "$(dirname "$0")" && pwd)/auto-pull.conf" "$HOME/.config/auto-pull.conf" 2>/dev/null |
		sed -e 's/^[[:space:]]*//' -e 's/^#.*//' -e 's/[[:space:]]#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' |
		while IFS= read -r line; do echo "${line/#\~/$HOME}"; done
}

schedule() { # on | off
	# disable/enable is what survives a login: launchd loads every stowed plist
	# again at login unless the job is marked disabled.
	local plist="$HOME/Library/LaunchAgents/local.auto-pull.plist" job="gui/$(id -u)/local.auto-pull"
	if [ "$(uname -s)" = Darwin ]; then
		[ -e "$plist" ] || { echo "no $plist - run: make stow"; return 1; }
		launchctl bootout "$job" 2>/dev/null || true
		if [ "$1" = off ]; then launchctl disable "$job"; return 0; fi
		launchctl enable "$job"
		# ponytail: a bootstrap straight after a bootout fails with error 5
		# while the old job is still going away; one retry covers it.
		launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || { sleep 2 && launchctl bootstrap "gui/$(id -u)" "$plist"; }
		echo "log: ~/Library/Logs/auto-pull.log"
	else
		[ -e "$HOME/.config/systemd/user/auto-pull.timer" ] || { echo "no auto-pull.timer - run: make stow"; return 1; }
		if [ "$1" = off ]; then systemctl --user disable --now auto-pull.timer; return 0; fi
		systemctl --user daemon-reload && systemctl --user enable --now auto-pull.timer
		echo "log: journalctl --user -u auto-pull"
	fi
}

case "${1:-}" in
on | off) schedule "$1" ;;
*)
	rc=0
	if [ $# -gt 0 ]; then
		for repo in "$@"; do (pull "$repo") || rc=1; done
	else
		while IFS= read -r repo; do (pull "$repo") || rc=1; done < <(repos)
	fi
	exit $rc
	;;
esac
