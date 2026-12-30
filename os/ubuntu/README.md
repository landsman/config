# Kubuntu userland

The KDE side of whichever machine boots Kubuntu — currently only the
[T480](../../devices/t480). Stowed into `$HOME` by `make stow` when
`/etc/os-release` reports `ubuntu`.

| Path | What |
|------|------|
| `.config/dolphinrc` | Dolphin file manager — see the KConfig caveat in the root README |
| `.config/xdg-desktop-portal/portals.conf` | Which portal backend handles file pickers and screen sharing |

## Packages

[`install-apps.sh`](install-apps.sh) installs these, because the `Brewfile`
cannot — from the vendors' own apt repos, except where the table says otherwise:

| App | Package | Repo |
|-----|---------|------|
| 1Password | `1password` | `downloads.1password.com` — also debsig-signed, see below |
| Sublime Text | `sublime-text` | `download.sublimetext.com` (flat repo) |
| DBeaver CE | `dbeaver-ce` | `dbeaver.io/debs` (flat repo) |
| Docker Engine | `docker-ce` + cli, containerd, buildx, compose | `download.docker.com` |
| Tailscale | `tailscale` | `pkgs.tailscale.com` |
| Google Chrome | `google-chrome-stable` | `dl.google.com/linux/chrome/deb` |
| VS Code | `code` | `packages.microsoft.com/repos/code` — one `stable` suite, not a codename |
| Stripe CLI | `stripe` | `packages.stripe.dev` — one `stable` suite, not a codename |
| Discord | `discord` | **none** — the vendor `.deb`, see below |
| Claude Desktop | `claude-desktop-unofficial` | `pkg.claude-desktop-debian.dev` — a third-party repackage, not Anthropic's own repo, see below |
| Rex | `rex` | `pkgs.superlogical.com/rex/apt`, pinned to priority 1001, see below |
| VLC | `vlc` | **none needed** — in the Ubuntu archive |
| LibreOffice | `libreoffice` | **none needed** — in the Ubuntu archive |
| Telegram | `org.telegram.desktop` | **none** — Flathub, not apt at all, see below |
| Photon Studio | (flatpak bundle) | **none** — Tenzen `.flatpak` direct download, `--user`, see below |

Docker is the *engine*, not Docker Desktop: Desktop for Linux is a hand-download
`.deb` with no repo behind it, and the engine is what
[`lazydocker`](../../Brewfile) actually talks to. Two follow-ups are left to you
on purpose — `usermod -aG docker $USER` (root-equivalent, so it should be a
decision, not a side effect of `make apps`) and `sudo tailscale up`.

The last two rows are the plain case and are here for a reason: both are in the
Ubuntu archive, so neither needs a repo, a key or a pin, and adding any of that
would be machinery bought for nothing. They are in the list only so that one
`make apps` leaves a machine with the apps [the macOS file
associations](../../bin/macos/file-associations.conf) point at — VLC for `.mp4`
and `.m4a`, LibreOffice for `.doc`, `.docx` and `.xlsx`, Chrome for links.

Discord is the one entry with no repo behind it, and it is here deliberately
rather than by oversight. It publishes a `.deb` and nothing else: no apt repo,
no checksum, no detached signature — every candidate URL beside the download
answers 403, which is what that CDN returns for an object that does not exist —
and `discord.com/api/download` redirects to whatever the current version
happens to be, so there would be nothing stable to pin even if a digest were
published. TLS is the only thing vouching for it, which is a genuinely weaker
guarantee than every other row in that table gets. Two consequences worth
knowing: apt will never update it, so `sudo apt-get remove discord` and another
`make apps` is the upgrade path (an outdated client refusing to connect is the
usual prompt), and this exception is per app, not a new rule — the hand-download
apps below stay out.

Claude Desktop is the one row whose repo is not the vendor's own. Anthropic
ships a first-party Linux beta `.deb` from its own apt repo; this row takes
`pkg.claude-desktop-debian.dev` instead — a third party
(`aaddrick/claude-desktop-debian`) that repackages those same official bytes
(the app's `app.asar` is unchanged) and adds a launcher — opt-in Wayland,
GPU-crash recovery, autostart healing — a `--doctor`, and a fix for a KDE focus
bug in the global-hotkey popup. Those Linux-desktop extras are the whole reason
to prefer it over the official beta here; the app itself is identical either
way. Two costs come with it: it is a mirror, so it can lag the official release,
and it is the one repo here that publishes no key fingerprint to verify against
— so the pin is trust-on-first-use frozen (what the key server served, held
constant), weaker than a vendor-documented fingerprint though stronger than
Discord's bare TLS. The swap back to Anthropic's own repo, if the wrapper ever
stops earning its keep, is their base URL and the package name without the
`-unofficial` suffix.

Telegram is the one app that comes from neither apt nor a `.deb`.
`telegram-desktop` was in the Ubuntu archive up to jammy and is gone from noble
onward, and upstream publishes a tarball, a Snap and a Flatpak but no apt repo —
so unlike Discord there is not even a hand-download `.deb` to fall back on.
Flathub is what is left that still updates, which makes this the repo's first
flatpak: the script installs `flatpak` and `plasma-discover-backend-flatpak` from
the archive, adds the Flathub remote and pulls `org.telegram.desktop` system-wide.
The Discover backend is the part worth not skipping — without it a flatpak
updates only from the command line, which is exactly the trap Discord is in.

Flathub's key is pinned like every apt key, by a slightly different route: it
ships inline as one base64 line of `flathub.flatpakrepo` rather than as a
download of its own, so the script decodes it, checks the fingerprint, and then
adds the remote **from the verified local file** rather than from the URL —
`flatpak remote-add <url>` would re-fetch the key and trust whatever came back,
which would leave the pin decorative. The test asserts both halves.

macOS deliberately runs the other client: the [`Brewfile`](../../Brewfile)
installs the `telegram` cask, Telegram's native macOS app, rather than the Qt
`telegram-desktop` that Linux gets. Same account, different build, on purpose.

Photon Studio is the other flatpak, and the opposite kind: not a Flathub app but
a `.flatpak` bundle [Tenzen](https://tenzen.studio/photon/) publishes for direct
download, so there is no remote behind it. That makes it the flatpak twin of the
Discord row — the download API redirects to the current build, so nothing is
pinned and TLS is all that vouches for it, and `flatpak update` never touches a
bundle, so re-running `make apps` after a release is the upgrade path. It is
installed `--user`, as the vendor's own instructions do, which is the one place
this script steps outside root: the apt half re-execs as root, so an `as_user`
helper drops back to `$SUDO_USER` for the install, or it would land in root's
flatpak scope instead of yours. Whether it is already there is `flatpak list`
grepped for the id in your scope, because the bundle ships no stable application
id to match on exactly.

### Rex, pinned over its namesake

Ubuntu's archive has an unrelated Perl tool packaged as `rex`, (R)?ex, at a
version above every Rex release. So the installer writes
`/etc/apt/preferences.d/rex`, the same file Rex's own install script writes:
Rex's origin at priority 1001, any other `rex` at -1. The second record is
what keeps unattended-upgrades, which ignores the first, from swapping the Perl
one in. Only the server and CLI install; none runs as a service, and an
`ssh://` connection from Rex on the Mac starts one, as on
[Windows](../windows/README.md#rex-from-the-mac). If `rex -v` ever prints
(R)?ex, run `apt-cache policy rex` to see which rule outranked the pin.

### Not installable this way

| App | Why |
|-----|-----|
| ChatGPT, Perplexity | No Linux desktop app — macOS and Windows only |
| Figma | Browser only on Linux, no desktop build |
| WhatsApp | No official Linux desktop app |
| Microsoft Teams | Discontinued. `packages.microsoft.com/repos/ms-teams` still resolves, but its `Packages` index is 0 bytes and was last built in Feb 2023 |
| Apple container | Built on macOS's Virtualization framework; Linux runs containers natively, no VM to wrap them in |
| Karabiner-Elements | macOS-only; on Linux, Dolphin already trashes a file on the forward delete key |
| Otty | macOS-only, no Linux build; Ghostty covers the terminal here |
| iTerm2, PowerFlow, Caffeine | macOS-only by nature; Ghostty covers the terminal here, and the Plasma battery applet already has a toggle that blocks sleep |
| LuLu, Dylib Hijack Scanner, WhatsYourSign | Objective-See builds them for macOS only: LuLu on its Network Extension framework, DHS around Mach-O load commands, which Linux binaries do not have, WhatsYourSign as a Finder extension reading Apple code signatures |
| ZoomIt | Sysinternals ships it for Windows and macOS only, no Linux build |
| BrewUI | Homebrew's official GUI is a SwiftUI app, macOS only; `brew` in a terminal does the same on Linux |
| Azure VPN Client | `microsoft-azurevpnclient` is only in Microsoft's 22.04 (jammy) repo, not in the 24.04 (noble) one — pointing apt at another release's repo is a mismatch waiting for the next upgrade |
| Toggl Track | Toggl deprecated its Linux app in April 2024; the web app is what is left |
| Pages, Numbers, Keynote, iMovie, Infuse, Tasks.txt, ColorSlurp, The Unarchiver, OpenDisk | App Store apps for Apple platforms only; Ark already opens every archive The Unarchiver would |
| Webex, Zed, JetBrains Toolbox | Linux builds exist, but as a hand-download `.deb`, an install script and a tarball respectively — none is an apt repo, so none gets updates through apt. Worth adding only deliberately |

Flathub being wired up now does not empty that table by itself. It was added for
the one app whose Linux build had no other channel left, and it stays that: an
app earns a flatpak once apt has been ruled out and the reason is written down
here, not because Flathub happens to carry it too.

`make apps` runs [`install-apps.sh`](install-apps.sh) itself, right after
`brew bundle`, so there is nothing extra to remember on a new machine — it looks
for `os/$ID/install-apps.sh` using the same `/etc/os-release` detection that
picks the stow package, and skips when there is no such file. To run it alone:

```bash
bash os/ubuntu/install-apps.sh
```

It is idempotent and asks for root only when an app is actually missing, so
re-running `make apps` on a provisioned machine neither reinstalls anything nor
prompts for a password.

These stay with the distro rather than going in the root `Brewfile` because
Homebrew on Linux installs a cask only when that cask ships a Linux build, and
almost no GUI app does. `brew install --cask 1password` fails with a
`depends_on macos` requirement: the cask's one artifact is a macOS `.app`, and
`appimage` — the stanza that would cover Linux — has nothing to point at,
because 1Password publishes only `.deb`, `.rpm` and a tarball.

Every signing key is **pinned by fingerprint** and checked against the download
before it is installed. Piping `curl` straight into a keyring is what the vendor
instructions all say, but that key then authenticates root-owned packages
indefinitely, so a hijacked bucket or an intercepting proxy should fail the
install rather than quietly win it. If a vendor genuinely rotates a key the
script stops with the two fingerprints side by side; verify the new one against
the vendor's own documentation before editing the constant.

1Password needs two extra files the others do not: it signs the repo *and*
debsig-signs the package, and apt refuses to unpack the second without a policy
under `/etc/debsig/policies/` naming the key.

[`install-apps.test.sh`](install-apps.test.sh) covers all of this with `apt`,
`dpkg`, `curl`, `gpg` and `flatpak` stubbed and every root-owned path redirected
into a temp directory, so it runs on any machine — `make qa` includes it. The
case it exists for is the mismatched fingerprint, asserted for an apt key and for
Flathub's: a pin that silently passes everything would be worse than no pin at
all.

Not `1password-cli` — the same apt repo carries it, but the `1password-cli` cask
does ship a Linux build, so the [`Brewfile`](../../Brewfile) installs `op` on
every machine. Taking it from apt as well would put two `op` binaries on `PATH`.

The Stripe CLI is the one row here that is not a GUI app, and it is here for the
same reason the rest are: `stripe/stripe-cli`'s formula is `depends_on :macos`,
so Homebrew on Linux will not install it however portable the binary is. Its
repo publishes a single `stable` suite for every release rather than one per
codename, which is why that case ignores `$CODENAME` — the test asserts it, so
that a later sweep pasting the codename in everywhere gets caught.

Everything portable — the CLI tooling shared with the Mac — is in the
[`Brewfile`](../../Brewfile) instead, installed by `make apps`.
