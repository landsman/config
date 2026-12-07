---
name: app-walkthrough
description: Load when asked to go through an app, a screen or a flow and file or fix what looks bad or breaks ("projdi aplikaci", "otestuj dev", "walk the app", "find what's wrong and fix it"), and before opening a pull request that changes what a screen shows. Carries how to capture a finding (screenshot or recording), how to name and attach it to the issue, the before/after pair a pull request carries, what may never be in a capture, and what to do when an attachment cannot be uploaded.
trigger-keywords: projdi aplikaci, projdi appku, otestuj, walkthrough, walk the app, screenshot*, screen recording, nahrávk*, before/after
---

# App walkthrough

**Every finding and every visible fix carries its picture.** An issue without one
makes the reader reproduce it; a pull request without a before and after makes the
reviewer run the branch. The picture is the cheapest proof there is.

1. **Where**: the browser instance the [browser automation](../../rules/browser-automation.md)
   rule names, never the one the user works in.
2. **Width**: a phone first: 390 × 844, then 320 × 568 for anything that could
   overflow. Desktop (1280) only when the finding is about it.
3. **Clean frame**: scrolled to the top or to the subject, the dev-tools overlay
   removed (Vaadin: `copilot-main`, `vaadin-dev-tools`), the page fully loaded:
   wait for a text on it, never for a fixed time.
4. **Measure, then picture**: say the number that proves it (`scrollWidth` 352
   in a 320 viewport, a button 20 px tall); the screenshot shows it, the number
   makes it checkable.
5. **Screenshot or recording**: a still for a state, a recording for a flow
   (a click that does nothing, a jump, a wrong order of steps). Chrome DevTools MCP
   records with `screencast_start` / `screencast_stop`.
6. **Files**: into the project's screenshots folder (gitignored), one folder per
   issue or pull request: `issue-<n>/` or `pr-<n>/`, files numbered in reading
   order, `1-before`, `2-after`, `3-320px`, in whatever format the capture came in.
7. **Size**: small enough to open fast; a recording cut to the seconds that matter.
8. **Attach**: to the issue or the pull request, not only to the chat. Forgejo:
   `~/projects/landsman/config/bin/forgejo/attach.ts <owner>/<repo> <number> -m "<one line>" <file>...`
   uploads from disk and posts one comment showing them; it prints the comment's
   URL. With `-d` the pictures go into the description instead, for an issue or
   a pull request you have just opened. The token is set up once, as
   [`.docs-llm/mcp-servers.md`](../../../../.docs-llm/mcp-servers.md#the-attachments-token)
   says. Never pass an image through the forgejo MCP as base64: about 20k tokens a
   screenshot, and a video does not fit. GitHub: `gh` cannot upload; ask the user
   to drag the file into the comment.
9. **When it cannot be attached** (no token yet, GitHub): send the
   file to the user with the harness's file tool, write in the issue that a
   picture exists and what it shows, and say so in the reply. Never leave a
   comment that promises a picture which is not there.
10. **The pull request**: a before from the target branch (or the deployed
    environment that does not have the change yet) and an after from the branch,
    same width, same language, same data. Make the data if there is none: a
    sale, a link, a long name, the largest amount the form takes.
11. **Never in a picture**: real customer data, a real person's name or e-mail
    other than a test account, a token, a password, a payment card, an IBAN that is
    not a published test one, and, in a public repo, a client's name or domain.
12. **Then the user**: send the files with the harness's file tool as well, one
    caption per pair ("before: amount twice; after: once"), and open the folder.
