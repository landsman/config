---
name: pr-watch
description: Load when I type /pr-watch with a pull request URL, or ask to watch a PR, wait for its CI, or keep an eye on its comments until it is merged. Carries the script that prints only what changed since the last look (new comments, finished checks with a failed job's log and exit code, merged or closed), how to wait on it in the background, and the loop around it.
trigger-keywords: pr-watch, watch the pr, hlídej pr, počkej na ci, wait for ci
---

# Watching a pull request

**Read the PR through the script, never by polling `gh` or a forge's tools in
a loop.** It prints only what is new since its last call, and `wait` stays
silent until there is something to do, so a quiet PR costs no tokens at all.

    W=~/projects/landsman/config/bin/git/pr-watch.ts
    $W check <url>   # what changed since the last look, now
    $W wait <url>    # polls quietly; exits only when there is work

`wait` exits on a new comment, on CI settled with a failure, or on the PR
merged or closed. Green CI and a job failing while others still run do not
wake you. A failed GitHub Actions job comes with its exit code and the last 40
lines of its log before cleanup, so open the log only when that is not enough.
**The output ends in what to do**: it is the prompt you wake up to.

## The loop

1. **`check` once** in the foreground: the first look prints the whole state.
2. **Do what its last lines say**, and nothing they do not.
3. **`wait` in the background** (`run_in_background`), and end the turn. Its
   exit wakes you; go back to 2.
4. **Stop** when the output says the PR is merged or closed.

Never merge.

## Forges

- **GitHub**: through Octokit with the token `gh auth login` keeps (`GH_TOKEN`
  wins).
- **Forgejo and Gitea**, any host whose URL has `/pulls/`: their REST API, with
  a read-only token per host in `~/.config/pr-watch/<host>.token`, or none for a
  public repo. Not through the forgejo MCP: a background script cannot use it,
  and an agent polling it is the cost this avoids. A 404 that names the token
  file means it is missing: making one is in `.docs-llm/mcp-servers.md`, "The
  pr-watch token", and a person does it, never the agent.
- **Anything else** is refused with `<host> is not supported yet`: watch it by
  hand with the commands in [pr-review](../git-pr-review/SKILL.md).

`Cannot find package 'octokit'` means the dependencies under `bin/` were never
installed on this machine: `cd ~/projects/landsman/config/bin && bun install
--frozen-lockfile`.
