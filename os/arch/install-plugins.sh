#!/usr/bin/env bash
# The Omarchy shell plugins this install runs, as a list that can be run rather
# than a README that has to be followed. Run by `make omarchy`, after `make stow`
# — landsman.power is stowed files, and enabling it before they are linked fails.
#
# Each plugin from git is pinned to a commit. A plugin is unsandboxed code inside
# the long-lived omarchy-shell process, and a patch in ./patches/ is made against
# one commit — so upstream moves when the SHA here is bumped, not whenever
# `omarchy plugin update` is run. Bumping it and re-running this is the update:
# the patch is taken off, the new commit checked out, the patch put back on.
#
# Idempotent, and quiet when there is nothing to do: a plugin already at its
# commit, already patched, already enabled and already set is left alone. The
# shell restart is make omarchy's, so run on its own this does not apply a change.
#
#   bash os/arch/install-plugins.sh

set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
: "${PLUGINS_DIR:=$HOME/.config/omarchy/plugins}"
: "${PATCHES_DIR:=$HERE/patches}"
: "${PACKAGED_DIR:=/usr/share/omarchy/shell/plugins}"
: "${SHELL_CONFIG:=$HOME/.config/omarchy/shell.json}"
CHANGED=0

enabled() {  # enabled <id>
	omarchy plugin list --json | jq -e --arg id "$1" 'any(.[]; .id == $id and .enabled)' >/dev/null
}

git_plugin() {  # git_plugin <id> <git-url> <full commit sha>
	local id=$1 url=$2 commit=$3
	local dir=$PLUGINS_DIR/$id patch=$PATCHES_DIR/$id.patch

	if [ ! -d "$dir" ]; then
		echo "==> Adding $id"
		omarchy plugin add "$url" --yes
		CHANGED=1
	fi

	if [ "$(git -C "$dir" rev-parse HEAD)" != "$commit" ]; then
		echo "==> Pinning $id to ${commit:0:7}"
		if [ -f "$patch" ] && git -C "$dir" apply --reverse --check "$patch" 2>/dev/null; then
			git -C "$dir" apply --reverse "$patch"
		fi
		# Anything still modified is not ours to throw away.
		git -C "$dir" diff --quiet HEAD \
			|| { echo "$id: $dir has local changes that are not $patch - left alone" >&2; exit 1; }
		git -C "$dir" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$dir" fetch -q origin "$commit"
		git -C "$dir" checkout -q --detach "$commit"
		omarchy plugin validate "$dir" >/dev/null
		CHANGED=1
	fi

	# Reverse-applies cleanly means it is already on. A patch that neither
	# reverses nor applies fails here, loudly, rather than half-applying.
	if [ -f "$patch" ] && ! git -C "$dir" apply --reverse --check "$patch" 2>/dev/null; then
		echo "==> Patching $id"
		git -C "$dir" apply "$patch"
		CHANGED=1
	fi
}

discovered() {  # discovered <id>
	omarchy plugin list --json | jq -e --arg id "$1" 'any(.[]; .id == $id)' >/dev/null
}

# A packaged plugin copied and patched, the patch giving the copy its id. Rebuilt
# on every run, so after an Omarchy update the copy follows the package. It is
# generated: an edit made in the copy is lost, it belongs in the patch.
clone_plugin() {  # clone_plugin <id> <folder in $PACKAGED_DIR>
	local id=$1 dir=$PLUGINS_DIR/$1 stage
	stage=$(mktemp -d)
	cp -RL "$PACKAGED_DIR/$2/." "$stage"
	# The ceiling: inside a repo, git apply skips files outside its index and succeeds.
	if ! GIT_CEILING_DIRECTORIES=$(dirname "$stage") git -C "$stage" apply "$PATCHES_DIR/$id.patch"; then
		rm -rf "$stage"
		echo "$id: $PATCHES_DIR/$id.patch no longer fits the packaged $2 - left alone" >&2
		exit 1
	fi
	# git's diff, as diffutils is not on every Arch (the CI container has none).
	if [ -d "$dir" ] && git diff --no-index --no-ext-diff --quiet "$stage" "$dir"; then
		rm -rf "$stage"
		return 0
	fi
	echo "==> Cloning $2 as $id"
	chmod 755 "$stage"
	rm -rf "$dir"
	mv "$stage" "$dir"
	omarchy-shell shell rescanPlugins >/dev/null
	# The scan is asynchronous, and enabling an unknown plugin fails.
	for _ in {1..40}; do
		discovered "$id" && break
		sleep 0.05
	done
	CHANGED=1
}

enable() {  # enable <id> [placement...] — the placement is used only the first time
	enabled "$1" && return 0
	echo "==> Enabling $1"
	omarchy plugin enable "$@"
	CHANGED=1
}

disable() {  # disable <id>
	enabled "$1" || return 0
	echo "==> Disabling $1"
	omarchy plugin disable "$1"
	CHANGED=1
}

setting() {  # setting <id> <key> <string value>
	jq -e --arg id "$1" --arg k "$2" --arg v "$3" \
		'any(.bar.layout[]?[]?; .id == $id and .[$k] == $v)' "$SHELL_CONFIG" >/dev/null 2>&1 && return 0
	echo "==> Setting $2 on $1"
	omarchy bar set "$1" "$2" "$3"
	CHANGED=1
}

# Sourced by ./install-plugins.test.sh for the functions above, without the list.
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0

[ "$(uname -s)" = Linux ] && command -v omarchy >/dev/null \
	|| { echo "not an Omarchy install - skipped"; exit 0; }

# Picks up plugins stow linked in since the shell started.
omarchy-shell shell rescanPlugins >/dev/null

# == the list

# The power panel, cloned and patched to count both T480 batteries. Stowed from
# .config/omarchy/plugins/, not cloned — see README.md.
enable landsman.power --after omarchy.monitor
disable omarchy.power

# CPU, memory and temperature in the bar, every 2 s.
git_plugin kb.system-pulse https://github.com/KabirBhattarai/omarchy-system-pulse d12eb182b9f41a58c1d581856f94d593ba5d9888
enable kb.system-pulse --after omarchy.tray
setting kb.system-pulse separator ' · '

# The dock, cloned and patched to name the app under the pointer. Enabling a
# clone turns the packaged dock off.
clone_plugin landsman.dock dock
enable landsman.dock

# A bell that keeps past notifications, last in the bar.
git_plugin jankeesvw.notification-center https://github.com/jankeesvw/omarchy-notification-center 64886e934478d9cf0d8c8b4cd319a79567431b8c
enable jankeesvw.notification-center --after landsman.power

# == end of the list

[ "$CHANGED" -eq 1 ] || echo "plugins: nothing to do"
