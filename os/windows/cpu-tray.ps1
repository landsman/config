<#
.SYNOPSIS
    A tray icon that shows how busy the CPU is and which process is behind it,
    and a notification when the load stays high long enough to spin the fan up.

.DESCRIPTION
    The icon is the whole-machine CPU load as a number, the way Task Manager
    counts it, coloured by how close it is to the alert threshold. Hover for the
    top process; click for the top ten, each with what it usually means.

    Reads the Process performance counters rather than Get-Process: those cover
    the protected processes too (Defender, the update installer, System), which
    Get-Process cannot read without elevation, and which are the usual culprits.

    Started at sign-in by the shortcut apply.ps1 puts in the Startup folder. By
    hand, not elevated:
        powershell -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File os\windows\cpu-tray.ps1

    Kept to ASCII on purpose, for the same reason as apply.ps1.
#>

param(
    [int]$IntervalSeconds = 2,
    # Whole-machine percent, as Task Manager shows it. On the T480 the fan is
    # audible from about here: one core flat out is 12.5 of 8 threads.
    [int]$AlertPercent = 20,
    [int]$AlertSeconds = 60
)

$ErrorActionPreference = 'Stop'

# One icon per sign-in: the Startup shortcut and a run by hand must not stack.
$mutex = New-Object System.Threading.Mutex($false, 'Local\landsman-config-cpu-tray')
if (-not $mutex.WaitOne(0)) { return }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace CpuTray -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool DestroyIcon(System.IntPtr handle);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
# Without this Windows reports a 16 px icon and scales it up blurred.
[CpuTray.Native]::SetProcessDPIAware() | Out-Null

# What the usual suspects are doing, so the notification says why, not only who.
$Known = @{
    'DismHost'              = 'Windows Update installing'
    'TiWorker'              = 'Windows Update installing'
    'TrustedInstaller'      = 'Windows Update installing'
    'wuaucltcore'           = 'Windows Update'
    'MoUsoCoreWorker'       = 'Windows Update'
    'MsMpEng'               = 'Defender scanning'
    'MpDefenderCoreService' = 'Defender'
    'SearchIndexer'         = 'Search indexing'
    'OneDrive.Sync.Service' = 'OneDrive syncing'
    'OneDrive'              = 'OneDrive syncing'
    'CompatTelRunner'       = 'Windows telemetry'
    'WmiPrvSE'              = 'WMI, answering some app'
    'System'                = 'kernel and drivers'
    'dwm'                   = 'drawing the desktop'
}

$cores = [Environment]::ProcessorCount
$category = New-Object System.Diagnostics.PerformanceCounterCategory('Process')

# How hard the cores are being driven, which is what Task Manager turns into
# its Speed figure: the nominal clock times this. Win32_Processor's
# CurrentClockSpeed only flipped between two values here and never showed
# turbo, so it answers "is the CPU idling down" wrong.
$perf = $null
try {
    $perf = New-Object System.Diagnostics.PerformanceCounter('Processor Information', '% Processor Performance', '_Total')
    # The first read of a rate counter has nothing to compare against.
    $perf.NextValue() | Out-Null
} catch {
    # Not an English display language, most likely. The tray is worth having
    # without the frequency.
}
$processor = Get-CimInstance Win32_Processor | Select-Object -First 1
# The counter is a percentage of the nominal clock, which is the one in the
# model name. MaxClockSpeed is the BIOS ceiling and reads high: 1896 against a
# nominal 1700 on the T480, which would overstate every figure by 11%.
$baseMhz = if ($processor.Name -match '([\d.]+)\s*GHz') { [double]$Matches[1] * 1000 }
           elseif ($processor.MaxClockSpeed) { [double]$processor.MaxClockSpeed }
           else { 0 }

function Read-Sample {
    # One ReadCategory call reads every process at once, far cheaper than a
    # WMI query per tick, which would itself show up as WmiPrvSE load.
    $data = $category.ReadCategory()
    $ticks = $data['% Processor Time']
    $ids = $data['ID Process']
    $procs = @{}
    $stamp = 0
    foreach ($inst in $ticks.Values) {
        $name = $inst.InstanceName
        if ($name -eq '_Total') { $stamp = $inst.Sample.TimeStamp100nSec; continue }
        $id = $ids[$name].RawValue
        $procs["$id|$name"] = @{ Name = ($name -replace '#\d+$', ''); Ticks = $inst.RawValue }
    }
    @{ Stamp = $stamp; Procs = $procs }
}

function Get-Load($prev, $curr) {
    # Percent of the whole machine per process name, summed over its processes
    # (twenty chrome.exe are one line), and the total busy share.
    $span = ($curr.Stamp - $prev.Stamp) * $cores
    if ($span -le 0) { return $null }
    $byName = @{}
    $idle = 0
    foreach ($key in $curr.Procs.Keys) {
        $old = $prev.Procs[$key]
        if (-not $old) { continue }
        $pct = ($curr.Procs[$key].Ticks - $old.Ticks) / $span * 100
        if ($pct -le 0) { continue }
        $name = $curr.Procs[$key].Name
        if ($name -eq 'Idle') { $idle = $pct; continue }
        $byName[$name] = $byName[$name] + $pct
    }
    @{ Total = [math]::Max(0, [math]::Min(100, 100 - $idle)); ByName = $byName; Top = @(Get-Top $byName 10) }
}

function Get-Top($byName, [int]$count) {
    $byName.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First $count
}

function Get-SustainedTop($samples, [int]$count) {
    # Mean per name over the alert window, so the notification names what kept
    # the CPU busy for the minute, not whatever peaked in the last tick.
    $sum = @{}
    foreach ($sample in $samples) {
        foreach ($entry in $sample.GetEnumerator()) { $sum[$entry.Key] = $sum[$entry.Key] + $entry.Value }
    }
    $mean = @{}
    foreach ($entry in $sum.GetEnumerator()) { $mean[$entry.Key] = $entry.Value / $samples.Count }
    Get-Top $mean $count
}

function Format-Process($entry) {
    $line = '{0} {1:N0}%' -f $entry.Key, $entry.Value
    if ($Known[$entry.Key]) { $line += " - $($Known[$entry.Key])" }
    $line
}

$size = [System.Windows.Forms.SystemInformation]::SmallIconSize.Width
$font = New-Object System.Drawing.Font('Segoe UI', [float]($size * 0.62), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$centre = New-Object System.Drawing.StringFormat
$centre.Alignment = 'Center'
$centre.LineAlignment = 'Center'
$script:iconHandle = [IntPtr]::Zero

function Set-TrayIcon([int]$pct) {
    $colour = if ($pct -ge $AlertPercent) { 'Firebrick' }
              elseif ($pct -ge $AlertPercent / 2) { 'DarkOrange' }
              else { 'DimGray' }
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([System.Drawing.Color]::FromName($colour))
    $text = if ($pct -ge 100) { '99' } else { "$pct" }
    $g.DrawString($text, $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 1, $size, $size)), $centre)
    $g.Dispose()
    $handle = $bmp.GetHicon()
    $bmp.Dispose()
    $tray.Icon = [System.Drawing.Icon]::FromHandle($handle)
    # Icon.FromHandle does not own the handle: free the old one by hand, or
    # the process leaks a GDI handle every tick.
    if ($script:iconHandle -ne [IntPtr]::Zero) { [CpuTray.Native]::DestroyIcon($script:iconHandle) | Out-Null }
    $script:iconHandle = $handle
}

$tray = New-Object System.Windows.Forms.NotifyIcon
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$tray.ContextMenuStrip = $menu
$tray.Text = 'CPU'

$script:last = $null
$menu.add_Opening({
    $menu.Items.Clear()
    if ($script:last) {
        $head = 'CPU {0:N0}%' -f $script:last.Total
        if ($script:last.Ghz) { $head += ' - {0:N1} of {1:N1} GHz' -f $script:last.Ghz, ($baseMhz / 1000) }
        $menu.Items.Add($head).Enabled = $false
        foreach ($entry in $script:last.Top) { $menu.Items.Add((Format-Process $entry)).Enabled = $false }
        $menu.Items.Add('-') | Out-Null
    }
    $menu.Items.Add('Open Task Manager', $null, { Start-Process taskmgr }) | Out-Null
    $menu.Items.Add('Quit', $null, {
        $tray.Visible = $false
        [System.Windows.Forms.Application]::Exit()
    }) | Out-Null
    $_.Cancel = $false
})
# Left click opens the same menu. NotifyIcon only does that for the right
# button, and the method that opens it is private.
$showMenu = [System.Windows.Forms.NotifyIcon].GetMethod('ShowContextMenu', [System.Reflection.BindingFlags]'Instance,NonPublic')
$tray.add_MouseUp({ if ($_.Button -eq 'Left') { $showMenu.Invoke($tray, $null) } })

$window = [math]::Max(1, [int]($AlertSeconds / $IntervalSeconds))
$history = New-Object System.Collections.Generic.Queue[double]
$byNameHistory = New-Object System.Collections.Generic.Queue[hashtable]
$script:alerted = $false
$script:lastError = $null
# Ticks left to look for the tray entry. Windows 10 never writes one, so an
# unbounded search would scan the registry every tick for good.
$script:promoteTries = 30
$script:prev = Read-Sample

function Set-AlwaysShown {
    # Windows 11 hides a new tray icon behind the overflow arrow. It records
    # each icon under NotifyIconSettings once the icon has appeared, and
    # IsPromoted = 1 is the "show in the taskbar" toggle from Settings. The
    # entry is keyed by executable, so match powershell.exe and our tooltip.
    $root = 'HKCU:\Control Panel\NotifyIconSettings'
    $found = $false
    foreach ($key in Get-ChildItem $root -ErrorAction SilentlyContinue) {
        $p = Get-ItemProperty $key.PSPath
        if ($p.ExecutablePath -like '*\powershell.exe' -and $p.InitialTooltip -eq 'CPU') {
            if ($p.IsPromoted -ne 1) { Set-ItemProperty $key.PSPath IsPromoted 1 -Type DWord }
            $found = $true
        }
    }
    $found
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $IntervalSeconds * 1000
$timer.add_Tick({
    try {
        $curr = Read-Sample
        $load = Get-Load $script:prev $curr
        $script:prev = $curr
        if (-not $load) { return }
        $script:last = $load
        # On a tick, not at start: the registry entry only exists once the
        # icon has been shown, which on a fresh machine is this run.
        if ($script:promoteTries -gt 0) {
            $script:promoteTries--
            if (Set-AlwaysShown) { $script:promoteTries = 0 }
        }
        $pct = [int][math]::Round($load.Total)
        Set-TrayIcon $pct
        if ($perf -and $baseMhz) { $load.Ghz = $baseMhz * $perf.NextValue() / 100000 }

        $tip = "CPU $pct%"
        if ($load.Ghz) { $tip += ' {0:N1} GHz' -f $load.Ghz }
        if ($load.Top.Count) { $tip += ' - ' + (Format-Process $load.Top[0]) }
        $tray.Text = if ($tip.Length -gt 63) { $tip.Substring(0, 63) } else { $tip }

        $history.Enqueue($load.Total)
        $byNameHistory.Enqueue($load.ByName)
        while ($history.Count -gt $window) { $history.Dequeue() | Out-Null }
        while ($byNameHistory.Count -gt $window) { $byNameHistory.Dequeue() | Out-Null }
        $avg = ($history | Measure-Object -Average).Average
        if (-not $script:alerted -and $history.Count -eq $window -and $avg -ge $AlertPercent) {
            $script:alerted = $true
            $body = (Get-SustainedTop $byNameHistory 3 | ForEach-Object { Format-Process $_ }) -join "`n"
            $tray.ShowBalloonTip(10000, ('CPU at {0:N0}% for {1} s' -f $avg, $AlertSeconds), $body, 'Warning')
        } elseif ($script:alerted -and $avg -lt $AlertPercent * 0.7) {
            # Re-arm only once it has properly calmed down, so a load hovering
            # around the threshold does not notify over and over.
            $script:alerted = $false
        }
    } catch {
        # A process exiting mid-read can fail one tick; the next one is fine.
        # One that fails every tick goes to the log once, so an icon stuck at 0
        # has a reason to read.
        $message = "CPU - $($_.Exception.Message)"
        $tray.Text = $message.Substring(0, [math]::Min(63, $message.Length))
        if ($message -ne $script:lastError) {
            $script:lastError = $message
            Add-Content (Join-Path $env:TEMP 'cpu-tray.log') "$(Get-Date -Format s) $($_ | Out-String)"
        }
    }
})

Set-TrayIcon 0
$tray.Visible = $true
$timer.Start()
[System.Windows.Forms.Application]::Run()

$timer.Dispose()
$tray.Dispose()
if ($script:iconHandle -ne [IntPtr]::Zero) { [CpuTray.Native]::DestroyIcon($script:iconHandle) | Out-Null }
$mutex.ReleaseMutex()
