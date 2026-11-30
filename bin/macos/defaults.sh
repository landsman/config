#!/usr/bin/env bash
# Apply the macOS settings this repo owns — the System Settings panes that stow
# cannot reach, because macOS keeps them in `defaults`, not in dotfiles.
#
# A script and not a stow package: the plists under ~/Library/Preferences are
# binary, rewritten by cfprefsd whenever it feels like it, and full of per-machine
# noise (window frames, analytics stamps, Dock icon bookmarks). Symlinking one
# into git would track that noise and lose the settings. So only the keys listed
# here are written, and everything else is left as the machine has it.
#
# To add a setting: change it in System Settings, then diff what moved —
#   defaults read > /tmp/before   # …click the thing…   defaults read > /tmp/after
#   diff /tmp/before /tmp/after
# and paste the key here with its type from `defaults read-type <domain> <key>`.
#
# usage: defaults.sh [--dry-run]
set -eu

# Machine-local values that must not be committed, such as MAIL_FROM.
# ponytail: sourced as shell, so .env is trusted like any script in the repo.
env="$(cd "$(dirname "$0")/../.." && pwd)/.env"
# shellcheck source=/dev/null
[ ! -f "$env" ] || { set -a; . "$env"; set +a; }

[ "${1:-}" != "--dry-run" ] || DRY_RUN=1
: "${DRY_RUN:=}"
written=0   # counted by the helpers below, so the closing line can say how many

# ponytail: one helper, one line per setting. No apply/verify/rollback layer —
# `defaults write` is already idempotent, and the diff above is the review.
# --dry-run always quotes the key, including the ones that need no quoting: the
# line stays copy-pasteable, and the test can pull the key back out of it with
# one pattern instead of guessing where a key with spaces ends.
w() {
	written=$((written + 1))
	if [ -n "$DRY_RUN" ]; then printf "defaults write %s '%s' %s\n" "$1" "$2" "${*:3}"
	else defaults write "$@"; fi
}

# The -currentHost twin: same keys, but a per-machine plist under ByHost, which
# is where the window server and Control Center actually read some of them from.
wh() {
	written=$((written + 1))
	if [ -n "$DRY_RUN" ]; then printf "defaults -currentHost write %s '%s' %s\n" "$1" "$2" "${*:3}"
	else defaults -currentHost write "$@"; fi
}

#
# Menu bar — what is in it, and in what order
#
# The positions are pixels from the right edge of the screen, so a wider display
# spreads them out rather than reordering them; the order is what these encode.
# BentoBox-0 is the Control Center icon itself.
w com.apple.controlcenter "NSStatusItem Preferred Position Battery"    -float 294
w com.apple.controlcenter "NSStatusItem Preferred Position Sound"      -float 355
w com.apple.controlcenter "NSStatusItem Preferred Position WiFi"       -float 336
w com.apple.controlcenter "NSStatusItem Preferred Position BentoBox-0" -float 124
w com.apple.controlcenter "NSStatusItem VisibleCC Battery"    -bool true
w com.apple.controlcenter "NSStatusItem VisibleCC Sound"      -bool true
w com.apple.controlcenter "NSStatusItem VisibleCC WiFi"       -bool true
w com.apple.controlcenter "NSStatusItem VisibleCC Clock"      -bool true
w com.apple.controlcenter "NSStatusItem VisibleCC BentoBox-0" -bool true

# The modules themselves, which live per-host rather than in the domain above.
# 8 = in Control Center only, 16 = in the menu bar too, 2 = show while active,
# 0 = off. Anything not listed keeps whatever the machine has.
wh com.apple.controlcenter Sound            -int 16
wh com.apple.controlcenter ScreenMirroring  -int 2
wh com.apple.controlcenter NowPlaying       -int 8
wh com.apple.controlcenter FocusModes       -int 8
wh com.apple.controlcenter KeyboardBrightness -int 8
wh com.apple.controlcenter Spotlight        -int 8
wh com.apple.controlcenter VoiceControl     -int 8
wh com.apple.controlcenter Timer            -int 0

# The clock: day of the week, 12-hour, no date.
w com.apple.menuextra.clock ShowDayOfWeek -bool true
w com.apple.menuextra.clock ShowAMPM      -bool true
w com.apple.menuextra.clock ShowDate      -bool false

#
# Dock
#
w com.apple.dock tilesize                 -float 47
w com.apple.dock mineffect                -string scale
w com.apple.dock "minimize-to-application" -bool true
w com.apple.dock launchanim               -bool false
w com.apple.dock "show-recents"           -bool false
# Bottom-right hot corner: 14 = Quick Note. The modifier is written too — left
# unset it is nil rather than 0, and the corner then needs a held key.
w com.apple.dock "wvous-br-corner"   -int 14
w com.apple.dock "wvous-br-modifier" -int 0

#
# Window tiling and Stage Manager
#
# No gap between tiled windows — the margin is the whole reason macOS tiling
# looks worse than a real tiler.
w com.apple.WindowManager EnableTiledWindowMargins -bool false
# Clicking the wallpaper reveals the desktop only in Stage Manager, not always.
w com.apple.WindowManager HideDesktop -bool true
w com.apple.WindowManager AutoHide -bool true
w com.apple.WindowManager AppWindowGroupingBehavior -int 1

#
# Finder
#
w com.apple.finder AppleShowAllFiles -bool true
w NSGlobalDomain AppleShowAllExtensions -bool true
w com.apple.finder FXPreferredViewStyle -string Nlsv   # list view
w com.apple.finder NewWindowTarget      -string PfAF   # new window opens All Files
w com.apple.finder "_FXSortFoldersFirst" -bool true
w com.apple.finder ShowRecentTags -bool false
# On the desktop: mounted volumes yes, the internal disk no.
w com.apple.finder ShowExternalHardDrivesOnDesktop -bool true
w com.apple.finder ShowRemovableMediaOnDesktop     -bool true
w com.apple.finder ShowMountedServersOnDesktop     -bool true
w com.apple.finder ShowHardDrivesOnDesktop         -bool false

#
# Mail
#
# Settings > Composing > "Send new messages from", pinned instead of "Automatically
# select best account". The value is "Full Name <address>" and should match an
# account in Mail, so on a fresh install it means something once that account
# is signed in. The key is absent while the setting is on automatic, so the
# usual before/after diff has nothing to show until it is changed. The name
# comes from Mail's own binary (`strings Mail.app/Contents/MacOS/Mail`).
# Mail is not restarted below: it reads this at its next launch, and killing it
# mid-draft costs more than waiting.
# The address comes from MAIL_FROM in the repo's untracked .env (see
# .env.example), so it stays out of this public repo. Unset, Mail keeps
# choosing the account itself.
# Mail mirrors it into com.apple.mail-shared on launch; both are written so a
# fresh install does not depend on which one it reads first.
if [ -n "${MAIL_FROM:-}" ]; then
	w com.apple.mail        NewMessageFromAddress -string "$MAIL_FROM"
	w com.apple.mail-shared NewMessageFromAddress -string "$MAIL_FROM"
fi
# Composing > "Add link previews": off, a pasted URL stays a URL.
w com.apple.mail AddLinkPreviews -bool false
# Silent: no sound for new mail, and none for sending or fetching either.
w com.apple.mail PlayMailSounds       -bool false
w com.apple.mail NewMessagesSoundName -string ""
# Fonts & Colors: message font Helvetica 13, message list Helvetica 11. The list
# font is an archived NSFont, so it goes in as raw bytes. To change it, pick the
# font in Mail, then dump it again:
#   defaults export com.apple.mail - | plutil -extract MessageListFont raw -o - - | base64 -d | xxd -p | tr -d '\n'
w com.apple.mail NSFont     -string Helvetica
w com.apple.mail NSFontSize -string 13   # a string, as Mail itself writes it
w com.apple.mail MessageListFont -data 62706c6973743030d4010203040506070a582476657273696f6e592461726368697665725424746f7058246f626a6563747312000186a05f100f4e534b657965644172636869766572d1080954726f6f748001a40b0c151655246e756c6cd40d0e0f1011121314564e5353697a65584e5366466c616773564e534e616d655624636c6173732340260000000000001010800280035948656c766574696361d21718191a5a24636c6173736e616d655824636c6173736573564e53466f6e74a2191b584e534f626a65637408111a24293237494c5153585e676e777e858e9092949ea3aeb7bec10000000000000101000000000000001c000000000000000000000000000000ca

# The rest of what the panes show, written even where it matches Apple's default
# today, so a changed default in a macOS update does not change Mail.
w com.apple.mail PollTime -int -1                                         # General > check: automatically
w com.apple.mail NumberOfSnippetLines -int 2                              # Viewing > list preview
w com.apple.mail ShouldShowUnreadMessagesInBold -bool false               # Viewing
w com.apple.mail SpellCheckingBehavior -string InlineSpellCheckingEnabled # Composing > as I type
# Mail keeps these three in a separate domain of its own, com.apple.mail-shared.
w com.apple.mail-shared AddressDisplayMode -int 0                 # Viewing > Use Smart Addresses: off
w com.apple.mail-shared ExpandPrivateAliases -bool true           # Composing > show all group member addresses
w com.apple.mail-shared AlertForNonmatchingDomains -bool false    # Composing > mark addresses not ending with

# General > search all mailboxes: include Trash. Off by default.
w com.apple.mail IndexTrash -bool true

# These two are in Mail's group container, which `defaults` reaches only by path.
mailgroup="$HOME/Library/Group Containers/group.com.apple.mail/Library/Preferences/group.com.apple.mail"
# Viewing > "Summarize Message Previews": off.
w "$mailgroup" DisableAutomaticMessageSummarization -bool true
# The whole Privacy pane as one bitmask: Protect Mail Activity off, Hide IP
# Address on, Block All Remote Content off. 9 is what the pane wrote for that
# combination; the individual bits are not decoded.
w "$mailgroup" LoadRemoteContent-v2 -int 9

#
# System-wide
#
w NSGlobalDomain "com.apple.swipescrolldirection" -bool false   # not "natural"
w NSGlobalDomain AppleInterfaceStyleSwitchesAutomatically -bool true   # light/dark by time
w NSGlobalDomain AppleMiniaturizeOnDoubleClick -bool false
w NSGlobalDomain AppleWindowTabbingMode -string always
w NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false
w NSGlobalDomain NSSmartReplyEnabled -bool false

# Czech habits on a US system: metric, Celsius, Monday first, dd.MM.y.
w NSGlobalDomain AppleMetricUnits      -bool true
w NSGlobalDomain AppleMeasurementUnits -string Centimeters
w NSGlobalDomain AppleTemperatureUnit  -string Celsius
w NSGlobalDomain AppleFirstWeekday          -dict gregorian 2
w NSGlobalDomain AppleICUDateFormatStrings  -dict 1 "dd.MM.y"

#
# Trackpad — tap to click, on the built-in and on a paired Magic Trackpad
#
w com.apple.AppleMultitouchTrackpad Clicking -bool true
w com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true
# The per-host twin of the same setting; without it the tap stops working after
# a logout, because this is the one the window server actually reads.
wh NSGlobalDomain "com.apple.mouse.tapBehavior" -int 1

#
# Privacy
#
w com.apple.AdLib allowApplePersonalizedAdvertising -bool false
w com.apple.assistant.support "Dictation Auto Punctuation Enabled" -bool false

# "Help Apple Improve Search" in System Settings > Spotlight — the Safari, Siri,
# Spotlight and Lookup queries Apple would otherwise collect. 2 is opted out;
# the key is simply absent until the switch is touched, which is what makes
# opted *in* the default. An integer and not a bool, and this is the value the
# switch itself wrote — it appeared in `defaults read` the moment it went dark.
w com.apple.assistant.support "Search Queries Data Sharing Status" -int 2

#
# Spotlight — what is allowed to show up in results
#
# One array, and its name lies: `EnabledPreferenceRules` lists what is turned
# *off*. Every entry is a row switched off in System Settings > Spotlight, and
# a row left at Apple's default is simply absent. Verified by diffing
# `defaults read` across a flip of the Files and Folders switches — both
# appeared in this array the moment they went dark.
#
# So this is written as one array and not per row: the whole list is the state,
# and `-array` replaces it. Adding a row here means turning it off.
#
# This is a *results* filter and nothing more. `mds` keeps indexing every file
# either way — a probe file dropped in ~/projects with Files and Folders both
# off was still in `mdfind` twenty seconds later. Stopping the indexer is
# `make macos-spotlight-off`, which is a different decision and a separate
# target.
w com.apple.Spotlight EnabledPreferenceRules -array \
	"Custom.relatedContents" \
	"com.apple.iBooksX" "com.apple.calculator" "com.apple.iCal" "com.apple.clock" \
	"com.apple.AddressBook" "com.apple.Dictionary" "com.apple.FaceTime" \
	"com.apple.Numbers" "com.apple.Pages" "com.apple.mobilephone" \
	"com.apple.Photos" "com.apple.podcasts" "com.apple.tips" \
	"net.whatsapp.WhatsApp" \
	"System.files" "System.folders" "System.iphoneApps"

#
# Keyboard layouts — Czech and U.S., plus the emoji picker
#
# An array of dicts, so it goes in as an old-style plist literal rather than as
# one key per value. The IDs are Apple's, and the string/integer split is theirs
# too: it is what `defaults read` shows, and the layout is not found if it is
# normalised. The order here is the order in the input menu.
w com.apple.HIToolbox AppleEnabledInputSources -array \
	'{ InputSourceKind = "Keyboard Layout"; "KeyboardLayout ID" = "-14193"; "KeyboardLayout Name" = Czech; }' \
	'{ InputSourceKind = "Keyboard Layout"; "KeyboardLayout ID" = 0; "KeyboardLayout Name" = "U.S."; }' \
	'{ "Bundle ID" = "com.apple.CharacterPaletteIM"; InputSourceKind = "Non Keyboard Input Method"; }'

#
# Keyboard shortcuts — 17 of the 21 system ones are off
#
# A whole domain, not a key list: the shortcuts are one nested dict of numeric
# IDs, and 17 `defaults write ... -dict-add` lines would be less readable than
# the plist itself. Exported as XML, so a change to it shows up as a diff:
#   defaults export com.apple.symbolichotkeys bin/macos/symbolichotkeys.plist
#   plutil -convert xml1 bin/macos/symbolichotkeys.plist
# `import` replaces the domain outright, which is the intent — the domain holds
# nothing but these shortcuts.
hotkeys="$(cd "$(dirname "$0")" && pwd)/symbolichotkeys.plist"
if [ -n "$DRY_RUN" ]; then
	echo "defaults import com.apple.symbolichotkeys $hotkeys"
else
	defaults import com.apple.symbolichotkeys "$hotkeys"
fi

#
# Rex — what Settings sets, which init.lua cannot
#
# The keys under Workspace.* are the Appearance and Workspace panes. Left out on
# purpose: window frames, the last focused session, agent activity and the
# server's cached socket, all of them state Rex rewrites by itself. Rex reads
# these at launch and is not restarted here, because that ends every session.
w com.superlogical.rex Workspace.darkThemeID       -string merino-dark
w com.superlogical.rex Workspace.lightThemeID      -string merino-light
w com.superlogical.rex Workspace.terminalFontName  -string "JetBrainsMonoNL Nerd Font Mono"
w com.superlogical.rex Workspace.terminalFontPointSize -float 13
w com.superlogical.rex Workspace.tabStyle          -string vertical
w com.superlogical.rex Workspace.tabBarEdge        -string bottom
w com.superlogical.rex Workspace.tabIconTintMode   -string off
w com.superlogical.rex Workspace.sidebarPosition   -string left
w com.superlogical.rex Workspace.sidebarCollapsed  -bool false
w com.superlogical.rex Workspace.sidebarShowsActivity   -bool false
w com.superlogical.rex Workspace.sidebarShowsNavigation -bool false
w com.superlogical.rex Workspace.sidebarTextPointSize   -float 14
w com.superlogical.rex Workspace.paneDensity       -string comfortable
w com.superlogical.rex Workspace.inactivePaneFadeMode -string both
w com.superlogical.rex Workspace.usesStandardInactiveWindowPaneStyles -bool true
w com.superlogical.rex Workspace.activityGrouping  -string priority
w com.superlogical.rex Workspace.appIconVisibility -string dockOnly
w com.superlogical.rex rex.agents.names-sessions   -bool true

[ -n "$DRY_RUN" ] && exit 0

# Otty: "Don't Show Again" on its Claude Code integration prompt. The hooks are
# installed, through bin/agents/otty-hook.sh, but Otty only recognises its own
# path in settings.json and keeps offering an installer that replaces the
# stowed symlink with a copy. Merged with jq, so other dismissals stay. Keyed
# on the app, not its support folder: that only appears on first launch, which
# on a fresh Mac comes after `make macos`.
otty="$HOME/Library/Application Support/io.appmakes.otty"
if [ -d /Applications/Otty.app ]; then
	mkdir -p "$otty"
	f="$otty/integration-warnings.json"
	{ cat "$f" 2>/dev/null || echo '{}'; } \
		| jq -c '.pillDismissed = ((.pillDismissed // []) + ["claude"] | unique) | .settingsIgnored //= []' > "$f.tmp"
	mv "$f.tmp" "$f"
fi

# cfprefsd caches writes, and these apps only read at launch.
killall Dock Finder SystemUIServer ControlCenter 2>/dev/null || true

# The keyboard shortcuts above are read by the window server, which a killall
# cannot reach — without this they arrive at the next login, which is a
# surprising thing for `make macos` to say. This is what System Settings itself
# calls to publish a change. Private, hence the full path and the `|| true`: if
# Apple moves it, the settings are still written and a logout still applies them.
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true

echo "$written settings written (menu bar, Dock, Finder, Mail sender, trackpad, formats, privacy, Spotlight results, Rex) plus the keyboard shortcuts from $(basename "$hotkeys"); Dock, Finder, the menu bar and Control Center restarted, so nothing here waits for a logout"
