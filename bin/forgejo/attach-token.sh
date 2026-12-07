#!/usr/bin/env bash
# Puts the Forgejo attachments token where bin/forgejo/attach.ts reads it,
# copied out of 1Password once, so an agent working alone never waits on a
# Touch ID prompt. The token can only write issues; revoking it in Forgejo is
# the way to take it back.
#
#   attach-token.sh install   copy it from 1Password, unless it is already there
#
# A rotated token: delete ~/.config/forgejo-attach/token, then run it again.
set -euo pipefail

file="$HOME/.config/forgejo-attach/token"
reference="op://Private/Forgejo attachments token/credential"

install() {
	if [ -s "$file" ]; then
		echo "forgejo attachments token: $file"
		return
	fi
	mkdir -p "$(dirname "$file")"
	chmod 700 "$(dirname "$file")"
	# mktemp is 600 from the start, and beside the file so the mv is atomic: a
	# refused unlock leaves no empty file for attach.ts to send as a token.
	tmp=$(mktemp "$file.XXXXXX")
	if op read "$reference" >"$tmp" 2>/dev/null && [ -s "$tmp" ]; then
		mv "$tmp" "$file"
		echo "forgejo attachments token: $file  (added)"
	else
		rm -f "$tmp"
		echo "forgejo attachments token: not in 1Password at $reference - make it as .docs-llm/mcp-servers.md says, then run make claude again"
	fi
}

case "${1:-}" in
install) install ;;
*)
	echo "usage: attach-token.sh install" >&2
	exit 2
	;;
esac
