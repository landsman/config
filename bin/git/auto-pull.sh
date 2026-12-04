#!/usr/bin/env bash
# Keeps a checkout on what its remote has. Run every 5 minutes by launchd on
# macOS and a systemd user timer on Linux, once `on` has linked the job in.
#
# When the remote moved, the checkout is fast-forwarded with local changes left
# in place. A change the update would overwrite is first saved as a stash
# commit under refs/auto-pull/ (`git for-each-ref refs/auto-pull`, then
# `git stash apply <ref>`, and `git update-ref -d <ref>` once it is not needed),
# never on the stash stack, which every worktree shares. When the remote did
# not move, nothing is touched.
#
# Git's own merge decides what an untracked file blocks, renames and odd names
# included; when it refuses, the saved changes go back and the run fails.
# Skipped, because the update would lose what git cannot give back:
#   - a branch other than the remote's default, which someone is working on;
#   - commits the upstream does not have;
#   - a merge, rebase, cherry-pick or revert half done.
#
# The repos are bin/git/auto-pull.conf, one path per line, plus
# ~/.config/auto-pull.conf for a repo that may not be named in this one.
#
# usage: auto-pull.sh             pull every repo in both lists
#        auto-pull.sh <repo>...   pull those repos only
#        auto-pull.sh toggle      say whether it runs, and offer to flip it
#        auto-pull.sh on          run it every 5 minutes, again after a reboot
#        auto-pull.sh off         stop that, also after a reboot
set -euo pipefail

# Never wait: a prompt or a stalled connection unattended is a job that never
# runs again, since neither launchd nor systemd starts a second copy.
export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60
ssh_options="-o BatchMode=yes -o ConnectTimeout=30 -o ServerAliveInterval=15 -o ServerAliveCountMax=2"
here=$(cd "$(dirname "$0")" && pwd)
# A systemd user service sees SSH_AUTH_SOCK only when the desktop exported it
# there. Without it every fetch of an ssh remote fails, so look for the agents
# Kubuntu and Omarchy start: openssh's own unit, then the desktop keyring's.
if [ -z "${SSH_AUTH_SOCK:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ]; then
	for sock in "$XDG_RUNTIME_DIR/ssh-agent.socket" "$XDG_RUNTIME_DIR/openssh_agent" "$XDG_RUNTIME_DIR/gcr/ssh" "$XDG_RUNTIME_DIR/keyring/ssh"; do
		if [ -S "$sock" ]; then export SSH_AUTH_SOCK=$sock && break; fi
	done
fi

log() { echo "$(date '+%F %T') $*"; }

pull() { # repo
	# Every git call checks its own result: pull runs on the left of `||`,
	# where bash ignores set -e.
	local repo=$1 root branch default upstream before backup ssh state path ahead
	cd "$repo" 2>/dev/null || { log "$repo: no such folder"; return 1; }
	root=$(git rev-parse --show-toplevel 2>/dev/null) || { log "$repo: not a git repo"; return 1; }
	[ "$root" = "$(pwd -P)" ] || { log "$repo: not the top of its repo, $root is"; return 1; }
	branch=$(git symbolic-ref -q --short HEAD) || { log "$repo: detached HEAD, skipped"; return 0; }
	# origin/HEAD is set by clone; a repo created by `git init` falls back to main.
	default=$(git symbolic-ref -q --short refs/remotes/origin/HEAD) || default=origin/main
	[ "origin/$branch" = "$default" ] || { log "$repo: on $branch, not ${default#origin/}, skipped"; return 0; }
	for state in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD; do
		path=$(git rev-parse --git-path "$state") || { log "$repo: git rev-parse failed"; return 1; }
		[ ! -e "$path" ] || { log "$repo: ${state} in progress, skipped"; return 0; }
	done
	# The repo's own ssh command, a deploy key say, with our options added.
	ssh=$(git config core.sshCommand) || ssh=ssh
	GIT_SSH_COMMAND="$ssh $ssh_options" git fetch -q origin || { log "$repo: fetch failed"; return 1; }
	upstream=$(git rev-parse -q --verify "$default^{commit}") || { log "$repo: no $default, skipped"; return 1; }
	before=$(git rev-parse HEAD) || return 1
	[ "$before" != "$upstream" ] || return 0
	ahead=$(git rev-list --count "$upstream..HEAD") || { log "$repo: git rev-list failed"; return 1; }
	[ "$ahead" = 0 ] || { log "$repo: unpushed commits on $branch, skipped"; return 0; }
	# Local changes the update does not touch stay where they are.
	git merge -q --ff-only "$upstream" 2>/dev/null && { log "$repo: ${before:0:7}..${upstream:0:7}"; return 0; }
	# stash create keeps the index and the work tree, a staged new file included.
	backup=$(git stash create) || { log "$repo: saving local changes failed"; return 1; }
	if [ -n "$backup" ]; then
		git update-ref "refs/auto-pull/$(date '+%Y%m%d-%H%M%S')-${backup:0:7}" "$backup" || { log "$repo: saving local changes failed"; return 1; }
		# ponytail: an editor save between stash create and this reset is lost;
		# the window is milliseconds.
		git reset -q --hard HEAD || { log "$repo: reset failed, changes saved as ${backup:0:7}"; return 1; }
	fi
	if git merge -q --ff-only "$upstream"; then
		log "$repo: ${before:0:7}..${upstream:0:7}${backup:+, reset $(git diff --name-only HEAD "$backup" | paste -sd ' ' -), saved as ${backup:0:7} under refs/auto-pull}"
		return 0
	fi
	[ -z "$backup" ] || git stash apply -q --index "$backup" || log "$repo: restoring ${backup:0:7} failed, it is under refs/auto-pull"
	log "$repo: fast-forward refused, see above, nothing changed"
	return 1
}

repos() { # every path in both lists, ~ expanded, comments and blank lines dropped
	# ponytail: no mapfile and no arrays, launchd runs macOS's bash 3.2.
	# `|| [ -n ]` keeps a last line with no newline after it.
	cat "$here/auto-pull.conf" "$HOME/.config/auto-pull.conf" 2>/dev/null |
		while IFS= read -r line || [ -n "$line" ]; do echo "$line"; done |
		sed -e 's/^[[:space:]]*//' -e 's/^#.*//' -e 's/[[:space:]]#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' |
		while IFS= read -r line; do echo "${line/#\~/$HOME}"; done
}

schedule() { # on | off
	# Linked from here rather than stowed, so a machine runs it only after `on`:
	# launchd loads every plist in LaunchAgents at login.
	local agents="$HOME/Library/LaunchAgents" domain job
	# The plist and the service name this path, not wherever `on` ran from:
	# a worktree or a second clone would link a job that runs another copy.
	if [ "$1" = on ] && [ "$here" != "$HOME/projects/landsman/config/bin/git" ]; then
		echo "the job runs ~/projects/landsman/config, turn it on from there, not $here" >&2
		return 1
	fi
	domain="gui/$(id -u)"
	job="$domain/local.auto-pull"
	if [ "$(uname -s)" = Darwin ]; then
		launchctl bootout "$job" 2>/dev/null || true
		if [ "$1" = off ]; then rm -f "$agents/local.auto-pull.plist"; return 0; fi
		mkdir -p "$agents" && ln -sf "$here/local.auto-pull.plist" "$agents/"
		# ponytail: a bootstrap straight after a bootout fails with error 5
		# while the old job is still going away; one retry covers it.
		launchctl bootstrap "$domain" "$agents/local.auto-pull.plist" 2>/dev/null ||
			{ sleep 2 && launchctl bootstrap "$domain" "$agents/local.auto-pull.plist"; }
		echo "log: ~/Library/Logs/auto-pull.log"
	else
		if [ "$1" = off ]; then systemctl --user disable --now auto-pull.timer; return 0; fi
		systemctl --user link "$here/auto-pull.service" "$here/auto-pull.timer"
		systemctl --user enable --now auto-pull.timer
		echo "log: journalctl --user -u auto-pull"
	fi
}

running() { # is the job loaded
	if [ "$(uname -s)" = Darwin ]; then
		launchctl print "gui/$(id -u)/local.auto-pull" >/dev/null 2>&1
	else
		systemctl --user -q is-active auto-pull.timer
	fi
}

toggle() {
	local state=off next=on answer
	if running; then state=on next=off; fi
	echo "auto-pull is $state"
	# No answer, no terminal included, changes nothing.
	read -r -p "turn it $next? [y/N] " answer || answer=
	case "$answer" in y | Y) schedule "$next" ;; esac
}

case "${1:-}" in
on | off) schedule "$1" ;;
toggle) toggle ;;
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
