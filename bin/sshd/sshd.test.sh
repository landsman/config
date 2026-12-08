#!/usr/bin/env bash
# Checks the two decisions in bin/sshd/sshd.sh that would go wrong silently:
#
#   - exposed: a ufw rule that opens port 22 to the local network has to be
#     found, in every spelling ufw prints it (a port, an app profile, the v6
#     twin, an all-ports rule), while the tailnet rule, Docker's route rules
#     and other ports pass. Missing one leaves sshd listening on the LAN.
#   - included: a stock sshd_config that does not include sshd_config.d would
#     ignore the drop-in, and sshd would run with passwords on.
#
#   bash bin/sshd/sshd.test.sh
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/sshd.sh"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
FAILED=0

ok() { echo "ok   $1"; }
fail() { echo "FAIL $1"; FAILED=1; }

# exposed <behaviour> <want: pass|fail> <rule lines...>
exposed() {
	local behaviour="$1" want="$2" got
	shift 2
	{
		printf 'Status: active\n\nTo                         Action      From\n--                         ------      ----\n'
		printf '%s\n' "$@"
	} >"$t/status"
	if bash "$SCRIPT" exposed <"$t/status" >/dev/null; then got=pass; else got=fail; fi
	if [ "$got" = "$want" ]; then ok "$behaviour"; else fail "$behaviour"; fi
}

# included <behaviour> <want: pass|fail> <config text>
included() {
	local got
	printf '%s\n' "$3" >"$t/sshd_config"
	if bash "$SCRIPT" included "$t/sshd_config"; then got=pass; else got=fail; fi
	if [ "$got" = "$2" ]; then ok "$1"; else fail "$1"; fi
}

tailnet='22/tcp on tailscale0         ALLOW       Anywhere                   # sshd-tailnet'
tailnet6='22/tcp (v6) on tailscale0    ALLOW       Anywhere (v6)              # sshd-tailnet'

echo "expected use"
exposed "the tailnet rule alone passes" pass "$tailnet" "$tailnet6"
exposed "other ports open to the LAN pass" pass "$tailnet" '53317/udp                  ALLOW       Anywhere'
exposed "a route rule from Docker passes" pass "$tailnet" '22/tcp                     ALLOW FWD   Anywhere'
exposed "a rule to one address and another port passes" pass "$tailnet" \
	'172.17.0.1 53/udp          ALLOW       172.16.0.0/12              # allow-docker-dns'
exposed "a deny on port 22 passes" pass "$tailnet" '22/tcp                     DENY        Anywhere'
exposed "a firewall with no rules passes" pass
included "the stock Arch config, which includes the folder, passes" pass \
	"$(printf '# header\n\nInclude /etc/ssh/sshd_config.d/*.conf\n\n#Port 22')"
included "the stock macOS config, which includes every file there, passes" pass \
	"$(printf '# NOTE: added by Apple\nInclude /etc/ssh/sshd_config.d/*\n')"

echo "bad input"
exposed "port 22 open to anywhere fails" fail "$tailnet" '22                         ALLOW       Anywhere'
exposed "22/tcp open to the LAN fails" fail "$tailnet" '22/tcp                     ALLOW       192.168.1.0/24'
exposed "the v6 twin alone fails" fail "$tailnet" '22/tcp (v6)                ALLOW       Anywhere (v6)'
exposed "the OpenSSH app profile fails" fail "$tailnet" 'OpenSSH                    ALLOW       Anywhere'
exposed "a rate-limited port 22 fails" fail "$tailnet" '22/tcp                     LIMIT       Anywhere'
exposed "every port open to the LAN fails" fail "$tailnet" 'Anywhere                   ALLOW       192.168.1.0/24'
exposed "every port on another interface fails" fail "$tailnet" 'Anywhere on wlan0          ALLOW       Anywhere'
included "a config without the Include fails" fail "$(printf '#Port 22\nPasswordAuthentication yes')"
included "a commented-out Include fails" fail "#Include /etc/ssh/sshd_config.d/*.conf"
included "an Include of one other file fails" fail "Include /etc/ssh/sshd_config.d/*.conf.bak"

exit "$FAILED"
