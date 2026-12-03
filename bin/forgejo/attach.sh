#!/usr/bin/env bash
# Attach screenshots or a recording to a Forgejo issue or pull request, as one
# comment that shows them.
#
#   attach.sh <owner>/<repo> <number> [-m <text>] <file>...
#   attach.sh markdown <name> <url>      the line a file becomes in the comment
#
# Why a script and not the forgejo MCP: that server runs on the Pi and cannot
# read this machine's files, so an image would have to pass through the agent's
# context as base64 (about 20k tokens for one screenshot) and a video cannot go
# at all. This uploads straight from disk.
#
# The token is a Forgejo access token with issue write scope only, kept in
# 1Password and read with `op` each run, never stored here. FORGEJO_TOKEN wins
# when set (CI, a test); otherwise FORGEJO_TOKEN_REF names the 1Password item.
set -euo pipefail

FORGEJO_URL=${FORGEJO_URL:-https://git.insuit.cz}
FORGEJO_TOKEN_REF=${FORGEJO_TOKEN_REF:-op://Private/Forgejo attachments token/credential}

# An image shows inline; anything else (a recording) is a link, since Forgejo's
# Markdown does not play a video from an attachment URL.
markdown() {
	local name=$1 url=$2
	case $(printf %s "$name" | tr "[:upper:]" "[:lower:]") in
		*.png | *.jpg | *.jpeg | *.gif | *.webp) printf '![%s](%s)\n' "$name" "$url" ;;
		*) printf '[%s](%s)\n' "$name" "$url" ;;
	esac
}

if [ "${1:-}" = markdown ]; then
	markdown "${2:?name}" "${3:?url}"
	exit 0
fi

repo=${1:?usage: attach.sh <owner>/<repo> <number> [-m <text>] <file>...}
number=${2:?usage: attach.sh <owner>/<repo> <number> [-m <text>] <file>...}
shift 2
text=
if [ "${1:-}" = -m ]; then
	text=${2:?-m needs a text}
	shift 2
fi
[ $# -gt 0 ] || { echo "attach.sh: no files to attach" >&2; exit 2; }
for f in "$@"; do [ -f "$f" ] || { echo "attach.sh: no such file: $f" >&2; exit 2; }; done

token=${FORGEJO_TOKEN:-$(op read "$FORGEJO_TOKEN_REF")}
api="$FORGEJO_URL/api/v1/repos/$repo/issues/$number"

lines=
for f in "$@"; do
	url=$(curl -fsS -H "Authorization: token $token" -F "attachment=@$f" "$api/assets" | jq -r .browser_download_url)
	lines+=$(markdown "$(basename "$f")" "$url")$'\n'
done

body=$lines
[ -z "$text" ] || body="$text"$'\n\n'"$lines"
jq -n --arg body "$body" '{body: $body}' |
	curl -fsS -H "Authorization: token $token" -H 'Content-Type: application/json' -d @- "$api/comments" |
	jq -r .html_url
