# Windows caveats

What bites on the Windows side of the [T480](../../devices/t480/README.md), and
what to do about it. Each one cost time once. The fixes this repo automates
live in [README.md](README.md). This file is for what it does not, or cannot.

## Smart App Control blocks anything built on the machine

A binary from `go install`, `cargo build` or similar fails with *An Application
Control policy has blocked this file*. The CodeIntegrity log
(Event Viewer → Applications and Services → Microsoft → Windows →
CodeIntegrity → Operational, event 3118) names Smart App Control. It blocks
every unsigned binary that Microsoft has no reputation data for, and a local
build always is one. The T480 shipped with it on and enforcing.

There is **no exception for a single app**. No per-file or per-path rule, no
"Run anyway", and a Defender exclusion does not reach it. The ways out:

| Option | Cost |
|--------|------|
| Turn it off | Off for every app. On many Windows 11 builds it cannot be turned back on without a clean reinstall |
| Sign the binary with a publicly trusted code-signing certificate, such as Azure Trusted Signing | A paid certificate, and a signing step after every build. A self-signed certificate does not count |
| Run the tool in WSL | Smart App Control does not apply there, and the Linux setup already works |

`apply.ps1` turns it off through
[`registry/no-smart-app-control.reg`](registry/no-smart-app-control.reg),
together with everything else, so it takes the usual one command and a
restart. The file sets `VerifiedAndReputablePolicyState = 0` under
`HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy`, the value the Windows
Security toggle writes. `1` is on, `2` is evaluation, `0` is off. To see the
state:

```
reg query HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy /v VerifiedAndReputablePolicyState
```

It reads `0x0` straight after `apply.ps1`, and the block is gone after the
restart. If it is back to `0x1` after a restart, this Windows build does not
honour the registry value; turn it off with the toggle in Windows Security
→ App & browser control → Smart App Control instead.

## SmartScreen stops a downloaded app it does not know

*Windows protected your PC* on an installer or an exe from the web, behind a
"More info → Run anyway" that has to be clicked every time a new build comes
out. It is a separate check from Smart App Control: that one blocks for good,
SmartScreen only asks, and it asks about anything without download reputation
yet, which a fresh release of a small tool always is.

[`registry/no-smartscreen.reg`](registry/no-smartscreen.reg) turns off two of
its parts, through the values the toggles in Windows Security → App & browser
control → Reputation-based protection write:

| Toggle | Value |
|--------|-------|
| Check apps and files | `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer`, `SmartScreenEnabled = "Off"` |
| SmartScreen for Microsoft Store apps | `HKCU\Software\Microsoft\Windows\CurrentVersion\AppHost`, `EnableWebContentEvaluation = 0` |

Not the Group Policy value (`EnableSmartScreen = 0` under
`HKLM\SOFTWARE\Policies\Microsoft\Windows\System`): a policy greys the toggle
out and puts *managed by your organization* on Windows Security, and it wins
over these if one is ever set.

Left on, on purpose:

- **SmartScreen in Edge.** It checks pages for phishing as well as downloads,
  and Edge is not the browser I download with. To turn it off too, it is the
  Edge policy `SmartScreenEnabled = 0` under `HKLM\SOFTWARE\Policies\Microsoft\Edge`.
- **Phishing protection**, which watches where the Windows password is typed.
- **The *Open File, Security Warning* dialog** on an unsigned exe from the web.
  That is the Attachment Manager reading the Mark of the Web, not SmartScreen.
  `Unblock-File <path>` clears it for one file.

To see the state: `reg query HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer /v SmartScreenEnabled`
reads `Off`. No restart needed.

## `sh` is not on `PATH`

Git for Windows puts only `Git\cmd` on the system `PATH`. Git Bash finds `sh`,
so Claude Code's own shell commands work. A process started straight from
Windows does not find it. Every MCP server in the shared `mcp-servers` skill
that starts through `sh -c` (Azure DevOps and Forgejo) fails to connect.

A Windows entry has to start the server's `.exe` directly, registered with
`claude mcp add --scope user`. A user-scope entry with the same name shadows
the skill's failing one.

## Anything that hibernates goes back through GRUB

To the firmware, a resume from hibernation is a cold boot, so it goes through
GRUB, and GRUB's default entry is Linux. Pick Windows by hand, and it resumes
where it left off. `apply.ps1` removes the hibernate timer and Fast Startup, so
this now happens only at critical battery or after a hibernation by hand. See
[Sleep turned into a reboot through GRUB](README.md#sleep-turned-into-a-reboot-through-grub).

While Windows is hibernated, its NTFS volume is still in use. Resume Windows
before booting Kubuntu or Omarchy, or at least do not mount that volume from
Linux until it has.

## Git on a fresh install: the config arrives, the secrets do not

`apply.ps1` adds this repo's `.gitconfig` to the global config as an include,
which is what `make git` does on the other OSes. Windows never runs make, and
`make` is not installed here, so before that step the repo's git config was
never read on Windows at all. The include brings `user.name`, `core.longpaths`,
the aliases and the rest, and a pull keeps them current.

One thing it cannot bring, because it does not belong in a public repo:

```
git config --global user.email <the address on the other machines>
```

`.gitconfig` used to ship `landsman@***` as a placeholder, and that was worse
than nothing: the include makes an address look configured, so git committed
with the placeholder rather than refusing. The file carries no address any
more, so an unset one stops at *Author identity unknown*. `apply.ps1` prints
the reminder at the end of its `== git` step, and the `*` arm there is for a
machine whose own global config still holds the old placeholder.

The include turns on the repo's git hooks too. They run under Git for
Windows' bash, with the Bun `apps.txt` installs, but `forbidden-names` refuses
every commit in every repo until it can read the brain's `private-names.txt`.
On Windows it finds the brain only through `BRAIN_DIR` in the environment,
since its fallback asks make. Clone the brain, then set it once:

```
[Environment]::SetEnvironmentVariable('BRAIN_DIR', '<the brain checkout>', 'User')
```

`apply.ps1` reports which of the two is missing, as `make git` does.

`commit.gpgsign = true` arrives with the include as well, so once the email and
the brain are in place the first commit still fails, now at signing:

```
fatal: either user.signingkey or gpg.ssh.defaultKeyCommand needs to be configured
```

Answering that with `--no-gpg-sign` is how unsigned commits get made, so
`apply.ps1` has a `== git signing` step that leaves nothing to answer: it
writes `user.signingkey`, `gpg.ssh.allowedSignersFile` and `gpg.ssh.program`,
enables and starts the `ssh-agent` service, adds the key to it, appends the
signer line that the `git` target in the [Makefile](../../Makefile) writes on
the other OSes, and prints the public half to register. What it cannot do is
produce the key, so restore `landsman_git_signing` from 1Password into
`~\.ssh` — both halves — and run `apply.ps1` again.

### The agent decides which `ssh-keygen` signs

Two OpenSSH installs are on this machine and they do not share an agent: the
one git ships (MSYS, a Unix socket named by `SSH_AUTH_SOCK`) and the Windows
one (a named pipe, served by the `ssh-agent` service). With a key held in a Git
Bash agent, git's own `ssh-keygen` signs with it while the native one answers
*No private key found for public key*.

Only the service agent outlives the shell that started it and survives a
reboot, which is what a commit from the IDE needs, so `apply.ps1` enables that
service and points `gpg.ssh.program` at the native
`C:\Windows\System32\OpenSSH\ssh-keygen.exe`. The pairing is the part to
remember: move the key to the other agent and signing stops, with an error that
reads like a missing key rather than the wrong binary.

**Unconfirmed until the first signed commit.** That the native `ssh-keygen`
reaches the service agent follows from the measurement above, but it was not
measured itself: the service ships `Disabled` and there was no key on the
machine yet. `git log --show-signature -1` after the key is restored settles it;
then drop this paragraph.

## `gh auth login` needs a real terminal

`gh auth login --web` shows a one-time code, then waits for Enter before it
starts polling GitHub. Run from an agent's shell, or anywhere else without a
keyboard, it prints the code and never collects the approval. The code gets
approved in the browser, and `gh` still says *not logged in*. Run it in a
terminal you type into.

`git push` over HTTPS does not need `gh`. Git Credential Manager has its own
GitHub login, so a push can work while `gh` is still signed out.

## A winget install does not reach the open shell

winget updates the `PATH` in the registry, and only new shells read it. Open a
new terminal, or reload it in the one you have:

```
$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
```

## Upgrading Claude Code needs every session closed

`winget upgrade Anthropic.ClaudeCode` replaces the portable `claude.exe` in
place, and Windows does not let it delete a running one:

```
remove: Access is denied.: "C:\Users\...\WinGet\Packages\Anthropic.ClaudeCode_...\claude.exe"
Installer failed with exit code: 0x8a150003 : Executing command failed
```

The download finishes before the install fails, so the whole transfer, 399 MB
at 2.1.334, is spent for nothing. Close every Claude Code session, the one in
the terminal the command is typed into included, and run it again. `apply.ps1`
tries the upgrade on every run and prints the failure instead of stopping,
because started from inside a session it can only fail.

It is less urgent than it looks, because the CLI also updates itself. With
winget recording 2.1.268 installed and 2.1.334 available,

```
Get-Process claude | Select-Object Path
```

listed the `WinGet\Links\claude.exe` launcher next to two processes from
`%LOCALAPPDATA%\Claude-Data\...\claude-code\2.1.334\`, where the CLI keeps the
versions it downloads on its own. So a session was running the newer copy while
winget's record and `claude --version` both still said 2.1.268. The upgrade
brings that launcher forward; it is not what keeps a session current.

## `python` is a Microsoft Store stub until Python is installed

`C:\...\WindowsApps\python.exe` exists on a fresh install and opens the Store
instead of running anything. `Python.Python.3.14` from `apps.txt` goes onto the
`PATH` ahead of it. `where python` should list the `Programs\Python` copy first.

## Windows PowerShell 5.1 has sharp edges

The scripts here target the PowerShell every Windows ships, not PowerShell 7.

- **ASCII only.** A file without a BOM is read in the ANSI code page, so one
  typographic dash in a comment breaks parsing.
- **Stderr from a native tool is an error.** With `$ErrorActionPreference =
  'Stop'`, redirecting a native tool's stderr (`2>&1`, `2>$null`) turns each
  line into an error and stops the script, even when the tool exits 0. Lower
  the preference for that one call, or leave stderr alone.
- **`-NonInteractive` breaks `Read-Host`.** A script that prompts for a token
  cannot be tested from a shell started that way. It stops at the prompt.
