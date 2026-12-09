#!/usr/bin/env bash
# Make 127.0.0.1 the Docker daemon's default address for a published port, so
# "8080:80" in a compose file no longer opens the port to the whole network.
# A safety net under the docker-compose rule, which still writes 127.0.0.1: in
# every compose file: those repos also run on machines without this.
#
#   loopback.sh               set it in this machine's daemon.json
#   loopback.sh merge <file>  set it in <file>, keeping every other key
#
# Docker Desktop (macOS) reads ~/.docker/daemon.json, the Linux engine
# /etc/docker/daemon.json. A merge, not a symlink from the repo: Desktop
# rewrites the file in place when its Docker Engine settings are saved.
set -euo pipefail

merge() {  # merge <file>: prints "unchanged" or "set"
	local f=$1 tmp
	if [ -s "$f" ] && [ "$(jq -r '.ip // empty' "$f")" = 127.0.0.1 ]; then
		echo unchanged; return
	fi
	tmp=$(mktemp)
	# A file that is not JSON stops here (jq fails, set -e): overwriting it
	# would drop whatever the engine was configured with.
	if [ -s "$f" ]; then jq '.ip = "127.0.0.1"' "$f" > "$tmp"; else echo '{"ip": "127.0.0.1"}' | jq . > "$tmp"; fi
	cat "$tmp" > "$f"; rm -f "$tmp"
	echo set
}

apply() {
	local f state tmp
	case "$(uname -s)" in
	Darwin)
		f=$HOME/.docker/daemon.json
		mkdir -p "${f%/*}"
		state=$(merge "$f")
		[ "$state" = set ] && echo "set in $f - restart Docker Desktop for it to apply" ;;
	Linux)
		f=/etc/docker/daemon.json
		tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
		[ -f "$f" ] && cat "$f" > "$tmp"
		state=$(merge "$tmp")
		# Restarting the engine stops every running container, so it is left to me.
		[ "$state" = set ] && sudo install -D -m 644 "$tmp" "$f" \
			&& echo "set in $f - 'sudo systemctl restart docker' for it to apply" ;;
	*) echo "unsupported OS: $(uname -s)"; exit 1 ;;
	esac
	[ "$state" = unchanged ] && echo "already in place: $f"
	return 0
}

case "${1:-}" in
merge) merge "$2" ;;
"") apply ;;
*) echo "usage: $0 [merge <file>]"; exit 2 ;;
esac
