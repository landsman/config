<#
.SYNOPSIS
    Apply the Windows config this repo owns: power timeouts, power mode, every
    registry policy under registry/, the agent config links, the SSH server,
    every app in apps.txt, Playwright's Chromium, and Rex.

.DESCRIPTION
    Safe to run again: every step sets a value rather than toggling one, so a
    second run changes nothing. See README.md next to this file for why each
    value is what it is.

    Run from any PowerShell; started unelevated, it asks UAC once and carries
    on in a new elevated window:
        powershell -ExecutionPolicy Bypass -File os\windows\apply.ps1

    Kept to ASCII on purpose: Windows PowerShell 5.1 reads a BOM-less file as
    the ANSI code page, and a stray dash in a comment is enough to break parsing.
#>

$ErrorActionPreference = 'Stop'

# Not #Requires -RunAsAdministrator: that refuses before any code runs, so the
# script could not offer to elevate itself. -NoExit keeps the new window open,
# so its output and any error can still be read.
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`""
    Write-Host 'Not elevated: continuing in a new administrator window.'
    return
}

# Minutes; 0 means never. AC is plugged in, DC is on battery.
# Plugged in, the machine is a workstation that must not drop a session.
# On battery a forgotten laptop still sleeps, but never hibernates on a timer:
# resuming from hibernation goes through GRUB, which boots Linux by default.
$Timeouts = [ordered]@{
    'monitor-timeout-ac'   = 0
    'standby-timeout-ac'   = 0
    'hibernate-timeout-ac' = 0
    'monitor-timeout-dc'   = 3
    'standby-timeout-dc'   = 10
    'hibernate-timeout-dc' = 0
}

# Settings > System > Power & battery > Power mode, stored as an overlay GUID.
# Best Performance kept the T480 fan running for nothing.
$Overlays = @{
    'Balanced'              = '00000000-0000-0000-0000-000000000000'
    'Best Performance'      = 'ded574b5-45a0-4f42-8737-46345c09c238'
    'Best Power Efficiency' = '961cc777-2547-4f9d-8174-7d86181b8a7a'
}
$PowerMode = 'Balanced'

function Invoke-Native {
    # Native tools do not throw on failure, so ErrorActionPreference alone
    # would let a failed powercfg or reg import report success.
    param([string]$Exe, [string[]]$Arguments)
    & $Exe @Arguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') exited $LASTEXITCODE" }
}

function Set-Link {
    # A symlink into the repo, which is what `make stow` makes on the other
    # OSes. A real file already there is moved aside rather than overwritten.
    param([string]$Path, [string]$Target)
    $item = Get-Item $Path -Force -ErrorAction SilentlyContinue
    if ($item.LinkType -and "$($item.Target)" -eq $Target) { Write-Host "   $Path  (linked)"; return }
    if ($item.LinkType) {
        $item.Delete()  # the link only; Remove-Item -Recurse would empty the target
    } elseif ($item) {
        $bak = "$Path.bak-$(Get-Date -Format yyyyMMddHHmmss)"
        Move-Item $Path $bak
        Write-Host "   moved aside: $bak"
    }
    New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null
    New-Item -ItemType SymbolicLink -Path $Path -Target $Target | Out-Null
    Write-Host "   $Path"
}

Write-Host '== power plan'
# Power mode overlays only apply on top of the Balanced plan.
Invoke-Native powercfg '/setactive', 'SCHEME_BALANCED'
Write-Host '   Balanced'

Write-Host '== power timeouts'
foreach ($name in $Timeouts.Keys) {
    Invoke-Native powercfg '/change', $name, "$($Timeouts[$name])"
    Write-Host ("   {0,-22} {1}" -f $name, $Timeouts[$name])
}

Write-Host '== power mode'
if ((Get-CimInstance Win32_OperatingSystem).ProductType -ne 1) {
    # CI runs on Windows Server, which has no power mode to set.
    Write-Host '   skipped, not a client edition of Windows'
} else {
    # Through the power service, not the registry: the PowerSchemes key is
    # writable by SYSTEM only, and Set-ItemProperty is denied even elevated.
    # ponytail: sets the mode for the power source in use, so run this plugged
    # in; switch to the battery and check Settings once if that side matters.
    Invoke-Native powercfg '/overlaysetactive', $Overlays[$PowerMode]
    Write-Host "   $PowerMode"
}

Write-Host '== registry'
$regs = Get-ChildItem -Path (Join-Path $PSScriptRoot 'registry') -Filter '*.reg' | Sort-Object Name
foreach ($reg in $regs) {
    Invoke-Native reg 'import', $reg.FullName
    Write-Host "   $($reg.Name)"
}

Write-Host '== git'
# What `make git` does on macOS and Linux: add this repo's .gitconfig to the
# global config as an include, so a pull brings new git settings with it.
# Windows never runs make, so without this the repo's git config is never read
# here at all, and core.longpaths goes with it. A checkout whose paths pass 260
# characters cannot be created without that switch: the clone dies partway
# through in "Filename too long" and leaves no index behind, so every file
# afterwards reads as deleted. The registry value above is a different setting
# for different tools, and git does not read it.
# Forward slashes on purpose: inside a git config value a backslash is an
# escape character. --get-all gives the literal include list, which is what the
# comparison wants, and it exits 1 when there is none, so it stays out of
# Invoke-Native.
$repo = Split-Path (Split-Path $PSScriptRoot)
$gitconfig = (Join-Path $repo '.gitconfig').Replace([IO.Path]::DirectorySeparatorChar, '/')
if ((git config --global --get-all include.path) -notcontains $gitconfig) {
    Invoke-Native git 'config', '--global', '--add', 'include.path', $gitconfig
}
Write-Host "   $gitconfig"
# .gitconfig carries no address any more, so an unset one stops the commit at
# "Author identity unknown" rather than borrowing a placeholder from the repo.
# The `*` arm is still worth keeping: it catches a machine whose own global
# config holds the old placeholder, which is the one place nothing here can
# reach. The guard `make git` has, minus the prompt: not fatal, because the
# rest of the run is still worth having.
$email = git config --get user.email
if ([string]::IsNullOrEmpty($email)) {
    Write-Host '   no user.email on this machine. Set it:'
    Write-Host '      git config --global user.email <the address on the other machines>'
} elseif ($email.Contains('*')) {
    Write-Host "   user.email is still the old placeholder '$email'. Set it:"
    Write-Host '      git config --global user.email <the address on the other machines>'
} else {
    Write-Host "   $email"
}
# The include also turns on the repo's git hooks. forbidden-names refuses every
# commit in every repo while its list is missing, and here it can only find the
# brain through BRAIN_DIR in the environment: the drop-in fallback asks make,
# which Windows does not have. Reported here, as `make git` does, rather than
# found later as a refused commit in some unrelated repo.
$names = if ($env:BRAIN_DIR) { Join-Path $env:BRAIN_DIR 'private-names.txt' }
if (-not $env:BRAIN_DIR) {
    Write-Host '   forbidden names: BRAIN_DIR is not set, every commit will be refused. Clone the brain, then:'
    Write-Host "      [Environment]::SetEnvironmentVariable('BRAIN_DIR', '<its checkout>', 'User')"
} elseif (-not (Test-Path $names)) {
    Write-Host "   forbidden names: $names is MISSING, every commit will be refused until it is there"
} else {
    Write-Host "   forbidden names: $names"
}

Write-Host '== git signing'
# commit.gpgsign and gpg.format = ssh arrive with the include, so a commit here
# is signed or it is not a commit: with no key configured git stops at "either
# user.signingkey or gpg.ssh.defaultKeyCommand needs to be configured".
# Answering that with --no-gpg-sign is how unsigned commits get made, so this
# step exists to leave nothing to answer. The three values are what the `git`
# target in the Makefile writes on the other OSes.
#
# Two OpenSSH installs sit on this machine and they do not share an agent: the
# one git ships (MSYS, a Unix socket named by SSH_AUTH_SOCK) and the Windows
# one (a named pipe, served by the ssh-agent service). Measured with a key held
# in a Git Bash agent: git's own ssh-keygen signs with it, the native one
# answers "No private key found for public key". Only the service agent
# outlives the shell that started it and survives a reboot, which is what
# signing from an IDE needs, so gpg.ssh.program points at the native
# ssh-keygen, the half that can reach it.
#
# The private key stays in 1Password. This wires up everything around it, and
# says what is missing while it is not here.
$ssh = Join-Path $HOME '.ssh'
$key = Join-Path $ssh 'landsman_git_signing'
$signers = Join-Path $ssh 'allowed_signers'
$openssh = Join-Path $env:SystemRoot 'System32\OpenSSH'
$keygen = Join-Path $openssh 'ssh-keygen.exe'
$sshAdd = Join-Path $openssh 'ssh-add.exe'
$sep = [IO.Path]::DirectorySeparatorChar
Invoke-Native git 'config', '--global', 'user.signingkey', "$key.pub".Replace($sep, '/')
Invoke-Native git 'config', '--global', 'gpg.ssh.allowedSignersFile', $signers.Replace($sep, '/')
Write-Host "   $("$key.pub".Replace($sep, '/'))"
# Skipped rather than guessed when the native OpenSSH is not installed: a
# gpg.ssh.program that does not exist fails every commit, which is worse than
# leaving git with the one it ships.
if (Test-Path $keygen) {
    Invoke-Native git 'config', '--global', 'gpg.ssh.program', $keygen.Replace($sep, '/')
    Write-Host "   $($keygen.Replace($sep, '/'))"
} else {
    Write-Host "   no OpenSSH at $openssh, leaving gpg.ssh.program alone"
}
if (-not (Test-Path "$key.pub")) {
    Write-Host "   no key at $key.pub"
    Write-Host '      restore landsman_git_signing from 1Password into .ssh, both'
    Write-Host '      halves, then run this again'
} elseif (-not (Test-Path $keygen)) {
    Write-Host '   key is here, but the agent it belongs in needs the native OpenSSH'
} else {
    # The agent is a service here, not something a login shell starts, and it
    # ships Disabled. Once it holds the key it keeps it across reboots, which
    # is the whole reason to prefer it over the one git ships.
    $svc = Get-Service ssh-agent -ErrorAction SilentlyContinue
    if (-not $svc) {
        Write-Host '   no ssh-agent service; commits will ask for the passphrase'
    } else {
        if ($svc.StartType -eq 'Disabled') { Set-Service ssh-agent -StartupType Automatic }
        if ($svc.Status -ne 'Running') { Start-Service ssh-agent }
        # Guarded on the fingerprint, because ssh-add prompts for the
        # passphrase and a step that prompts on every run is a step that gets
        # skipped.
        #
        # No 2>&1 on either call, deliberately. ssh-add reports on stderr, and
        # under $ErrorActionPreference = 'Stop' redirecting a native command's
        # stderr into the success stream raises a terminating
        # NativeCommandError and takes the whole run down; left alone it just
        # prints, which is wanted here anyway because it says why the agent
        # could not be reached. -join makes the comparison a string: -notmatch
        # over an *array* returns the lines that did not match, a truthy result
        # even when one of them did.
        $fingerprint = (& $keygen '-lf' "$key.pub").Split(' ')[1]
        $held = (& $sshAdd '-l') -join "`n"
        if ($held -notmatch [regex]::Escape($fingerprint)) {
            & $sshAdd $key
            $held = (& $sshAdd '-l') -join "`n"
        }
        # Read back rather than trusting the add: an exit code says the command
        # ran, not that the agent took the key, and "agent holds" is a claim
        # that gets believed for months.
        if ($held -match [regex]::Escape($fingerprint)) {
            Write-Host "   agent holds $fingerprint"
        } else {
            Write-Host '   not in the agent; every commit will ask for the passphrase'
        }
    }
    # The signer line is what verifies a signature locally. Without it git
    # answers "No principal matched" on its own commits, and
    # `git log --show-signature` reads as if the signing never worked. Not
    # written for the old placeholder: once the real address is set, a line
    # keyed by the placeholder would stay in the file for good.
    if ([string]::IsNullOrEmpty($email) -or $email.Contains('*')) {
        Write-Host '   no signer line yet: it is keyed by the address set above'
    } else {
        $pub = (Get-Content "$key.pub" -Raw).Trim() -split '\s+'
        $line = "$email $($pub[0]) $($pub[1])"
        if ((Test-Path $signers) -and (Get-Content $signers) -contains $line) {
            Write-Host "   $signers"
        } else {
            Add-Content $signers $line
            Write-Host "   $signers  (added)"
            Write-Host '      add it as a *signing* key at https://github.com/settings/ssh/new :'
            Get-Content "$key.pub" | ForEach-Object { Write-Host "      $_" }
        }
    }
}

# Steps that may fail without stopping the rest add to this; the run throws
# with the whole list at the end.
$failed = @()

Write-Host '== privacy'
# What registry/privacy.reg cannot do on Pro. See PRIVACY.md.
# The Copilot app and Phone Link, by exact package name, for every account and
# for accounts created later. A feature update can bring them back; a re-run
# removes them again.
foreach ($name in 'Microsoft.Copilot', 'Microsoft.YourPhone') {
    $installed = @(Get-AppxPackage -AllUsers -Name $name)
    $provisioned = @(Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $name)
    if (-not ($installed -or $provisioned)) { Write-Host "   $name  (not installed)"; continue }
    # A package in use or a busy servicing stack throws; that must not stop
    # the SSH server and the apps below from installing.
    try {
        $installed | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName -AllUsers }
        $provisioned | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName | Out-Null }
        Write-Host "   removed $name"
    } catch {
        Write-Host "   could not remove ${name}: $_"
        $failed += "remove $name"
    }
}
# Bing in Start search: the policy is Enterprise only, so Search gets no
# network instead. Local search of apps and files keeps working.
$searchHost = Join-Path $env:windir 'SystemApps\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\SearchHost.exe'
$rule = 'config-block-searchhost'
if (-not (Test-Path $searchHost)) {
    # Windows Server in CI has no SearchHost; on a client it means the path moved.
    Write-Host "   skipped the Search firewall rule, no $searchHost"
} else {
    Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -Name $rule -DisplayName 'Block Windows Search from the internet' `
        -Direction Outbound -Action Block -Program $searchHost | Out-Null
    Write-Host '   Search blocked from the internet'
}

Write-Host '== agents'
# The agent config `make stow` links on macOS and Linux: every entry of
# shared\.agents and shared\.claude, plus ~\.claude\rules and skills pointing
# at the shared copies. Whole directories rather than stow's per-file links,
# so a new rule or skill is live after a pull, with no re-run.
# settings.json comes along: Claude Code runs its status line through Git Bash.
$shared = Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'shared'
$links = [ordered]@{}
foreach ($dir in '.agents', '.claude') {
    Get-ChildItem -Force (Join-Path $shared $dir) |
        ForEach-Object { $links[(Join-Path $HOME "$dir\$($_.Name)")] = $_.FullName }
}
foreach ($name in 'rules', 'skills') {
    $links[(Join-Path $HOME ".claude\$name")] = Join-Path $shared ".agents\$name"
}
foreach ($path in $links.Keys) { Set-Link $path $links[$path] }

Write-Host '== cpu tray'
# A shortcut in the Startup folder, so cpu-tray.ps1 runs at every sign-in.
# Rewritten every run, so a moved checkout gets the new path. Minimised (7)
# rather than relying on -WindowStyle Hidden alone, so the console flashes less.
# The Startup folder of the account that elevated, which is the signed-in one
# unless UAC was answered with another admin's credentials.
$startup = [Environment]::GetFolderPath('Startup')
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $startup 'CPU tray.lnk'))
# Windows PowerShell 5.1 by its fixed path, not $PSHOME: run under pwsh that
# points at PowerShell 7, which has no powershell.exe.
$shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$shortcut.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $PSScriptRoot 'cpu-tray.ps1')`""
$shortcut.WindowStyle = 7
$shortcut.Save()
Write-Host "   $($shortcut.FullName)"

Write-Host '== apps'
# Last, because it is the slow, network-bound step: power and policy are in
# place even if a download fails. One failed app does not stop the rest.
$apps = Get-Content (Join-Path $PSScriptRoot 'apps.txt') |
    ForEach-Object { ($_ -replace '#.*', '').Trim() } | Where-Object { $_ }
foreach ($id in $apps) {
    winget list --id $id -e --accept-source-agreements | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Host "   $id  (installed)"; continue }
    Write-Host "   $id"
    # Captured rather than shown: winget draws spinners and progress bars that
    # only make sense on a live console. Printed after all when it fails.
    $out = winget install --id $id -e --silent --disable-interactivity --accept-source-agreements --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
        $out | Where-Object { $_ -match '[a-z]{3}' } | ForEach-Object { "      $_" }
        $failed += "$id ($LASTEXITCODE)"
    }
}

Write-Host '== claude code'
# The one app upgraded on every run rather than only installed, because it
# ships a release most days. A failure here does not fail the run, and the
# usual one is benign: winget replaces the portable claude.exe in place, and
# Windows will not let it delete a running one, so the upgrade ends in
# "remove: Access is denied" whenever a session is open. That is every run
# started from inside Claude Code. The CLI also updates itself, into
# %LOCALAPPDATA%\Claude-Data, and that copy is the one a session runs, so what
# winget keeps current is the launcher behind it. See CAVEATS.md.
$out = winget upgrade --id Anthropic.ClaudeCode -e --silent --disable-interactivity --accept-source-agreements --accept-package-agreements
switch ($LASTEXITCODE) {
    0           { Write-Host '   upgraded' }
    -1978335189 { Write-Host '   up to date' }  # 0x8A15002B, no applicable upgrade
    default {
        $out | Where-Object { $_ -match '[a-z]{3}' } | ForEach-Object { "      $_" }
        Write-Host '   not upgraded; "Access is denied" above means a session has claude.exe open'
    }
}

Write-Host '== playwright'
# Chromium only, which Playwright now builds from Chrome for Testing; the other
# browsers are never used. Browsers are tied to a Playwright version, so this
# fills the cache for the latest one, and a project on another version still
# fetches its own on its first `npx playwright install chromium`.
# winget does not refresh PATH in the running shell.
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
            [Environment]::GetEnvironmentVariable('Path', 'User')
if (Get-Command npx -ErrorAction SilentlyContinue) {
    npx --yes playwright@latest install chromium
    if ($LASTEXITCODE -ne 0) { $failed += "playwright chromium ($LASTEXITCODE)" }
} else {
    $failed += 'playwright chromium (no npx, Node did not install)'
}

Write-Host '== ssh'
# Microsoft's OpenSSH Server, so Rex on the Mac reaches this machine as
# ssh://<user>@<host>, the way Rex's docs recommend for Windows. After the apps,
# because the firewall rule names the Tailscale adapter. A failure here is
# reported at the end like a failed app, not left to stop the run.
if ((Get-CimInstance Win32_OperatingSystem).ProductType -ne 1) {
    # The CI image is Windows Server, where adding the capability is slow and
    # proves nothing about the T480.
    Write-Host '   skipped, not a client edition of Windows'
} else {
    $step = 'install'
    try {
        $capability = 'OpenSSH.Server~~~~0.0.1.0'
        $state = (Get-WindowsCapability -Online -Name $capability).State
        if ($state -ne 'Installed' -and $state -ne 'InstallPending') {
            Add-WindowsCapability -Online -Name $capability | Out-Null
            $state = (Get-WindowsCapability -Online -Name $capability).State
        }
        # Windows 11 stages the capability and finishes it on the next boot, so
        # a first run leaves it InstallPending: sshd.exe is not on disk yet and
        # there is no sshd service to configure. Read the state back rather than
        # the RestartNeeded of Add-WindowsCapability, which says nothing on a run
        # that found it already staged. Everything below still runs, so sshd is
        # locked down before the restart first starts it.
        $restartNeeded = $state -ne 'Installed'

        # First, before anything below can throw: the rule the install adds
        # opens port 22 to the whole local network. A deferred install adds it
        # at the restart, after this run; the run that starts sshd is then the
        # one that disables it, so the rule is never open with sshd listening.
        $step = 'firewall'
        $defaultRule = Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue
        if ($defaultRule) { $defaultRule | Disable-NetFirewallRule }

        # Set here rather than inherited: a folder this script creates would
        # inherit C:\ProgramData, where any user may create files, and a file a
        # user created keeps its owner through Set-Content and Move-Item. SIDs,
        # because the group names are localised: SYSTEM and Administrators full,
        # Authenticated Users read, as sshd sets it when it makes the folder.
        $step = 'folder'
        $sshDir = 'C:\ProgramData\ssh'
        New-Item -ItemType Directory -Force $sshDir | Out-Null
        Invoke-Native icacls.exe $sshDir, '/setowner', '*S-1-5-32-544'
        Invoke-Native icacls.exe $sshDir, '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '/grant:r', '*S-1-5-11:(OI)(CI)RX'

        # Locked down before sshd first starts, so it never runs with the
        # defaults: password login on, and every user's own ~\.ssh trusted.
        # sshd reads the keys only while nobody but Administrators and SYSTEM
        # can change the file; /reset first, as Copy-Item keeps an existing ACL.
        $step = 'keys'
        $keys = Join-Path $sshDir 'administrators_authorized_keys'
        Copy-Item (Join-Path $PSScriptRoot 'authorized_keys') $keys -Force
        Invoke-Native icacls.exe $keys, '/reset'
        Invoke-Native icacls.exe $keys, '/setowner', '*S-1-5-32-544'
        Invoke-Native icacls.exe $keys, '/inheritance:r', '/grant:r', '*S-1-5-32-544:F', '/grant:r', '*S-1-5-18:F'

        $step = 'config'
        $config = Join-Path $sshDir 'sshd_config'
        $wanted = Get-Content -Raw (Join-Path $PSScriptRoot 'sshd_config')
        # Written as ASCII, so anything else would come back as '?', differ
        # every run and restart sshd each time.
        if ($wanted -match '[^\x00-\x7F]') { throw 'sshd_config must be ASCII' }
        $current = Get-Content -Raw $config -ErrorAction SilentlyContinue
        $configChanged = $wanted -cne $current
        if ($configChanged) {
            # Checked before it replaces a working config. Not on the first run:
            # -t needs the host keys, which sshd makes when it first starts, and
            # a broken config then only keeps sshd from starting.
            $candidate = Join-Path $sshDir 'sshd_config.candidate'
            Remove-Item $candidate -Force -ErrorAction SilentlyContinue
            Set-Content -Path $candidate -Value $wanted -NoNewline -Encoding ASCII
            if (Test-Path (Join-Path $sshDir 'ssh_host_ed25519_key')) {
                Invoke-Native "$env:WINDIR\System32\OpenSSH\sshd.exe" '-t', '-f', $candidate
            }
            Move-Item $candidate $config -Force
        }
        Invoke-Native icacls.exe $config, '/reset'
        Invoke-Native icacls.exe $config, '/setowner', '*S-1-5-32-544'

        # Reachable over the tailnet only, whatever Windows calls the network
        # it is on. Re-created each run, so a reinstalled adapter is picked up.
        $step = 'firewall'
        Remove-NetFirewallRule -Name 'sshd-tailnet' -ErrorAction SilentlyContinue
        if (-not (Get-NetAdapter -Name 'Tailscale' -ErrorAction SilentlyContinue)) {
            throw 'no Tailscale adapter, so port 22 stays closed: sign in to Tailscale and run this again'
        }
        New-NetFirewallRule -Name 'sshd-tailnet' -DisplayName 'OpenSSH Server, tailnet only' `
            -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Profile Any `
            -InterfaceAlias 'Tailscale' -RemoteAddress '100.64.0.0/10', 'fd7a:115c:a1e0::/48' | Out-Null
        # Another rule would open port 22 past it, such as one an MSI install
        # of OpenSSH adds under a different name, or one added by hand.
        $otherRules = Get-NetFirewallPortFilter |
            Where-Object { $_.Protocol -eq 'TCP' -and $_.LocalPort -contains '22' } |
            Get-NetFirewallRule |
            Where-Object { $_.Enabled -eq 'True' -and $_.Direction -eq 'Inbound' -and $_.Action -eq 'Allow' -and $_.Name -ne 'sshd-tailnet' }
        if ($otherRules) { throw "another firewall rule opens port 22: $($otherRules.DisplayName -join ', ')" }

        # A restart ends every open SSH session, a Rex one included.
        $step = 'service'
        if ($restartNeeded) {
            throw 'OpenSSH Server is staged but needs a restart to finish installing: restart, then run this again to start sshd'
        }
        Set-Service sshd -StartupType Automatic
        if ((Get-Service sshd).Status -ne 'Running') {
            Start-Service sshd
        } elseif ($configChanged) {
            Restart-Service sshd
        }
        Write-Host '   sshd running, key login only, port 22 on the Tailscale adapter only'
    } catch {
        Write-Host "      $step`: $($_.Exception.Message)"
        $failed += "sshd ($step)"
    }
}

Write-Host '== rex'
# Not in apps.txt: it comes from Rex's own winget source, added here as
# https://www.superlogical.com/rex/docs/windows/installation says. A "rex"
# source pointing anywhere else is refused, not installed from. The MSI puts
# rex.exe on the system PATH, where an SSH login finds it.
$rexId = 'Superlogical.RexServer'
$rexSource = 'https://pkgs.superlogical.com/rex/winget'
# A missing source is a sentence on stdout, not JSON, so only parse a hit.
$rexSourceArg = $null
$exported = winget source export --name rex 2>$null
if ($LASTEXITCODE -eq 0) { $rexSourceArg = ($exported | Out-String | ConvertFrom-Json).Arg }
if (-not $rexSourceArg) {
    winget source add --name rex --arg $rexSource --type Microsoft.Rest --explicit --accept-source-agreements --disable-interactivity | Out-Null
    if ($LASTEXITCODE -eq 0) { $rexSourceArg = $rexSource }
}
if (-not $rexSourceArg) {
    Write-Host "   could not add the winget source $rexSource ($LASTEXITCODE)"
    $failed += 'rex (winget source)'
} elseif ($rexSourceArg -ne $rexSource) {
    Write-Host "   the winget source ""rex"" points at $rexSourceArg, not $rexSource"
    $failed += 'rex (winget source)'
} else {
    winget list --id $rexId -e --source rex | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "   $rexId  (installed)"
    } else {
        $out = winget install --id $rexId -e --source rex --installer-type msi --silent --disable-interactivity --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -ne 0) {
            $out | Where-Object { $_ -match '[a-z]{3}' } | ForEach-Object { "      $_" }
            $failed += "$rexId ($LASTEXITCODE)"
        } else {
            Write-Host "   $rexId"
        }
    }
}

Write-Host ''
if ($failed) { throw "could not set up: $($failed -join ', ')" }
Write-Host 'Done. Restart once so the Windows Update, Smart App Control and privacy policies take effect.'
