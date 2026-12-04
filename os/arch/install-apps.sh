#!/usr/bin/env bash
# Apps for the Omarchy/Arch box that the Brewfile cannot install — the GUI one
# and the Linux-only tool — from the AUR, plus Rex from its own pacman repo.
# Run by `make apps` right after `brew bundle`, which finds this file as
# os/$(OS)/install-apps.sh; an OS without one is skipped, which is how macOS
# needs no guard.
#
# The mirror of the Kubuntu installer next door, with two differences that come
# from the AUR rather than apt:
#
#   - No repo, no pinned key. An AUR package is built from a PKGBUILD by makepkg,
#     so what vouches for it is the recipe and its maintainer, not a signing
#     fingerprint — there is nothing fetched to pin, and so nothing for the test
#     beside this to check beyond which packages are asked for.
#   - Never root. yay refuses to run as root and calls sudo itself for the pacman
#     half, so this script does not re-exec under sudo the way the apt one does.
#
# Idempotent and quiet: installed packages are filtered out first, so a re-run on
# a provisioned machine calls yay with nothing and returns without building.
#
#   bash os/arch/install-apps.sh

set -euo pipefail

# The AUR packages this repo installs on Arch. claude-desktop repackages
# Anthropic's official .deb for pacman (see the README); hyprmon-bin is the
# monitor TUI whose profiles are stowed under .config/hyprmon; 1password and
# 1password-cli are the app and `op`, whose Brewfile cask is macOS-only. Both
# 1Password PKGBUILDs verify the vendor's signature against the same fingerprint
# the Kubuntu installer pins, so that pin holds here too, just inside makepkg.
PACKAGES=(claude-desktop hyprmon-bin 1password 1password-cli)

# Rex's own pacman repo, signed by this key; the fingerprint is the one Rex's
# Linux install docs pass to pacman-key --lsign-key. Both paths are overridable
# only so the test can point them at a throwaway directory.
REX_KEY_URL="https://pkgs.superlogical.com/rex/keys/rex.asc"
REX_KEY_FPR="E28636AC71905C6DDE40C1EDFAA6B80F641307A7"
REX_REPO="https://pkgs.superlogical.com/rex/arch/stable"
PACMAN_CONF="${PACMAN_CONF:-/etc/pacman.conf}"
REX_CONF="${REX_CONF:-/etc/pacman.d/rex.conf}"
REX_INCLUDE="Include = $REX_CONF"

# Repo first, then the package. The repo is checked on every run, not only when
# rex is missing: `omarchy refresh pacman` rewrites pacman.conf and drops the
# Include, which leaves Rex installed but never updated again.
install_rex() {
	if grep -qxF "$REX_INCLUDE" "$PACMAN_CONF" && pacman -Qq rex >/dev/null 2>&1; then
		echo "== rex: installed"
		return
	fi
	echo "==> Configuring the rex pacman repo"
	local tmp got
	tmp="$(mktemp -d)"
	curl -fsS "$REX_KEY_URL" -o "$tmp/rex.asc"
	# Every primary key's fingerprint, one per line, so a file carrying a second
	# key fails instead of riding in on the first one's pin.
	got="$(gpg --show-keys --with-colons "$tmp/rex.asc" | awk -F: '/^pub:/ { p = 1; next } p && /^fpr:/ { print $10; p = 0 }')"
	if [ "$got" != "$REX_KEY_FPR" ]; then
		echo "rex: key fingerprint mismatch" >&2
		echo "  expected $REX_KEY_FPR" >&2
		echo "  got      ${got:-<none>}" >&2
		rm -rf "$tmp"
		exit 1
	fi
	sudo pacman-key --add "$tmp/rex.asc"
	sudo pacman-key --lsign-key "$REX_KEY_FPR"
	printf '[rex]\nSigLevel = Required DatabaseRequired\nServer = %s/%s\n' "$REX_REPO" "\$arch" |
		sudo install -Dm644 /dev/stdin "$REX_CONF"
	grep -qxF "$REX_INCLUDE" "$PACMAN_CONF" || echo "$REX_INCLUDE" | sudo tee -a "$PACMAN_CONF" >/dev/null
	# Omarchy cancels `pacman -Syu` and upgrades only through `omarchy update`,
	# and a bare -Sy would leave every other repo's list newer than the system.
	# So only the rex list is refreshed: a config of pacman.conf's [options] plus
	# the rex repo, which is what Rex's own install script does on Omarchy.
	pacman-conf | awk '/^\[/ { keep = ($0 == "[options]") } keep' >"$tmp/only-rex.conf"
	echo "$REX_INCLUDE" >>"$tmp/only-rex.conf"
	sudo pacman -Sy --config "$tmp/only-rex.conf"
	sudo pacman -S --needed --noconfirm rex
	rm -rf "$tmp"
}

install_rex

if ! command -v yay >/dev/null; then
	echo "yay not found - Arch here installs AUR apps with it, and Omarchy ships it." >&2
	echo "On a box without one: sudo pacman -S --needed base-devel git, then build yay." >&2
	exit 1
fi

# pacman -Qq exits non-zero for a package that is not installed, which is the
# whole check; its stderr on a miss is the expected path, not an error.
MISSING=()
for pkg in "${PACKAGES[@]}"; do
	pacman -Qq "$pkg" >/dev/null 2>&1 || MISSING+=("$pkg")
done

if [ ${#MISSING[@]} -eq 0 ]; then
	echo "== AUR apps: all ${#PACKAGES[@]} installed"
	exit 0
fi

echo "== AUR apps: missing ${MISSING[*]}"
echo "==> Installing ${MISSING[*]}"
# --needed is belt-and-braces after the filter above; --noconfirm matches the apt
# installer's -y, so `make apps` runs start to finish. yay still prompts once for
# the sudo password for the pacman half — the one interaction left.
yay -S --needed --noconfirm "${MISSING[@]}"
