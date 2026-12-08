#!/usr/bin/env bash
# Turn on the ArtCraft feature flags this repo wants, in the one per-user
# flags.toml every Craft app and ArtCraft Launcher read (craft-flags,
# https://github.com/storytold/craft-libs/blob/main/crates/flags/README.md).
#
# AI-MCP gates the launcher's Settings > AI agents (the switch that lets MCP
# clients reach the Craft apps through its craft-ai-mcp gateway) and the apps'
# agent connection. Every flag is off by default, and launcher 0.20.7 has no
# switch for it: only newer builds show Settings > Experimental features.
#
# A script and not a stow package: the launcher writes this file itself by
# renaming over it, which turns a symlink into a real file that `make restow`
# then trips on. So only the flags named here are set; any other line stays.
#
# usage: flags.sh [file]    default: the per-user path for this OS, and only
#                           once the launcher has made its folder there
set -euo pipefail

wanted=(AI-MCP)

# The ArtCraft server in bin/mcp/user-servers.json and opencode.json resolves
# the same folder in its own sh -c; change both together.
default_path() {
	case "$(uname -s)" in
	Darwin) echo "$HOME/Library/Application Support/ArtCraft/flags.toml" ;;
	*) echo "${XDG_CONFIG_HOME:-$HOME/.config}/ArtCraft/flags.toml" ;;
	esac
}

# Reads a flags.toml on stdin, prints it with `<flag> = true` under [flags]:
# an existing line for the flag is replaced, a missing table is added.
enable() {
	awk -v flag="$1" '
		/^[[:space:]]*\[flags\][[:space:]]*$/ { print; print flag " = true"; done = 1; in_flags = 1; next }
		/^[[:space:]]*\[/ { in_flags = 0 }
		in_flags && $0 ~ "^[[:space:]]*\"?" flag "\"?[[:space:]]*=" { next }
		{ print }
		END { if (!done) { if (NR) print ""; print "[flags]"; print flag " = true" } }
	'
}

if [ $# -gt 0 ]; then
	file=$1
	mkdir -p "$(dirname "$file")"
else
	# No launcher, no ArtCraft folder: leave nothing behind on that machine.
	file=$(default_path)
	[ -d "$(dirname "$file")" ] || exit 0
fi
before=$(cat "$file" 2>/dev/null || true)
# `flags = {...}` or `flags.X = ...` is valid TOML that enable() cannot see;
# adding a [flags] table beside it would break the file without a word.
if printf '%s\n' "$before" | grep -Eq '^[[:space:]]*"?flags"?[[:space:]]*[.=]'; then
	echo "$file: flags written as an inline table or dotted keys, set ${wanted[*]} by hand" >&2
	exit 1
fi
after="$before"
for flag in "${wanted[@]}"; do
	after=$(printf '%s' "$after" | enable "$flag")
done
if [ "$after" = "$before" ]; then
	echo "$file: ${wanted[*]} already on"
	exit 0
fi
tmp=$(mktemp "$file.XXXXXX")
printf '%s\n' "$after" >"$tmp"
mv "$tmp" "$file"
echo "$file: ${wanted[*]} on"
