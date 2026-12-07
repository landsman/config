#!/usr/bin/env bash
# What flags.sh could get wrong silently: drop a flag the launcher set, leave
# AI-MCP off when the file says false, or add a second [flags] table, which
# TOML refuses, so every flag falls back to off without an error.
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/flags.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0

check() { # behaviour, file, expected content
	if [ "$(cat "$2")" = "$3" ]; then echo "ok   $1"; else
		echo "FAIL $1"
		diff <(printf '%s\n' "$3") "$2" || true
		fails=$((fails + 1))
	fi
}

f="$t/new/flags.toml"
"$script" "$f" >/dev/null
check "creates the file with AI-MCP on" "$f" $'[flags]\nAI-MCP = true'

"$script" "$f" >/dev/null
check "a second run changes nothing" "$f" $'[flags]\nAI-MCP = true'

f="$t/off.toml"
printf '[flags]\nAI-MCP = false\nAI-MODELS = true\n' >"$f"
"$script" "$f" >/dev/null
check "turns an explicit false on and keeps the other flag" "$f" $'[flags]\nAI-MCP = true\nAI-MODELS = true'

f="$t/other.toml"
printf '[other]\nx = 1\n' >"$f"
"$script" "$f" >/dev/null
check "adds the table once when the file has none" "$f" $'[other]\nx = 1\n\n[flags]\nAI-MCP = true'

exit $((fails > 0))
