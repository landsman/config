#!/usr/bin/env bash
# What flags.sh could get wrong silently: drop a flag the launcher set, leave
# AI-MCP off when the file says false, or add a second [flags] table, which
# TOML refuses, so every flag falls back to off without an error. Or leave an
# ArtCraft folder on a machine that has no launcher.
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

f="$t/inline.toml"
printf 'flags = { AI-MCP = false }\n' >"$f"
if "$script" "$f" >/dev/null 2>&1; then echo "FAIL refuses an inline flags table"; fails=$((fails + 1)); else
	check "refuses an inline flags table" "$f" 'flags = { AI-MCP = false }'
fi

home="$t/home"
mkdir -p "$home"
HOME=$home XDG_CONFIG_HOME="$home/.config" "$script" >/dev/null
if [ -z "$(find "$home" -mindepth 1 -print -quit)" ]; then echo "ok   writes nothing without the launcher's folder"; else
	echo "FAIL writes nothing without the launcher's folder"
	find "$home" -mindepth 1
	fails=$((fails + 1))
fi

exit $((fails > 0))
