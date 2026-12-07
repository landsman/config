---
name: pr-watch
description: Load when I type /pr-watch with a pull request URL, or ask to watch a PR, wait for its CI, or keep an eye on its comments until it is merged. Carries the script that prints only what changed since the last look (new comments, finished checks with a failed job's log and exit code, merged or closed), how to wait on it in the background, and the loop around it.
trigger-keywords: pr-watch, watch the pr, hlídej pr, počkej na ci, wait for ci
---

# Watching a pull request

**Read the PR through the script, never by polling `gh` or a forge's tools in
a loop.** It prints only what is new since its last call, so a long watch costs
a few short reads instead of the whole PR every time.

    W=~/projects/landsman/config/bin/git/pr-watch.ts
    $W check <url>   # what changed since the last look, now
    $W wait <url>    # blocks until there is news, at most an hour

News for `wait` is a new comment, the PR merged or closed, or CI settled with
at least one check finished; a single job finishing while others run is not.
A failed GitHub Actions job comes with its exit code and the last 40 lines of
its log before cleanup, so open the log only when that is not enough.

## The loop

1. **`check` once** in the foreground: the first look prints the whole current
   state.
2. **Act on it**: comments by the [pr-review](../git-pr-review/SKILL.md) skill,
   a failed check by fixing it in a new commit. Check the PR is still open
   before pushing ([pushing to a PR](../../rules/pushing-to-a-pr.md)).
3. **`check` again after replying or pushing.** Replies go out under my
   account, and this marks them as seen, so the next step does not wake on them.
4. **`wait` in the background** (`run_in_background`), and end the turn. Its
   exit wakes you with the output; go back to 2.
5. **Stop** when the output says `merged` or `closed`, or `nothing new` twice
   in a row, and tell me in one line, with the PR's URL.

Never merge.

## Forges

GitHub only, through Octokit with the token `gh auth login` keeps (`GH_TOKEN`
wins). Another host is refused with `<host> is not supported yet`: watch it by
hand with the commands in [pr-review](../git-pr-review/SKILL.md), or on Forgejo
with the [forgejo](../git-forgejo/SKILL.md) skill.

`Cannot find package 'octokit'` means the dependencies under `bin/` were never
installed on this machine: `cd ~/projects/landsman/config/bin && bun install
--frozen-lockfile`.
