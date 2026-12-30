#!/usr/bin/env bash
# The daily `make audit` nobody has to remember: a macOS notification when
# something new is vulnerable. Run by the local.audit-notify LaunchAgent.
#
#   notify.sh          run check.sh, notify about what was not reported before
#
# Homebrew's app is opened, in the background, only when `brew upgrade` has a
# newer version: with no fix there is nothing to do in it. A finding is new
# when its formula and id were not in the last answer, or when an upgrade
# turned up for it since. A check that failed is reported once, until it works
# again: silence has to mean "nothing new", not "could not look".
#
# SEVERITY is check.sh's. Exit 0: checked, and anything new was shown.
# Exit 1: the check failed, or the notification did.
set -euo pipefail

# launchd's PATH has no Homebrew. macOS ships jq itself since 15.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
here=$(cd "$(dirname "$0")" && pwd)
state=${XDG_STATE_HOME:-$HOME/.local/state}/audit-notify
app="$state/Homebrew audit.app"
icon=${AUDIT_ICON:-/Applications/Homebrew.app/Contents/Resources/AppIcon.icns}
work=$(mktemp -d "${TMPDIR:-/tmp}/audit-notify.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$state"
touch "$state/seen"

# An app with Homebrew's icon to notify from. Built here, not committed: the icon
# is theirs, and it is one file of ours plus what macOS ships. Built once, as
# macOS ties the permission to notify to this exact copy.
build_app() {
	[ -f "$icon" ] || return 1
	local new="$work/Homebrew audit.app" plist
	plist="$new/Contents/Info.plist"
	osacompile -o "$new" "$here/notifier.applescript" &&
		cp "$icon" "$new/Contents/Resources/applet.icns" &&
		# Either of these would win over applet.icns.
		rm -f "$new/Contents/Resources/Assets.car" &&
		{ plutil -remove CFBundleIconName "$plist" >/dev/null 2>&1 || true; } &&
		plutil -replace CFBundleIdentifier -string local.audit-notify "$plist" &&
		plutil -replace LSUIElement -bool true "$plist" &&
		codesign --force -s - "$new" &&
		mv "$new" "$app"
}

# The text travels as arguments or environment, never inside AppleScript source.
plain() { # title, text
	osascript -e 'on run argv' \
		-e 'display notification (item 2 of argv) with title (item 1 of argv)' \
		-e 'end run' -- "$1" "$2" >/dev/null
}

# From the app when there is one, else from osascript, with its generic icon.
# The run that builds the app does both: macOS asks whether the app may notify,
# and drops what it sends until somebody says yes.
notify() { # title, text
	if [ ! -d "$app" ]; then
		build_app || echo "no app with Homebrew's icon, notifying without it"
		plain "$1" "$2" || return 1
		[ -d "$app" ] || return 0
	fi
	open -g --env AUDIT_TITLE="$1" --env AUDIT_TEXT="$2" "$app" || plain "$1" "$2"
}

# check.sh's records as "formula <tab> id <tab> fix", one per vulnerability.
flatten() {
	awk -F '\t' -v OFS='\t' '$1 == "F" { name = $2; fix = $4 } $1 == "V" { print name, $2, fix }' "$1" | sort -u
}

unreported() { # seen, current
	awk -F '\t' 'FILENAME == ARGV[1] { pair[$1 FS $2]; line[$0]; next }
		!(($1 FS $2) in pair) || ($3 == "upgrade" && !($0 in line))' "$1" "$2"
}

echo "== $(date '+%F %T')"
rc=0
AUDIT_RECORDS="$work/records" "$here/check.sh" || rc=$?

if [ "$rc" != 0 ] && [ ! -s "$work/records" ]; then
	[ -e "$state/failed" ] || notify "Homebrew audit could not run" "Run 'make audit' in the config repo to see why."
	touch "$state/failed"
	exit 1
fi
rm -f "$state/failed"

touch "$work/records"
flatten "$work/records" >"$work/current"
unreported "$state/seen" "$work/current" >"$work/new"

if [ -s "$work/new" ]; then
	count=$(wc -l <"$work/new" | tr -d ' ')
	names=$(cut -f 1 "$work/new" | sort -u | paste -sd , - | sed 's/,/, /g')
	if grep -q $'\tupgrade$' "$work/new"; then
		notify "New Homebrew vulnerabilities: $count" "$names. An upgrade is available."
		open -g -a Homebrew || echo "Homebrew.app did not open"
	else
		notify "New Homebrew vulnerabilities: $count" "$names. No upgrade yet."
	fi
fi
# Last, so a notification that failed is tried again tomorrow.
mv "$work/current" "$state/seen"
