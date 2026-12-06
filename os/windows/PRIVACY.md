# What Windows sends to Microsoft, and what is off here

`apply.ps1` turns off what Windows 11 Pro lets a policy turn off, and leaves
alone what keeps the machine patched and protected. Nothing here makes Windows
silent: on Pro, *Required* diagnostic data is the floor, and updates, Defender,
the Store and activation talk to Microsoft by design.

Checked against Microsoft's policy pages on 2026-12-04; not yet measured with
a packet capture on the T480.

The per-user values (`HKEY_CURRENT_USER`) land in the account `apply.ps1` runs
elevated as, which is mine: the UAC prompt elevates the signed-in admin, not
another account. Other accounts, and ones created later, get none of them; the
app removal is the one step that reaches every account.

## Off

| What | How | File |
|------|-----|------|
| Diagnostic data down to Required, crash report uploads, feedback prompts | policy | [`privacy.reg`](registry/privacy.reg) |
| Advertising ID, tailored offers, third-party Spotlight content | policy | `privacy.reg` |
| Activity history, cloud clipboard, Phone Link, cross-device apps, settings sync | policy | `privacy.reg` |
| Online speech recognition, typing and inking sent to Microsoft | policy | `privacy.reg` |
| Location and Find my device; the time zone no longer sets itself, so set it by hand after travelling | policy | `privacy.reg` |
| Recall, AI in Paint and Notepad | policy | `privacy.reg` |
| OneDrive and Bing highlights in Search, location in Search | policy | `privacy.reg` |
| Start's Recommended section and suggested sites, account nags in Start | policy | `privacy.reg` |
| Widgets and their news feed | policy | `privacy.reg` |
| Edge: diagnostic data, browsing data for ads, startup boost, background mode | policy | `privacy.reg` |
| Uploading updates to other PCs (Delivery Optimization peers) | policy | `privacy.reg` |
| OneDrive signing itself in, its traffic before sign-in, moving Desktop and Documents | policy | `privacy.reg` |
| Tips, suggested apps, ads in Start, Settings and the lock screen | per-user value | [`no-suggestions.reg`](registry/no-suggestions.reg) |
| Bing results for what is typed in Start | firewall rule on `SearchHost.exe` | `apply.ps1` |
| The Copilot app, the Phone Link app | removed by package name | `apply.ps1` |

## What Pro will not turn off

Microsoft's pages say so per policy; these were checked on 2026-12-04:

- **Diagnostic data off.** `AllowTelemetry = 0` is accepted and reads as `1`
  on Pro ([System CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-system)).
  Stopping the DiagTrack service would go further, but is unsupported and not
  done here.
- **Bing in Start search.** `ConnectedSearchUseWeb` is Enterprise and
  Education only ([Search CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-search)),
  hence the firewall rule.
- **Suggested apps and Spotlight.** `DisableWindowsConsumerFeatures` and
  `DisableWindowsSpotlightFeatures` are Enterprise and Education only
  ([Experience CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-experience)),
  hence `no-suggestions.reg`, whose values are undocumented and can change in
  a feature update.
- **Copilot, shopping, sidebar and search suggestions in Edge**, while Edge is
  signed in with a Microsoft account: those policies say *Applies to a profile
  that is signed in with a Microsoft account: No*
  ([SearchSuggestEnabled](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/searchsuggestenabled)).
  Turn them off in Edge's own settings, or set `BrowserSignin = 0` and lose sync.
- **AI in Photos.** No policy; removing `Microsoft.Windows.Photos` is the only
  switch, and takes the viewer with it.

## On, on purpose

- **Windows Update, Defender and its signature updates, the Store, winget, activation.**
- **Defender cloud protection and automatic safe samples.** Cloud protection
  sends file metadata; safe samples can send an `.exe` or `.dll` it asks for.
  To never send samples: `Set-MpPreference -SubmitSamplesConsent NeverSend`,
  at the cost of block-at-first-sight.
- **SmartScreen in Edge**, see [CAVEATS.md](CAVEATS.md).
- **Certificate updates, time sync, the network connectivity check.** Turning
  them off breaks TLS, sign-ins or the Wi-Fi status.
- **Local clipboard history (Win+V)**, which never leaves the machine.

## Checking it

`edge://policy` lists Edge's policies and whether each applied. For Windows:

```
reg query HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection
Get-NetFirewallRule -Name config-block-searchhost
Get-AppxPackage -AllUsers Microsoft.Copilot
```

The first shows `AllowTelemetry 0x1`, the second one rule, the third nothing.
