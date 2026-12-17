# Work that belongs to this session

**A link to a PR, an issue or a CI run, with a request to change something
about it, is checked against this session first.** I often paste into the wrong
window, and a rebase, a push or replies to review comments on the wrong thing
is work to undo, on a branch that is not mine to touch from here.

Unless the link clearly fits what this session has been doing, do not start.
Reply in two or three lines (what the link is, what this session has been
doing) and ask whether to continue. A different project is not a reason to
proceed. Read the link read-only first, with the signed-in tool for its host;
for another repo the URL alone is enough. A question about the link just gets
answered. With nobody to ask (a loop, a background run), stop and report.

In Claude Code a UserPromptSubmit hook (`bin/agents/skill-reminder.ts`) spots
such a link, adds the repo and branch, and warns me on screen when the repo
differs. Elsewhere this paragraph is all there is.
