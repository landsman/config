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
# It reaches curl through a file descriptor, never its argv, where `ps` shows it.
set -euo pipefail

FORGEJO_URL=${FORGEJO_URL:-https://git.insuit.cz}
FORGEJO_TOKEN_REF=${FORGEJO_TOKEN_REF:-op://Private/Forgejo attachments token/credential}
usage="usage: attach.sh <owner>/<repo> <number> [-m <text>] <file>..."

refuse() {
	echo "attach.sh: $*" >&2
	exit 2
}

# An image shows inline; anything else (a recording) is a link, since Forgejo's
# Markdown does not play a video from an attachment URL. The name is escaped, so
# a `]` in it cannot close the label and turn the rest into a link of its own.
markdown() {
	local name=$1 url=$2 label
	label=$(printf %s "$name" | sed 's/[][\\]/\\&/g')
	case $(printf %s "$name" | tr "[:upper:]" "[:lower:]") in
		*.png | *.jpg | *.jpeg | *.gif | *.webp) printf '![%s](%s)\n' "$label" "$url" ;;
		*) printf '[%s](%s)\n' "$label" "$url" ;;
	esac
}

# curl -F reads `;`, `,` and a leading `<` in a bare path as its own syntax;
# inside double quotes only `"` and `\` need escaping.
form_file() {
	local path=${1//\\/\\\\}
	printf 'attachment=@"%s"' "${path//\"/\\\"}"
}

if [ "${1:-}" = markdown ]; then
	markdown "${2:?name}" "${3:?url}"
	exit 0
fi

repo=${1:?$usage}
number=${2:?$usage}
shift 2
text=
if [ "${1:-}" = -m ]; then
	text=${2:?-m needs a text}
	shift 2
fi

# Both go into the URL the token is sent to, so `..` or a `/` must not steer it.
[[ $repo =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ && $repo != *..* ]] || refuse "not an <owner>/<repo>: $repo"
[[ $number =~ ^[0-9]+$ ]] || refuse "not an issue number: $number"
[[ $FORGEJO_URL == https://* ]] || refuse "FORGEJO_URL must be https, the token goes there: $FORGEJO_URL"
[ $# -gt 0 ] || refuse "no files to attach"
for f in "$@"; do
	[ "$f" != -m ] || refuse "-m goes before the files: $usage"
	[ -f "$f" ] || refuse "no such file: $f"
done

token=${FORGEJO_TOKEN:-$(op read "$FORGEJO_TOKEN_REF")}
api="$FORGEJO_URL/api/v1/repos/$repo/issues/$number"

# --fail-with-body keeps Forgejo's reason (a type not allowed, too large) for the
# error, where -f would leave only the status.
request() {
	curl -sS --fail-with-body -H @<(printf 'Authorization: token %s\n' "$token") "$@"
}

lines=
uploaded=
for f in "$@"; do
	if ! response=$(request -F "$(form_file "$f")" "$api/assets") ||
		! url=$(jq -er .browser_download_url <<<"$response"); then
		echo "attach.sh: upload failed: $f: $response" >&2
		[ -z "$uploaded" ] || printf 'attach.sh: already attached, no comment posted, a rerun uploads them again:\n%s' "$uploaded" >&2
		exit 1
	fi
	uploaded+="  $url"$'\n'
	lines+=$(markdown "$(basename "$f")" "$url")$'\n'
done

body=$lines
[ -z "$text" ] || body="$text"$'\n\n'"$lines"
if ! response=$(jq -n --arg body "$body" '{body: $body}' |
	request -H 'Content-Type: application/json' -d @- "$api/comments") ||
	! jq -er .html_url <<<"$response"; then
	printf 'attach.sh: comment failed: %s\nattach.sh: attached without a comment:\n%s' "$response" "$uploaded" >&2
	exit 1
fi
