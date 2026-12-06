#!/usr/bin/env bash
# An SSH server on the Arch install that only the tailnet can reach, so Rex and
# ssh from the Mac get in over Tailscale and nothing on the local network does.
#
#   sshd.sh apply         install, configure and start sshd (asks for root)
#   sshd.sh exposed       read `ufw status` from stdin, print every rule that
#                         opens port 22 off tailscale0, fail when there is one
#   sshd.sh included <f>  fail unless sshd config <f> includes sshd_config.d
#
# Two locks, either of which holds alone: ufw lets port 22 in on tailscale0
# only, and the key carries from= with Tailscale's address ranges. sshd is not
# bound to the Tailscale address: it can start before tailscaled has one, and
# then it does not start at all.
#
# sshd is started only after both locks are in place, and a rule that opens
# port 22 anywhere else fails the run before it, so it never listens unguarded.
#
# `exposed` and `included` touch nothing, which is what ./sshd.test.sh calls.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# One keys file for both of the T480's installs that take SSH, kept beside the
# Windows script that was first to use it.
keys="$here/../windows/authorized_keys"

usage() {
	echo "usage: sshd.sh apply | exposed | included <sshd_config>" >&2
	exit 2
}

# Columns of `ufw status` are separated by two or more spaces. A rule opens
# port 22 when its To is 22, an SSH app profile, or Anywhere (every port), and
# it is an inbound ALLOW not limited to tailscale0. Route rules (ALLOW FWD,
# which Docker's live in) are not about this host's port.
# ponytail: a port range such as 20:30/tcp is not recognised; add it when one
# shows up in this firewall.
exposed() {
	awk -F '  +' '
		$2 !~ /^(ALLOW|ALLOW IN|LIMIT|LIMIT IN)$/ { next }
		$1 ~ / on tailscale0$/ { next }
		{ to = $1; sub(/ on [^ ]+$/, "", to); sub(/ \(v6\)$/, "", to) }
		to ~ /^(22|22\/tcp|OpenSSH|SSH|Anywhere)$/ { print; found = 1 }
		END { exit found }'
}

included() {
	grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$1"
}

apply() {
	[ "$(id -u)" = 0 ] || exec sudo bash "$0" apply

	pacman -Qq openssh >/dev/null 2>&1 || pacman -S --needed --noconfirm openssh

	included /etc/ssh/sshd_config || {
		echo "sshd: /etc/ssh/sshd_config does not include sshd_config.d/*.conf, so the drop-in would be ignored" >&2
		exit 1
	}
	ufw status | grep -qx 'Status: active' || {
		echo "sshd: ufw is not active; without it port 22 is open to every network" >&2
		exit 1
	}

	install -m 644 -o root -g root "$keys" /etc/ssh/authorized_keys
	install -m 644 -o root -g root "$here/sshd_config" /etc/ssh/sshd_config.d/10-landsman.conf
	sshd -t

	# ufw skips a rule it already has, so a re-run adds nothing.
	ufw allow in on tailscale0 to any port 22 proto tcp comment sshd-tailnet >/dev/null
	ufw status | exposed >&2 || {
		echo "sshd: the ufw rules above open port 22 off the tailnet; delete them, then run again" >&2
		exit 1
	}

	# reload, not restart: a changed config takes effect without ending the
	# SSH sessions open right now, Rex's included.
	systemctl enable --now sshd.service
	systemctl reload sshd.service

	tailscale ip -4 >/dev/null 2>&1 || echo "sshd: running, but Tailscale is not signed in, so nothing can reach it yet"
	echo "== sshd: listening, reachable over Tailscale only"
}

case "${1:-}" in
apply) apply ;;
exposed) exposed ;;
included) [ $# -eq 2 ] || usage; included "$2" ;;
*) usage ;;
esac
