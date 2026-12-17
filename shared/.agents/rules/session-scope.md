# Work that belongs to this session

**A link to a PR, an issue or a CI run, with a request to act on it, is first
checked against this session. If it does not look like what this session is
about, stop and say so before changing anything.** I often paste into the wrong
window, and a rebase, a push or replies to review comments on the wrong thing
is work to undo, on a branch that is not mine to touch from here.

Read the link first, read-only. If it is another repo, or this session has
never dealt with it, answer in two or three lines (what the link is, what this
session has been doing) and ask whether to continue. Do not start meanwhile, and
another project is no permission. After I confirm, carry on; a second link
needs its own check. A question about the link needs no confirmation.

In Claude Code a UserPromptSubmit hook (`bin/agents/skill-reminder.ts`) spots
such a link in the prompt and adds the repo and branch facts. Where it does not
run, this paragraph is all there is.
