#!/usr/bin/env bash
# The `ai-e2e` browser instance the agents drive: Chrome Canary on a data
# directory of its own. What it is for is shared/.agents/rules/browser-automation.md,
# why it is built this way is shared/.agents/caveats/browser-automation.md.
#
# usage: ai-e2e.sh start       start it, unless it is running
#        ai-e2e.sh device-id   the Claude extension's bridge id inside it
#        ai-e2e.sh focus save|restore   hooks around a browser tool call
set -eu

dir="$HOME/.chrome-ai-e2e"
canary=com.google.Chrome.canary
# The app I was in when a browser tool call started, one file per call, so
# parallel calls and other sessions do not overwrite each other's.
focus_dir="${TMPDIR:-/tmp}/ai-e2e-focus"

frontmost() {
	lsappinfo info -only bundleid "$(lsappinfo front)" 2>/dev/null |
		sed -n 's/.*"\([^"]*\)"$/\1/p'
}

case "${1:-}" in
start)
	if pgrep -f "user-data-dir=$dir" >/dev/null; then echo running; exit 0; fi
	# The port is what the chrome-devtools MCP server attaches to; Chrome only
	# opens one on a data directory that is not the default.
	flags=(--user-data-dir="$dir" --restore-last-session --remote-debugging-port=9222)
	if [ "$(uname)" = Darwin ]; then
		# The built-in display as "left top width height", empty without a
		# second screen, so the window never opens on the one I work on.
		geometry=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); var s = $.NSScreen.screens,
			main = s.objectAtIndex(0).frame, out = "";
			for (var i = 0; i < s.count; i++) { var sc = s.objectAtIndex(i), f = sc.frame;
				if (s.count > 1 && /Built-in/.test(ObjC.unwrap(sc.localizedName)))
					out = [f.origin.x, main.size.height - (f.origin.y + f.size.height),
						f.size.width, f.size.height].join(" "); }
			out')
		if [ -n "$geometry" ]; then
			read -r left top width height <<<"$geometry"
			flags+=(--window-position="$left,$top" --window-size="$width,$height")
		fi
		# -g: start behind the app I am in.
		open -gna "Google Chrome Canary" --args "${flags[@]}"
	else
		# Detached on purpose: the instance outlives the session that started it.
		# ponytail: no window position on Linux - Wayland ignores it; read the
		# eDP output of `xrandr --listmonitors` if an X11 box needs it.
		setsid -f google-chrome "${flags[@]}" >/dev/null 2>&1
	fi
	;;
device-id)
	# The id belongs to the data directory, so it is read from there every time.
	cat "$dir/Default/Local Extension Settings/fcoeoabgfenejglbffodgkkbkcdhcgfn/"* 2>/dev/null |
		LC_ALL=C grep -a -o 'bridgeDeviceId.\{0,12\}[0-9a-f-]\{36\}' |
		LC_ALL=C grep -a -o '[0-9a-f-]\{36\}' | tail -1 || true
	;;
focus)
	# A browser tool call can raise the instance (chrome-devtools new_page
	# without background: true, seen; take_screenshot selecting a page), and
	# nothing in Chrome turns that off. So a PreToolUse hook remembers the app
	# in front and a PostToolUse (or PostToolUseFailure) hook gives it back.
	# ponytail: macOS only; on Linux the window manager decides.
	[ "$(uname)" = Darwin ] || exit 0
	call=$(sed -n 's/.*"tool_use_id" *: *"\([A-Za-z0-9_-]*\)".*/\1/p' | head -1)
	[ -n "$call" ] || exit 0
	file="$focus_dir/$call"
	case "${2:-}" in
	save)
		app=$(frontmost)
		# In front already means I am watching it: leave the focus alone after.
		[ -n "$app" ] && [ "$app" != "$canary" ] || exit 0
		mkdir -p "$focus_dir" && echo "$app" >"$file"
		;;
	restore)
		[ -s "$file" ] || exit 0
		app=$(cat "$file")
		rm -f "$file"
		# Only an app still running: open -b would relaunch one I quit meanwhile.
		if [ "$(frontmost)" = "$canary" ] && [ -n "$(lsappinfo find bundleid="$app")" ]; then
			open -b "$app"
		fi
		;;
	*) sed -n '6,8p' "$0" >&2; exit 2 ;;
	esac
	exit 0
	;;
*)
	sed -n '6,8p' "$0" >&2
	exit 2
	;;
esac
