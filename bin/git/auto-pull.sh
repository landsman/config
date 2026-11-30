#!/usr/bin/env bash
# Keeps a checkout on what its remote has: fetch, then hard-reset onto the
# upstream. Run every 5 minutes by launchd on macOS and a systemd user timer on
# Linux; `make auto-pull` turns it on.
#
# A change to a tracked file is thrown away, because that is the point: the
# remote is the truth. Untracked files stay. Skipped, because a reset would
# lose what git cannot give back:
#   - a branch other than the remote's default, which someone is working on;
#   - commits the upstream does not have;
#   - a merge, rebase, cherry-pick or revert half done.
#
# The repos are bin/git/auto-pull.conf, one path per line, plus
# ~/.config/auto-pull.conf for a repo that may not be named in this one.
#
# usage: auto-pull.sh             every repo in both lists
#        auto-pull.sh <repo>...   those repos only
set -euo pipefail

# Never wait for a passphrase or a password: unattended, a prompt is a hang.
export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes"

pull() { # repo
	local repo=$1 branch default upstream before
	cd "$repo" 2>/dev/null || { echo "$repo: no such folder"; return 1; }
	branch=$(git symbolic-ref -q --short HEAD) || { echo "$repo: detached HEAD, skipped"; return 0; }
	# origin/HEAD is set by clone; a repo created by `git init` falls back to main.
	default=$(git symbolic-ref -q --short refs/remotes/origin/HEAD) || default=origin/main
	[ "origin/$branch" = "$default" ] || { echo "$repo: on $branch, not ${default#origin/}, skipped"; return 0; }
	for state in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD; do
		[ ! -e "$(git rev-parse --git-path "$state")" ] || { echo "$repo: ${state} in progress, skipped"; return 0; }
	done
	git fetch -q origin || { echo "$repo: fetch failed"; return 1; }
	upstream=$(git rev-parse "$default")
	[ "$(git rev-list --count "$upstream..HEAD")" = 0 ] || { echo "$repo: unpushed commits on $branch, skipped"; return 0; }
	before=$(git rev-parse HEAD)
	[ -z "$(git status --porcelain --untracked-files=no)" ] || echo "$repo: discarding changes to $(git diff HEAD --name-only | paste -sd ' ' -)"
	git reset -q --hard "$upstream"
	[ "$before" = "$upstream" ] || echo "$repo: ${before:0:7}..${upstream:0:7}"
}

repos() { # every path in both lists, ~ expanded, comments and blank lines dropped
	# ponytail: no mapfile and no arrays, launchd runs macOS's bash 3.2.
	cat "$(cd "$(dirname "$0")" && pwd)/auto-pull.conf" "$HOME/.config/auto-pull.conf" 2>/dev/null |
		sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' |
		while IFS= read -r line; do echo "${line/#\~/$HOME}"; done
}

rc=0
if [ $# -gt 0 ]; then
	for repo in "$@"; do (pull "$repo") || rc=1; done
else
	while IFS= read -r repo; do (pull "$repo") || rc=1; done < <(repos)
fi
exit $rc
