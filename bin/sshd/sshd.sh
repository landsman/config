#!/usr/bin/env bash
# An SSH server that only the tailnet can reach, on the Arch install and on the
# Mac, so Rex and ssh from one get into the other over Tailscale and nothing on
# the local network does. See ./README.md for the why of each lock.
#
#   sshd.sh apply         install, configure and start sshd (asks for root)
#   sshd.sh exposed       read `ufw status` from stdin, print every rule that
#                         opens port 22 off tailscale0, fail when there is one
#   sshd.sh included <f>  fail unless sshd config <f> includes sshd_config.d
#
# Both systems get the same drop-in and keys file: key login only, and only
# from Tailscale's addresses. Arch adds a firewall rule on top; the Mac has no
# firewall this repo manages, so there the drop-in and the key are the locks.
#
# sshd is started only after its locks are in place, so it never listens
# unguarded. `exposed` and `included` touch nothing, which is what
# ./sshd.test.sh calls.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# One keys file for every install that takes SSH, kept beside the Windows script
# that was first to use it.
keys="$here/../../os/windows/authorized_keys"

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

# Arch includes sshd_config.d/*.conf, macOS sshd_config.d/*.
included() {
	grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*(\.conf)?[[:space:]]*$' "$1"
}

apply() {
	# Before sudo, so a system it skips is not asked for a password.
	case "$(uname -s)" in
	Linux) command -v pacman >/dev/null || { echo "sshd: Arch only on Linux - skipped"; exit 0; } ;;
	Darwin) ;;
	*) echo "sshd: $(uname -s) - skipped"; exit 0 ;;
	esac

	[ "$(id -u)" = 0 ] || exec sudo bash "$0" apply

	if [ "$(uname -s)" = Linux ]; then
		# Before anything is written, so a failed run changes nothing.
		ufw status | grep -qx 'Status: active' || {
			echo "sshd: ufw is not active; without it port 22 is open to every network" >&2
			exit 1
		}
		pacman -Qq openssh >/dev/null 2>&1 || pacman -S --needed --noconfirm openssh
	fi

	included /etc/ssh/sshd_config || {
		echo "sshd: /etc/ssh/sshd_config does not include sshd_config.d, so the drop-in would be ignored" >&2
		exit 1
	}

	# root's group is root on Arch and wheel on macOS; 0 on both.
	install -m 644 -o root -g 0 "$keys" /etc/ssh/authorized_keys
	install -m 644 -o root -g 0 "$here/sshd_config" /etc/ssh/sshd_config.d/10-landsman.conf
	/usr/sbin/sshd -t

	if [ "$(uname -s)" = Darwin ]; then
		# Remote Login. launchd starts an sshd per connection, which reads the
		# config then, so nothing has to be reloaded after a change.
		launchctl enable system/com.openssh.sshd
		launchctl print system/com.openssh.sshd >/dev/null 2>&1 ||
			launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist
	else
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
	fi

	! command -v tailscale >/dev/null || tailscale ip -4 >/dev/null 2>&1 || echo "sshd: running, but Tailscale is not signed in, so nothing can reach it yet"
	echo "== sshd: listening, reachable over Tailscale only"
}

case "${1:-}" in
apply) apply ;;
exposed) exposed ;;
included) [ $# -eq 2 ] || usage; included "$2" ;;
*) usage ;;
esac
