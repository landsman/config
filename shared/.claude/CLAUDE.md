Every rule lives in [`rules/`](rules/), one file each. This file is the index.

A rule there loads unconditionally unless it declares `paths:` frontmatter,
which scopes it to the files it is about. A rule earns that scoping only when
its trigger is a file path *and* breaking it shows up in a diff — GitHub Actions,
Forgejo Actions, Makefiles, shell scripts, writing for agents, the order inside
a source file, TypeScript imports, ts-pattern, SVG icons, SQL files, case twins, Docker Compose files and the UI thread are the thirteen so far. The rest override a
default I would otherwise fall back to, so they have to be in context before
the mistake, not after.

| Rule | Applies when |
|------|--------------|
| [Where the repos live](rules/where-repos-live.md) | finding a repo on disk, and which ones may be named in public |
| [Reporting data and metrics](rules/reporting-data.md) | a number gets reported — a query, a benchmark, a count — or an optimisation is kept on one |
| [Localisation](rules/localisation.md) | user-facing text gets written — a label, an error, an email |
| [Attribution](rules/attribution.md) | anything leaves the machine or gets committed |
| [Commit messages](rules/commit-messages.md) | writing a commit or a PR title |
| [Short, and explains more](rules/terse-prose.md) | writing a code comment, a PR description, an error message, release notes, an explanation |
| [Linking to work](rules/linking-work.md) | a PR, MR, issue or CI run is mentioned, or a file I am meant to look at |
| [Text to paste](rules/text-to-paste.md) | a draft goes in front of me to copy elsewhere — a comment, a reply, an email |
| [Git history](rules/git-history.md) | amend, squash, rebase, force-push |
| [Pushing to a pull request](rules/pushing-to-a-pr.md) | pushing to a branch whose PR is older than fifteen minutes, and answering its review comments |
| [Work that belongs to this session](rules/session-scope.md) | a PR, issue or CI link arrives with a request to change it: check it fits this session first |
| [Reuse before adding](rules/reuse-before-adding.md) | a new hook, script, target, rule, skill, component or helper is about to be written — search for one that does a neighbouring job and extend it first |
| [Worktrees](rules/worktrees.md) | an agent is about to change a repo |
| [Subagents](rules/subagents.md) | work is about to be handed to a subagent or run in the background |
| [Everything as code](rules/everything-as-code.md) | a machine, a service or a setting on one of my devices is about to be changed |
| [GitHub Actions](rules/github-actions.md) | writing under `.github/` — scoped; read it before creating one |
| [Forgejo Actions](rules/forgejo-workflows.md) | writing under `.forgejo/workflows/`, or porting a workflow from GitHub — scoped; read it before creating one |
| [Makefiles](rules/makefiles.md) | writing a `Makefile` — scoped; read it before creating one |
| [Writing for agents](rules/writing-for-agents.md) | writing a rule, a skill or a reference an agent loads: a short list, details opened one at a time — scoped; read it before creating one |
| [Shell in a config file](rules/shell-in-config.md) | shell goes inside a YAML or a Makefile |
| [Shell scripts](rules/shell-scripts.md) | writing a `.sh` file or its `.test.sh`, and the target that runs them — scoped; read it before creating one |
| [The UI thread does no I/O](rules/ui-thread.md) | writing a `.kt` or `.swift` file: a database, disk or network call never runs on the thread that draws, constructors and first reads included; scoped, read it before creating one |
| [Order inside a source file](rules/source-file-order.md) | writing a `.ts`, `.tsx` or `.kt` file: the main thing first, details below, types beside their owner — scoped; read it before creating one |
| [Imports in TypeScript](rules/ts-imports.md) | an import leaves its folder: a `#alias` from `package.json`, never `../` — scoped; read it before creating a `.ts` or `.tsx` file |
| [Branching in TypeScript](rules/ts-pattern.md) | a branch on the shape of one value: a ts-pattern `match` ending in `.exhaustive()`, not a `switch` — scoped; read it before writing a `switch` in a `.ts` or `.tsx` file |
| [SVG icons are files](rules/svg-icons.md) | an icon goes into a component or a template: an `.svg` file, recoloured by a CSS mask, never inline markup — scoped; read it before drawing an icon |
| [SQL is a file](rules/sql-files.md) | SQL is written by hand in code: a `.sql` file in a `queries/` folder beside its caller, never a string — scoped; read it before writing a query |
| [Case twins](rules/case-twins.md) | two names in one scope that differ only in case or separators (`MAILS`, `mails`): a name for what tells them apart, and a lint in CI; scoped, read it before naming a member in a `.ts`, `.tsx`, `.js`, `.jsx`, `.mjs`, `.kt` or `.java` file |
| [Docker Compose files](rules/docker-compose.md) | writing a compose file; first of all a published port is `"127.0.0.1:8080:80"`, never `"8080:80"`, which opens it to the whole network; scoped, read it before creating one |
| [The database is the source of truth](rules/source-of-truth.md) | state is about to live outside the database — memory, a session, a cache, a queue — or two writers race |
| [Brain](rules/brain.md) | researching something, or asked to remember it for later |
| [Deep research](rules/deep-research.md) | a research needs many sources, a new dependency included — it goes to Perplexity as a prompt, unless I say to do it myself |
| [Browser automation](rules/browser-automation.md) | a web app gets opened to check or drive it |
| [Files I edit too](rules/files-i-edit-too.md) | writing to a document or a spreadsheet I may have changed since you read it |

The folder name is not a preference: `rules/` and `CLAUDE.md` are the only two
things Claude Code loads on its own. A folder named anything else is inert
unless this file imports it with `@`. The rules themselves live one level out,
at `~/.agents/rules/`, shared with every other agent — `rules/` here is a
symlink to them, which the loader follows. After changing the layout, check `/context`
— unconditional rules show up under **Memory files**, and one that quietly
stopped loading looks exactly like one being ignored.
