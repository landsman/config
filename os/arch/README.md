# Omarchy / Arch userland

The Hyprland side of whichever machine boots Arch — currently only the
[T480](../../devices/t480). Stowed into `$HOME` by `make stow` when
`/etc/os-release` reports `arch`.

| Path | What |
|------|------|
| `.config/hypr/` | Monitors, input, window rules |
| `.config/hyprmon/profiles/` | Saved monitor layouts for [hyprmon](https://github.com/erans/hyprmon) |
| `.config/omarchy/plugins/landsman.power/` | The power panel, patched to count both T480 batteries — temporary, see below |
| `install-plugins.sh` | Every shell plugin this install runs, as a list `make omarchy` runs — not stowed |
| `patches/kb.system-pulse.patch` | Separators and GB in the System Pulse bar widget — applied by that script, not stowed |
| [`CAVEATS.md`](CAVEATS.md) | What bites on Omarchy and is not fixed here: the "lockscreen app died" flash on wake. Not stowed |
| `patches/landsman.dock.patch` | App names in a tooltip over the dock, applied by that script to a copy of the packaged dock |

## Shell plugins: `make omarchy`

Which plugins are in the bar, and how each got there, is
[`install-plugins.sh`](install-plugins.sh) — a list at the bottom, one line per
step: add from git pinned to a commit, apply its patch from `patches/`, enable
with a placement, set a widget setting. Run it after `make stow`, since
`landsman.power` is stowed files. Re-running is safe; it does only what is
missing, then always restarts the shell, because an edit to a stowed plugin
changes nothing the script can see and a plugin reload can keep the old code.

Adding a plugin is a line in that list, not a step in this README. Updating one
is bumping its commit there and re-running — not `omarchy plugin update`, which
would move it off the commit its patch was made against.

## Power panel: both batteries, cherry-picked

The packaged `omarchy-battery-status` reads only the first battery UPower lists,
so on the T480 the power panel shows the internal 22 Wh BAT0 — 100 %, 0 W — while
the external BAT1 charges. The bar icon is right; only the panel is wrong.

The fix is [omacom/omarchy#6845](https://github.com/omacom/omarchy/pull/6845),
still open. Its script is cherry-picked at `cbe0705` into a clone of the power
plugin (`omarchy plugin clone omarchy.power`), and one line of `Panel.qml` runs
that copy instead of the one on `PATH` — which cannot be shadowed, the shell puts
`/usr/share/omarchy/bin` first. Verified on Omarchy 4.0.3: 79 Wh, cycles 42 / 79.

The clone is a fork of the whole widget, so upstream changes to the panel stop
arriving while it is in use. **Once #6845 ships, delete this directory** and set
the bar entry in `~/.config/omarchy/shell.json` back to `omarchy.power`, and drop
its two lines from `install-plugins.sh`. On a fresh install, stowing the files is
not enough — `make omarchy` points the bar at `landsman.power`.

The panel also lists each battery: charge, Wh, draw, status and cycles, from the
`pack` lines the local script adds to `--shell`. #6845 does not carry that, so
deleting the clone loses the breakdown. It takes those lines and that section of
`Panel.qml` upstream, or a clone kept for them alone.

## System Pulse: separators and GB, patched

[System Pulse](https://github.com/KabirBhattarai/omarchy-system-pulse) shows
CPU, memory and temperature in the bar, refreshing every 2 s. Upstream joins the
label with a hard-coded space and writes memory as `10.4G`; the patch adds a
`separator` setting (default a space, so unset it looks as upstream) and spells
memory as GB — the bar reads `17% · 10.1GB · 47°`.

The plugin is a git clone that `omarchy plugin add` owns, so the patch is kept
here and applied on top rather than stowed over it — by `make omarchy`, which
also sets `"separator": " · "` on the widget and restarts the shell, because a
plugin reload alone kept the old label. Made against `d12eb18`, the commit the
list pins.

## Dock: a tooltip with the app's name

The packaged dock shows icons only. [omacom/omarchy#22639](https://github.com/omacom/omarchy/pull/22639)
adds a tooltip but is still open, so `make omarchy` copies the packaged dock to
`landsman.dock`, applies `patches/landsman.dock.patch` and enables it, which turns
`omarchy.dock` off. The copy is generated, so change the patch, not the copy.

Half of the patch is there because a cloned dock gets neither its settings nor the
app library from the shell
([#22137](https://github.com/omacom/omarchy/issues/22137),
[#22164](https://github.com/omacom/omarchy/pull/22164)): it reads `shell.json` and
runs a library itself. What is still lost is the "Launching…" message for an app
that takes over two seconds to open.

**Run `make omarchy` after an Omarchy update**, or the dock stays at the version it
was copied from. If the patch no longer fits, the script says so and keeps the old
copy. Once #22639 ships, run `omarchy plugin disable landsman.dock`, which brings
the packaged dock back, then delete the copy, the patch and its two lines in
`install-plugins.sh`.

## SSH over the tailnet: `make sshd`

So Rex and `ssh` on the Mac can reach this install (`rex -S t480-omarchy ...`).
The script is shared with the Mac and lives in [`bin/sshd`](../../bin/sshd/README.md).

## Packages

[`install-apps.sh`](install-apps.sh) installs these, because the `Brewfile`
cannot: the monitor tool is Linux-only and the GUI apps and `op` are ones
Homebrew ships only as macOS casks, and all of them are AUR builds, which Homebrew has no equivalent
of. `make apps` runs it right after `brew bundle`, the same `os/$ID` detection
that picks the stow package.

| App | Package | Source |
|-----|---------|--------|
| Claude Desktop | `claude-desktop` | AUR — repackages Anthropic's official `.deb`, see below |
| hyprmon | `hyprmon-bin` | AUR — monitor-manager TUI; the stowed `.config/hyprmon/profiles` are its config |
| 1Password | `1password` | AUR — 1Password's own tarball, signature checked, see below |
| 1Password CLI | `1password-cli` | AUR — `op`, 1Password's own zip, signature checked, see below |
| Rex | `rex` | Rex's own pacman repo, key pinned, see below |

Unlike the [Kubuntu installer](../ubuntu/README.md) this adds no apt repo and
pins no key: an AUR package is built from a PKGBUILD by `makepkg`, so the trust
is in the recipe and its maintainer, not a signing fingerprint — there is
nothing fetched to pin. `yay` also runs as your user and calls `sudo` itself for
the pacman half, so the script never elevates, the opposite of the apt one. It
needs an AUR helper on `PATH` — Omarchy ships `yay` — and stops with a clear
message on a box without one. [`install-apps.test.sh`](install-apps.test.sh)
stubs `yay` and `pacman`, so it runs on any machine and `make qa` includes it.

The two 1Password packages are the exception to "nothing to pin": both
PKGBUILDs list `validpgpkeys=('3FEF9748469ADBE15DA7CA80AC2D62742012EA22')`, the
same fingerprint the Kubuntu installer pins, and `makepkg` refuses a download
whose signature does not verify against it. The pin lives in the recipe, not in
this repo, so it is worth a glance when the AUR maintainer changes. Omarchy
offers the same two packages from its menu (`omarchy-install-service-1password`,
which also adds the Chromium extension); on a box where that already ran, the
installed check above skips them.

`claude-desktop` is the AUR counterpart to the Kubuntu row — same app, a
different route to it. The Kubuntu side takes
[`aaddrick/claude-desktop-debian`](../ubuntu/README.md) for its launcher,
`--doctor` and KDE focus fix; Arch has no such wrapper to take — that project's
AUR package (`claude-desktop-appimage`) was delisted 2026-08-01 — so this is the
plainer `aur/claude-desktop`, which unpacks Anthropic's official `.deb` straight
from `downloads.claude.ai` for pacman. Closer to first-party than the Kubuntu
choice, then, but without the wrapper's Wayland and launcher extras. `yay -Syu`
keeps it current like any AUR package. If those Hyprland Wayland fixes turn out
to matter, the wrapper's AppImage is the fallback — a hand-download with no repo
behind it, so it stays out until it earns its place, the same bar the root
[README](../../README.md) sets for every other hand-download.

Rex is the one package not from the AUR: it comes from Rex's pacman repo,
`/etc/pacman.d/rex.conf`, included from `/etc/pacman.conf`, with its key
added to pacman's keyring only when its fingerprint is the one pinned in the
script. Omarchy cancels `pacman -Syu`, so the script refreshes only the rex
package list and installs `rex` alone, as Rex's own install script does there;
`omarchy update` keeps it current after that. `omarchy refresh pacman` and
`omarchy channel set` rewrite `pacman.conf` and drop the Include, so every run
checks for it and puts it back. No server runs as a service; an `ssh://`
connection from Rex on the Mac starts one.

Everything portable — the CLI tooling shared with the Mac — is in the
[`Brewfile`](../../Brewfile) instead, installed by `make apps`.
