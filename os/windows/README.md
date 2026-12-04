# Windows

The Windows 11 side of the [T480](../../devices/t480/README.md), which
triple-boots it next to Kubuntu and Omarchy. Nothing here is stowed. Windows
never runs `make stow`, and none of it is a dotfile. The one piece of `shared/`
it does need, the agent config, `apply.ps1` links by hand; see
[Agent config](#agent-config). The package exists so the
Windows config is written down next to the other OSes rather than living only
in one machine's registry.

## Apply

On a fresh install, from any PowerShell. Started without administrator rights,
each script asks UAC once and carries on in a new elevated window, which stays
open so its output can be read:

```
irm https://raw.githubusercontent.com/landsman/config/main/os/windows/bootstrap.ps1 | iex
```

That installs Git, clones this repo into `~\projects\landsman\config` (or
pulls it, if it is already there), and runs `apply.ps1`. Then restart once.
Running it again changes nothing, so it is also how a setting that drifted gets
put back. With the repo already cloned, `apply.ps1` on its own does the same:

```
powershell -ExecutionPolicy Bypass -File os\windows\apply.ps1
```

To try a branch before it is merged, set `$env:CONFIG_BRANCH = '<branch>'` and
swap `main` for the branch in the URL.

| Path | What |
|------|------|
| [`bootstrap.ps1`](bootstrap.ps1) | Git and the clone, for a machine that has neither, then `apply.ps1` |
| [`apply.ps1`](apply.ps1) | Power plan, timeouts and power mode, every `.reg` under `registry/`, the git config include, the privacy steps a policy cannot do, the agent config links, the CPU tray at sign-in, the SSH server, every app in `apps.txt`, the Claude Code upgrade, Playwright's Chromium, then Rex |
| [`authorized_keys`](authorized_keys) | The SSH keys that may sign in, written over `C:\ProgramData\ssh\administrators_authorized_keys`. See [Rex from the Mac](#rex-from-the-mac) |
| [`sshd_config`](sshd_config) | The SSH server's config: key login only, one keys file. See [Rex from the Mac](#rex-from-the-mac) |
| [`cpu-tray.ps1`](cpu-tray.ps1) | A tray icon with the CPU load and the process behind it. See [CPU tray](#cpu-tray) |
| [`apps.txt`](apps.txt) | The apps, as winget ids |
| [`CAVEATS.md`](CAVEATS.md) | What bites on Windows, and what it costs to fix: Smart App Control, SmartScreen, `sh`, GRUB, first-run git and `gh` |
| [`forgejo-mcp.ps1`](forgejo-mcp.ps1) | Registers the Forgejo MCP server on the Pi with Claude Code, with this device's sign-in client. Run by hand, not elevated |
| [`registry/no-auto-reboot.reg`](registry/no-auto-reboot.reg) | Windows Update does not restart while I am signed in |
| [`registry/no-fast-startup.reg`](registry/no-fast-startup.reg) | Shutting down really shuts down, so the Windows volume is closed cleanly for the Linux installs |
| [`registry/no-smart-app-control.reg`](registry/no-smart-app-control.reg) | Smart App Control off, so a binary built here can run. See [CAVEATS.md](CAVEATS.md) |
| [`registry/no-smartscreen.reg`](registry/no-smartscreen.reg) | SmartScreen off for apps, files and Store apps, so a downloaded exe runs without "Windows protected your PC". Edge keeps it. See [CAVEATS.md](CAVEATS.md) |
| [`registry/long-paths.reg`](registry/long-paths.reg) | Paths past 260 characters work, so a deep checkout can be cloned, built and opened |
| [`registry/privacy.reg`](registry/privacy.reg) | What Pro lets a policy turn off: diagnostic data down to Required, ads, activity history, Recall and app AI, Widgets, cloud Search, OneDrive sign-in. See [PRIVACY.md](PRIVACY.md) |
| [`registry/no-suggestions.reg`](registry/no-suggestions.reg) | Tips, suggested apps and ads in Start, Settings and the lock screen, which Pro has no policy for. See [PRIVACY.md](PRIVACY.md) |
| [`PRIVACY.md`](PRIVACY.md) | What Windows sends to Microsoft, what is off, what Pro will not turn off, and what stays on |

The values live at the top of `apply.ps1`, not in this README, so they cannot
drift apart. A new registry policy is a new `.reg` file in `registry/`, and the
script picks it up without an edit.

## Apps

[`apps.txt`](apps.txt) is the Windows counterpart of the Brewfile: one winget id
per line, and `apply.ps1` installs whichever are missing. It does not upgrade
them; `winget upgrade --all` does. One app that fails to install does not stop
the others, and the run ends with the list of those that failed.

Claude Code is the exception, upgraded on every run because it ships a release
most days. That upgrade may fail without failing the run: winget cannot replace
a `claude.exe` that a session has open, which is every run started from inside
Claude Code. See
[Upgrading Claude Code needs every session closed](CAVEATS.md#upgrading-claude-code-needs-every-session-closed).

Playwright's Chromium comes last, through `npx playwright@latest install
chromium` into `%LOCALAPPDATA%\ms-playwright`. Only Chromium, which Playwright
builds from Chrome for Testing: the e2e suites run on nothing else. It warms the
cache for the latest Playwright; a project pinned to another version downloads
its own build the first time it runs `npx playwright install chromium`.

| Not installable this way | Why | Instead |
|--------------------------|-----|---------|
| RustDesk | Removed from the winget repository | The installer from [its releases](https://github.com/rustdesk/rustdesk/releases) |

## Rex from the Mac

So Rex on the Mac can run and watch terminals on this Windows, as a host
(`rex -S t480-windows ...`). The way in is SSH, which
[Rex's docs](https://www.superlogical.com/rex/docs/windows/running) recommend
for Windows. Rex itself listens only on a named pipe that just its owner can
open, and a server started from an administrator's SSH login still runs without
administrator rights, as a normal sign-in would
([Administrator Rights](https://www.superlogical.com/rex/docs/windows/running#administrator-rights)).
`apply.ps1` does the Windows half, and locks sshd down before it first starts:

- **OpenSSH Server** installed and set to start at boot. Windows 11 stages the
  capability and finishes it on the next boot, so the first run ends by asking
  for a restart: everything below is already in place by then, and the run after
  the restart is the one that starts sshd.
- **Key login only**, from [`sshd_config`](sshd_config): no passwords, and one
  keys file for every account instead of each user's own `~\.ssh`, which any
  process running as that user could add a key to.
- **The keys** from [`authorized_keys`](authorized_keys), written over
  `C:\ProgramData\ssh\administrators_authorized_keys` with the ACL sshd insists
  on (Administrators and SYSTEM only, set by SID, so a localised Windows works
  too). A key added on the machine is dropped on the next run; add it to the
  file in the repo instead.
- **The tailnet only.** The default firewall rule, which opens port 22 to the
  whole local network, is turned off, and a rule named `sshd-tailnet` opens it
  on the Tailscale adapter for Tailscale's addresses. The key itself carries
  `from=` with the same addresses, in case a rule ever lets more through.
  Until Tailscale is signed in, port 22 stays closed, and the run ends by
  saying so. Another enabled rule that opens port 22 fails the run.
- **Rex**, `Superlogical.RexServer` (the stable channel), as the MSI from
  Rex's own winget source, which the run adds as
  [Installing on Windows](https://www.superlogical.com/rex/docs/windows/installation)
  says. A source named `rex` that points elsewhere fails the run. The MSI
  puts `rex.exe` on the system PATH, where an SSH login finds it.

A run that changes `sshd_config` restarts sshd, which ends every open SSH
session, so run `apply.ps1` at the machine, not through Rex.

No Rex server is installed as a service. The first `ssh://` connection starts
it, and it keeps running until it is stopped; the next connection after a
restart starts it again.

On the Mac, once, with the Windows user and the machine's MagicDNS name, so the
first connection, which trusts whatever host key it is shown, goes over
Tailscale:

```sh
ssh <user>@<host>
rex hosts add t480-windows ssh://<user>@<host>
rex hosts check
```

The first `ssh` is by hand because Rex cannot answer the question about a new
host key. If it times out, check that Tailscale is signed in on the Windows
side and that the `sshd-tailnet` rule exists; do not make the network Private
or widen the rule, which opens port 22 to whoever shares that network.

## Agent config

The rules, skills and Claude Code settings reach Windows the way they reach the
other OSes: as symlinks into this checkout, never copies. `apply.ps1` links
every entry of [`shared/.agents`](../../shared/.agents) into `~\.agents` and of
[`shared/.claude`](../../shared/.claude) into `~\.claude`, plus `~\.claude\rules`
and `~\.claude\skills` pointing at the shared rules and skills. That is the
layout [`global-rules-and-skills.md`](../../.docs-llm/global-rules-and-skills.md)
describes, with one difference: the rules and skills are linked as whole
directories, not file by file as stow does it, so a new one is live after a
`git pull` without running anything again.

A real file already in one of those places, such as a `settings.json` left by
an earlier install, is moved aside to `<name>.bak-<timestamp>`, not
overwritten.

`settings.json` is shared as is. Claude Code on Windows runs its shell commands,
the status line included, through Git Bash, which `bootstrap.ps1` installs
first. Its hooks in `bin/agents/` are Bun scripts started by their shebang:
`apps.txt` installs Bun, and `.gitattributes` keeps them LF, since a CRLF
checkout would make the shebang look for `bun\r`. The two MCP servers in the `mcp-servers` skill that start through `sh`,
Azure DevOps and Forgejo, are the known gap: `sh` is not on the Windows `PATH`,
so they fail to connect there. The rest of the session is unaffected. Forgejo
has a Windows path of its own, described below. Azure DevOps is still the gap.

Creating a symlink on Windows needs an elevated shell or Developer Mode, which
is one more reason the script runs elevated. The clone in `bootstrap.ps1` sets
`core.symlinks=true` for the symlinks the repo itself tracks. A checkout cloned
without it keeps text files in their place until
`git config core.symlinks true` and a fresh checkout of those files.

## Forgejo MCP

[`forgejo-mcp.ps1`](forgejo-mcp.ps1) is the Windows half of `make claude` for
the forgejo server, which runs on the Pi. With Tailscale signed in:

```
powershell -ExecutionPolicy Bypass -File os\windows\forgejo-mcp.ps1
```

It registers `forgejo` at user scope with the T480's Authelia client; restart
Claude and sign in through `/mcp`. The Forgejo section of
[`mcp-servers.md`](../../.docs-llm/mcp-servers.md) has the rest.

## Power

| Setting | Plugged in | On battery |
|---------|-----------|------------|
| Turn off the screen | never | 3 min |
| Sleep | never | 10 min |
| Hibernate | never | never |
| Fast Startup | off | off |
| Power mode | Balanced | Balanced |

Plugged in, the laptop works as a workstation, and a remote session to it must
not drop because it went to sleep. On battery it still sleeps, so a laptop
forgotten in a bag does not stay awake. It never hibernates on a timer, though.
See *Sleep turned into a reboot through GRUB* below.

Power mode was **Best Performance** while plugged in, which kept the CPU
clocked up and the fan running constantly. Under Linux the same machine is
quiet. Balanced lets the CPU clock down again. The mode is an overlay on top of
the Balanced power plan, which is why the script sets that plan first. It is
set with `powercfg /overlaysetactive`, not by writing the registry value
directly, because only SYSTEM may write that key. That command sets the mode
for whichever power source is in use, so run the script plugged in. The battery
side is Balanced by default; if Settings shows something else there, change it
once by hand.

## CPU tray

On 2026-12-04 the fan spun up with nothing open that could explain it. The
cause was a Windows Update preview install: `DismHost` and `TiWorker` were
running, and Defender (`MsMpEng`) was scanning the files they unpacked. Neither
shows a CPU figure in `Get-Process` without elevation, and the fan gives no hint
which process is behind it.

[`cpu-tray.ps1`](cpu-tray.ps1) puts the answer in the tray:

- **The icon** is the whole-machine CPU load, counted the way Task Manager
  counts it. It is grey when quiet, orange from half the alert threshold, and red
  above the threshold.
- **Hover** for the clock speed and the top process. **Click** (either button)
  for the top ten, under the speed and the nominal clock to read it against.
  Processes are grouped by name, so twenty `chrome.exe` show as one line. The
  usual background suspects also say what they are doing, e.g. *Windows Update
  installing*.
- **A notification** comes when the load averages 20% or more for a minute,
  naming the three busiest over that minute. It comes once per busy spell, and not again until the
  load drops below 70% of the threshold.

The icon stays on the taskbar rather than behind the overflow arrow. The script
sets that itself, through the same `IsPromoted` value that Settings → Personalisation
→ Taskbar → Other system tray icons writes. It looks for that entry during its
first minute only; on Windows 10, which has none, it gives up. If the icon still
hides, flip the toggle in Settings once.

The clock speed is `% Processor Performance` times the nominal clock out of the
model name, the arithmetic behind Task Manager's *Speed*. On the T480 that is
below the nominal clock with nothing going on and up to about 3 GHz on all-core
turbo, so a machine that sits at its nominal clock doing nothing is one whose
power plan is not stepping down.
`Win32_Processor`'s `CurrentClockSpeed` is not used: it only flipped between two
values here and never showed turbo.

It reads the Process performance counters, which cover protected processes too,
in one call per tick. The counter names are the English ones, so on another
display language every tick may fail; the tooltip then shows the error, and
`%TEMP%\cpu-tray.log` holds it. A process that starts and exits between two
ticks counts in the total but never in the list, so a build spawning many short
compilers can show a high icon over a modest top ten. The thresholds are
parameters at the top of the script.

`apply.ps1` puts a *CPU tray* shortcut in the Startup folder, which is itself a
folder inside the Start menu, so the switching is Windows' own: Start and type
*CPU tray* runs it, *Quit* in its menu stops it, and Task Manager → *Startup
apps* decides whether it comes back at sign-in. That toggle is a registry value
under `StartupApproved\StartupFolder` keyed by the shortcut's file name, so it
survives `apply.ps1` rewriting the shortcut on the next run. Deleting the
shortcut turns it off as well, but the next run writes it back.

## Windows Update restarted the machine mid-day, without warning

On 2026-09-23 the laptop restarted by itself during the day. Settings →
Windows Update → Update history showed the cause: that day's security update
(KB5129195) had installed, and Windows restarted to finish it.

It gave no warning because of two policies listed under Advanced options →
**Configured update policies**:

| Policy | Value |
|--------|-------|
| Display options for update notifications | `2`: turn off all notifications, including restart warnings |
| Turn off Auto Restart notification | `0`: disabled |

Both are labelled *Type: Mobile Device Management*, but the machine is not
enrolled anywhere. Tweaking and debloat tools write into the same policy store
(`HKLM\SOFTWARE\Microsoft\PolicyManager\current\device\Update`), and Settings
labels whatever it finds there as MDM. Where these two came from is not settled.

Active hours (14:00–05:00) do not cover this. They only protect the hours they
name, and outside them Windows restarts without asking.

### The fix

[`no-auto-reboot.reg`](registry/no-auto-reboot.reg) sets
`NoAutoRebootWithLoggedOnUsers = 1` under
`HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU`. Updates still
download and install. The restart waits until I do it, as long as anyone is
signed in. Security patches keep arriving, which is why this is the fix rather
than pausing updates. A pause runs out after five weeks, and until then it
skips the patches too.

`apply.ps1` imports it. On its own, double-click the file, accept the UAC
prompt, then restart once. To check it took, go to Windows Update → Advanced
options → Configured update policies. The policy should be listed there.

To undo it, delete the `NoAutoRebootWithLoggedOnUsers` value in `regedit`.

If the notification policy above ever gets cleaned up, turn on **Notify me when
a restart is required to finish updating** in Advanced options. Until then that
toggle stays greyed out.

## Sleep turned into a reboot through GRUB

On battery, waking the laptop sometimes went through the firmware and the GRUB
menu, where Windows had to be picked by hand, and then a slow "Resuming
Windows". The System event log from 2026-09-23 shows why:

| Time | Event |
|------|-------|
| 16:20 | Kernel-Power 42: entering sleep, reason *System Idle* |
| 19:20 | Kernel-Power 42: entering sleep, reason *Hibernate from Sleep - Fixed Timeout* |
| 20:33 | Kernel-Boot 27: boot type `0x2`, a resume from hibernation |

Sleep (S3) itself worked. Exactly three hours in, Windows woke up and
hibernated, because `hibernate-timeout-dc` was 180. That was the Windows
default, kept on purpose. To the firmware, a resume from hibernation is a cold
boot, so it goes through GRUB, and GRUB's default entry is Linux.

The timeout is now `0`, so sleep stays sleep for as long as the battery lasts.
Hibernation itself stays enabled, because it is the *critical battery action*
at 5%. Hibernating then is better than running flat with unsaved work, and it
happens only when the battery is nearly empty. Hibernate is also still in the
Start menu for anyone who wants it by hand.

### Fast Startup, for the other two OSes

[`no-fast-startup.reg`](registry/no-fast-startup.reg) sets
`HiberbootEnabled = 0`. With Fast Startup on, *Shut down* hibernates the kernel
instead of shutting down, and it leaves the Windows NTFS volume marked as in
use. Data gets lost if Linux writes to the volume in that state, or if Windows
resumes onto a volume Linux has changed. Linux's NTFS drivers refuse a
read-write mount of such a volume, but it is safer not to leave it in that state
at all. Now every shutdown closes the volume cleanly. The price is a boot that
is a few seconds slower.

The same care applies after a hibernation, whether by hand or at critical
battery. Resume Windows before booting Kubuntu or Omarchy, or at least do not
mount the Windows volume from Linux until it has.

To check: `powercfg /a` still lists *Hibernate* but no longer *Fast Startup*,
and `powercfg /q SCHEME_CURRENT SUB_SLEEP HIBERNATEIDLE` shows `0x00000000` for
both AC and DC.

## A clone died halfway with "Filename too long"

A work repo here generates one migration file per changeset, inside a directory
named after that same changeset, so the name is spelled twice in the path. The
longest comes to 342 characters. Cloning it on Windows refused 27 files and
then gave up:

```
error: unable to create file api/.../changesets/<long name>/ddl/<long name>.sql: Filename too long
fatal: unable to checkout working tree
warning: Clone succeeded, but checkout failed.
```

The clone really had succeeded; every object was there. What failed was writing
the working tree, and because it died partway, git never wrote `.git/index` at
all. With no index, every one of the 22 537 tracked files reads as a staged
deletion, which looks far worse than it is. The `git restore` that git suggests
cannot work either: there is no index to restore from.

Two separate switches have to be on, and only one of them is git's:

| Setting | Who reads it | Where it lives |
|---------|--------------|----------------|
| `core.longpaths` | git, and nothing else | [`.gitconfig`](../../.gitconfig), hooked into the global config by `apply.ps1` |
| `LongPathsEnabled` | the Windows APIs, for apps that declare themselves long-path aware: Gradle and the IDE, not Explorer | [`long-paths.reg`](registry/long-paths.reg) |

The registry value alone does not help git, and that is the trap worth
remembering: the machine this first happened on already had `LongPathsEnabled`
at `1`, and the clone still failed. Git reads its own switch and nothing else.

`core.longpaths` only arrives on Windows because `apply.ps1` adds this repo's
`.gitconfig` to the global config as an include. `make git` does that on the
other OSes, and Windows never runs make, so before this the repo's git config
was never read here at all. The include brings `user.name` with it, but
`user.email` in the repo is deliberately a placeholder, so `apply.ps1` prints a
reminder rather than letting commits go out with a bogus address. See
[CAVEATS.md](CAVEATS.md).

To check: `git config --show-origin --get core.longpaths` names the repo's
`.gitconfig`, and a fresh clone of a deep repo checks out with no *Filename too
long*. A checkout already broken this way is repaired, once the switch is on,
with `git reset --hard HEAD` from inside it, which rebuilds the index and the
missing files. That throws away uncommitted changes, which a checkout that never
finished has none of; do not run it in one that did.
