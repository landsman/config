# Browser automation: why it is set up this way

Background for `~/.agents/rules/browser-automation.md`. Nothing here is needed to
follow that rule, which is why this sits outside `rules/` and is never auto-loaded:
only `rules` and `skills` are linked into `~/.claude`, so nothing scans `caveats`.
Read it when the setup breaks, when a machine is new, or when someone proposes
simplifying one of these away.

## Why not my own browser

Claude in Chrome sees every browser that has the extension, and left alone it drives
the one I work in. Every action pulls focus mid-typing, `resize_window` for a narrow
viewport shrinks the window I am using rather than a tab, and a click lands inside my
signed-in sessions as me.

## Why an instance and not a profile

Profiles of one browser share one process, and the "Claude started debugging this
browser" banner then shows in every window of that process, mine included. Only its
own `--user-data-dir` makes it a process of its own.

## Why a different application, on macOS

Its own `--user-data-dir` is still not enough. LaunchServices routes an `http` URL to
a **bundle id**, not to a process, and the data directory is internal to Chrome, so
the instance and my own browser were one application as far as the system was
concerned. With both running, `open https://…` went to whichever had registered
first, and there is no setting for it:

```
$ lsappinfo find bundleID=com.google.Chrome
ASN:0x0-0xd50d5-"Google_Chrome":   pid 21620   # the instance, registered first
ASN:0x0-0x798798-"Google_Chrome":  pid 36519   # mine, restarted later
```

The instance is long-lived by design, my own browser restarts for updates, and from
that moment every link I clicked in the terminal opened in the browser I am never
meant to look at. Ghostty cannot help: it has `link-url` for detection and hands the
URL to the OS, with no configurable opener.

Chrome Canary is `com.google.Chrome.canary`, a bundle of its own, so the two are
always distinguishable. Same engine, and the profile is what carries the extension and
the sign-ins, so nothing else changed. Verified 2026-09-21: `open <url>` moved a
marked tab from 0 to 1 in my own browser and left the instance at 0.

**Linux does not have this problem.** `xdg-open` runs `google-chrome`, which forwards
the URL to whatever instance holds the default data directory.

## First start on a machine

Chrome Canary comes from the Brewfile, so `make apps` has installed it. In the
instance's window, once:

1. Install the Claude extension:
   <https://chromewebstore.google.com/detail/claude/fcoeoabgfenejglbffodgkkbkcdhcgfn>
2. Sign in to whatever it is going to check.

A machine whose `~/.chrome-ai-e2e` was made by plain Chrome skips both: the extension
and the sign-ins live in the data directory, not in the application, so Canary opens
it as it stands. That is one-way, because Canary writes back a newer profile version
and plain Chrome then refuses the directory. Nothing needs it to.

There used to be a third step, *Settings → On startup → Continue where you left off*.
`--restore-last-session` in the start command does the same and cannot be forgotten,
so the step is gone. Verified by quitting the instance with a marked tab open and
finding it restored after a relaunch.

## Why the focus comes back on its own

A browser tool call can bring the instance to the front, and Chrome has no
setting against it. Watched on 2026-12-23 with `lsappinfo listen
+becameFrontmost`: chrome-devtools `new_page` did it (unless given
`background: true`), and so did a `take_screenshot` that selected another page.
Claude in Chrome's navigate, new tab and screenshot did not, at least with the
window visible on its own display. So every browser tool call is wrapped in
hooks, `ai-e2e.sh focus save` before and `focus restore` after, the latter also
on `PostToolUseFailure`, since a failed call may have raised the window too.
The app that was in front gets the focus back, if the instance took it. Each
call keeps its own file, keyed by the hook's `tool_use_id`, so parallel calls
and other sessions do not erase each other's, and an app quit in the meantime
is not relaunched. When I was already looking at the instance, nothing moves. The
start itself uses `open -g`, so a fresh instance opens behind me. The window
still flashes to the front for the length of one call; only the extension could
stop that.

## Smaller things that cost an hour each

- **`set -- $L` does not word-split in zsh.** The whole geometry lands in `$1` and the
  instance starts with `--window-size=,`, silently, for months. That was the start
  command pasted from the rule into whatever shell ran it; it is
  `bin/chrome/ai-e2e.sh` now, bash, with a self-check.
- **`google-chrome-canary` is not a cask.** The name is `google-chrome@canary`, and
  `make apps-test` only parses the Brewfile as Ruby, so it does not catch a wrong one.
- **The pairing prompt is a broadcast.** `switch_browser` opens it in every connected
  browser, which is why the rule reads the `deviceId` off disk instead.
- **One connected browser needs no confirmation.** The tool only asks which to use
  when more than one is listed, so with the extension disabled in my own browser the
  choice stops being a question. Suggest that once if I keep being asked.

## Why the DevTools MCP goes through a port

[chrome-devtools-mcp](https://github.com/ChromeDevTools/chrome-devtools-mcp) can
reach a browser three ways, and only `--browser-url` reaches this one:

- **Its own launch** is a Chrome with a profile of its own, never signed in, which is
  the same problem as the Playwright MCP.
- **`--autoConnect`** (Chrome 144+) reads the port from `DevToolsActivePort` in
  the data directory given by `--user-data-dir`, so it can reach this instance too.
  But remote debugging has to be switched on in `chrome://inspect`, and Chrome asks
  in a dialog before letting the server in.
- **`--browser-url http://127.0.0.1:9222`** attaches to the port that `ai-e2e.sh`
  opens, with no dialog. Chrome opens such a port only on a data directory that is
  not the default, and binds it to localhost.

The price is that the port has no authentication: any process on this machine can
drive the instance, including whatever is signed in there. That is acceptable only
because the instance holds nothing but what I signed into for testing.

The server runs with `--no-usage-statistics`, which stops usage reports to Google,
and `--no-performance-crux`, which stops it sending trace URLs to the CrUX API. The
version is pinned, because the server sees everything in the browser.
1.11.0 was checked on 2026-10-21 against a headless Canary 158: 32 tools, and a
trace of example.com. 1.17.0 on 2026-12-23: it starts with these flags and lists 38
tools. It runs with `--background-new-pages` (1.14.0 and later), so every `new_page`
opens behind the app I am in, whatever the call passes; `bringToFront` is only ever
called by `select_page` when asked to.

## Not the profile in git

Backing `~/.chrome-ai-e2e` up into this repo was considered and dropped. It is a
gigabyte of mostly cache, it holds cookies and an encryption key tied to this
machine's Keychain, and this repo is public. It would also not restore what matters,
since those cookies are undecryptable elsewhere. What belongs in the repo is what
makes the instance reproducible, and that is already here: the cask in the Brewfile,
the flags in the start command, and these two documents.
