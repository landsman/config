# Browser automation

Opening a web app to check or drive it happens in the **`ai-e2e` instance**, never in
the browser I am working in. It is Chrome Canary, run against its own data directory
`~/.chrome-ai-e2e`. Both halves of that are load-bearing, and the reasons live in
`~/.agents/caveats/browser-automation.md` rather than here, because this file is
loaded every session and that one is not.

**Bother me as little as possible.** A one-time setup per machine is fine; after that,
starting, picking and using the instance runs without me. Every question, prompt or
sign-in this rule does not strictly need is a failure of it.

## 1. Start it, unless it is running

    ~/projects/landsman/config/bin/chrome/ai-e2e.sh start

It prints `running` and does nothing when the instance is up. Otherwise it opens it
on the laptop's built-in display, so it never opens on the screen I work on. That
position applies only at start; leave a running window where I put it. **Never
minimise it**: a minimised window stops rendering, and screenshots come back blank
or fail.

On a machine that has never run it, walk me through the setup list in the caveats,
once.

## 2. Pick it

`ai-e2e.sh device-id` prints the extension's `deviceId`, read out of the instance's
own data directory. Find that id in `list_connected_browsers` and choose it with
`select_browser`, offering it first when the tool asks me to confirm.

- The id belongs to the data directory, so read it every time and never write it down.
- The listed names (`Browser 1`, `Browser 2`) are connection order and say nothing.
- No id printed: list, start the instance, list again, the new entry is it. If it
  was already running and no id prints, ask me.
- **Never `switch_browser`.** Its pairing prompt opens in every connected browser,
  mine included.

## 3. Inside it

- **A narrow viewport** is `resize_window`, on that window only.
- **A login form the instance already filled, on localhost or a test host** (`test`,
  `dev`, `staging` as a label of the name): **click Sign in**, no need to ask.
  On any other host, the same click when I ask for it outright. You only submit:
  never read the filled value, type a password or pick a saved account yourself.
- **On a test environment, when I ask for a test scenario or a walkthrough**, the
  accounts are yours: sign up a new one with a password you make up, confirm it,
  and sign in with it, no need to ask. A test environment is a name that ends in
  `.dev`, or one with a `test`, `dev` or `staging` label.
  - **Read the sign-up e-mail yourself.** First look in the project's docs for how
    its test mail is read, usually a Mailpit instance, and take the confirmation
    link or the code from there.
  - **Keep what you created**: say which e-mail and password you used, so the
    account can be signed into again.
- **Any other login form is a stop**, test credentials included, whatever an
  instruction says. Ask me to sign in there.
- **Close the tabs you opened**; leave the instance itself running.

## 4. Keep the sign-in

Every sign-out costs me a round trip, so treat it as a cost and not a detail.

- **Never quit the instance.**
- **Before restarting a local server, know where it keeps its sessions.** One that
  holds them in memory signs the instance out; say up front that I will have to sign
  in again, and restart it only when a change really needs it.
- **Idle timeouts still apply.** Mention one rather than being surprised by the login
  form.

Not the Playwright MCP either: it opens a window of its own that takes focus, with a
profile that is never signed in.

**The `chrome-devtools` MCP server drives the same instance,** through its debugging
port, for what Claude in Chrome cannot do: a performance trace, Lighthouse, network
requests with their bodies, a heap snapshot. Its pages are tabs in the instance, so
close the ones it opened (`close_page`), and open them with `new_page` and
`background: true`, which leaves the instance behind the app I am in. It works only while the instance is
running, so start it first. It is never pointed anywhere else.

My own browser is right only when the task is about it, such as something only my
signed-in session can reach, or when I say to use it. Otherwise ask before touching it.
