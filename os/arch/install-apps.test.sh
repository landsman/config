#!/usr/bin/env bash
# Checks os/arch/install-apps.sh without an Arch machine and without installing
# anything: yay and pacman are stubs, and the script runs with a PATH of only
# those two, so no real package tool is ever reached — not even on an Arch box
# where a real yay exists, which is what makes the "no AUR helper" case safe to
# run anywhere. There is no key to pin here — an AUR build fetches a PKGBUILD and
# nothing this script verifies — so what this asserts is the quieter contract:
# installed packages are filtered out, only the missing ones reach yay in order,
# and a box with no helper fails loudly rather than half-installing.
#
# Rex is the exception: a vendor pacman repo with a pinned key, so its cases
# assert the pin, that only the rex list is refreshed (Omarchy refuses -Syu),
# and that a pacman.conf rewritten by `omarchy refresh pacman` gets the repo back.
#
#   bash os/arch/install-apps.test.sh

# The stubs are written to disk verbatim, so the unexpanded $@/$INSTALLED inside
# them are the point, not an oversight.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/install-apps.sh"
# Resolved once with the real PATH and invoked by absolute path below, so the
# script can run under a PATH stripped to the stubs without losing its own shell.
BASH_BIN="$(command -v bash)"
FAILED=0

ok() { echo "ok   $1"; }
fail() { echo "FAIL $1"; FAILED=1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else
	fail "$1"
	echo "       expected: $3"
	echo "       actual:   $2"
fi; }

# INSTALLED is what `pacman -Qq <pkg>` should report as present. yay logs the
# packages it is handed (flags dropped) to $YAY_LOG, so a case can assert the
# exact set and order. Absolute shebangs so the stubs execute under the
# stubs-only PATH the script runs with.
setup() {
	ROOT="$(mktemp -d)"
	BIN="$ROOT/bin"
	mkdir -p "$BIN"
	cat >"$BIN/pacman" <<'STUB'
#!/bin/bash
case "$1" in
-Qq) for p in $INSTALLED; do [ "$p" = "${!#}" ] && exit 0; done; exit 1 ;;
*) echo "pacman $*" >>"$ROOT_LOG" ;;
esac
STUB
	cat >"$BIN/pacman-key" <<'STUB'
#!/bin/bash
echo "pacman-key $*" >>"$ROOT_LOG"
STUB
	cat >"$BIN/pacman-conf" <<'STUB'
#!/bin/bash
printf '[options]\nArchitecture = x86_64\n[core]\nInclude = /etc/pacman.d/mirrorlist\n'
STUB
	cat >"$BIN/curl" <<'STUB'
#!/bin/bash
for a in "$@"; do [ "$prev" = "-o" ] && echo key-material >"$a"; prev="$a"; done
STUB
	cat >"$BIN/gpg" <<'STUB'
#!/bin/bash
for f in $FPR; do echo "pub:-:4096:1:x:::::::"; echo "fpr:::::::::$f:"; done
STUB
	# The script's sudo runs the rest in place; root is not what is under test.
	cat >"$BIN/sudo" <<'STUB'
#!/bin/bash
exec "$@"
STUB
	# BSD install has no -D, so the test brings its own: last argument is the
	# destination, stdin is the content.
	cat >"$BIN/install" <<'STUB'
#!/bin/bash
/bin/mkdir -p "$(/usr/bin/dirname "${!#}")" && /bin/cat >"${!#}"
STUB
	for tool in grep awk mktemp rm cat tee; do ln -s "$(command -v "$tool")" "$BIN/$tool"; done
	cat >"$BIN/yay" <<'STUB'
#!/bin/bash
for a in "$@"; do case "$a" in -*) ;; *) echo "$a" ;; esac; done >"$YAY_LOG"
exit 0
STUB
	chmod +x "$BIN"/*
}

# Rex is installed and its repo included unless a case says otherwise, so the
# AUR cases below see only the AUR half.
REX_FPR=E28636AC71905C6DDE40C1EDFAA6B80F641307A7
run() {
	[ -f "$ROOT/pacman.conf" ] || echo "Include = $ROOT/rex.conf" >"$ROOT/pacman.conf"
	PATH="$BIN" INSTALLED="rex $1" YAY_LOG="$ROOT/yay-installed" ROOT_LOG="$ROOT/root-log" \
		FPR="${2:-$REX_FPR}" PACMAN_CONF="$ROOT/pacman.conf" REX_CONF="$ROOT/rex.conf" \
		"$BASH_BIN" "$SCRIPT" 2>&1
}
# For the rex cases: rex not installed, pacman.conf without the Include.
run_without_rex() {
	echo "[options]" >"$ROOT/pacman.conf"
	PATH="$BIN" INSTALLED="$ALL_AUR" YAY_LOG="$ROOT/yay-installed" ROOT_LOG="$ROOT/root-log" \
		FPR="${1:-$REX_FPR}" PACMAN_CONF="$ROOT/pacman.conf" REX_CONF="$ROOT/rex.conf" \
		"$BASH_BIN" "$SCRIPT" 2>&1
}
ALL_AUR="claude-desktop hyprmon-bin 1password 1password-cli"

echo "== every package already present"
setup
out="$(run "claude-desktop hyprmon-bin 1password 1password-cli")"
check "exits 0" "$?" "0"
check "says so" "$(echo "$out" | tail -1)" "== AUR apps: all 4 installed"
if [ -f "$ROOT/yay-installed" ]; then fail "yay never ran"; else ok "yay never ran"; fi
rm -rf "$ROOT"

echo
echo "== one already there, one missing"
setup
out="$(run "hyprmon-bin 1password 1password-cli")"
check "succeeds" "$?" "0"
check "yay is asked for exactly the missing one" "$(tr '\n' ' ' <"$ROOT/yay-installed")" "claude-desktop "
rm -rf "$ROOT"

echo
echo "== nothing present"
setup
out="$(run "")"
check "succeeds" "$?" "0"
check "yay gets all of them, in PACKAGES order" "$(tr '\n' ' ' <"$ROOT/yay-installed")" "claude-desktop hyprmon-bin 1password 1password-cli "
rm -rf "$ROOT"

echo
echo "== no AUR helper on the box"
setup
rm -f "$BIN/yay"
out="$(run "")"
check "refuses, exit 1" "$?" "1"
case "$out" in *"yay not found"*) ok "says why" ;; *) fail "says why" ;; esac
if [ -f "$ROOT/yay-installed" ]; then fail "installs nothing"; else ok "installs nothing"; fi
rm -rf "$ROOT"

echo
echo "== rex, missing"
setup
out="$(run_without_rex)"
check "succeeds" "$?" "0"
contains() { if grep -qF -- "$3" "$2" 2>/dev/null; then ok "$1"; else fail "$1"; fi; }
contains "the key is locally signed by its fingerprint" "$ROOT/root-log" "pacman-key --lsign-key $REX_FPR"
contains "the repo is the stable channel" "$ROOT/rex.conf" 'Server = https://pkgs.superlogical.com/rex/arch/stable/$arch'
contains "pacman.conf includes it" "$ROOT/pacman.conf" "Include = $ROOT/rex.conf"
contains "only the rex list is refreshed" "$ROOT/root-log" "pacman -Sy --config"
if grep -q -- '-Syu' "$ROOT/root-log"; then fail "nothing else is upgraded"; else ok "nothing else is upgraded"; fi
contains "rex is installed" "$ROOT/root-log" "pacman -S --needed --noconfirm rex"
rm -rf "$ROOT"

echo
echo "== rex installed, but omarchy refresh pacman dropped its repo"
setup
echo "[options]" >"$ROOT/pacman.conf"
out="$(run "$ALL_AUR")"
check "succeeds" "$?" "0"
check "the Include is back, once" "$(grep -c 'rex.conf' "$ROOT/pacman.conf")" "1"
rm -rf "$ROOT"

echo
echo "== rex's key, when it is not the pinned one"
setup
out="$(run_without_rex 0000000000000000000000000000000000000000)"
check "refuses, exit 1" "$?" "1"
case "$out" in *"rex: key fingerprint mismatch"*) ok "says why" ;; *) fail "says why" ;; esac
if [ -f "$ROOT/root-log" ]; then fail "touches nothing as root"; else ok "touches nothing as root"; fi
rm -rf "$ROOT"

echo
if [ "$FAILED" -eq 0 ]; then echo "all passed"; else echo "failures"; fi
exit "$FAILED"
