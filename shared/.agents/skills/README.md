# Skills

One folder per skill, flat: Codex and Claude Code look exactly one level deep
for `<folder>/SKILL.md`, so a skill in a subfolder never loads. The folder's
prefix is its area and sorts a listing; this index adds what each one is for.
A row's text is the skill's `name:`, which is its `/command`. `make
skills-index-test` fails when a skill has no row.

## UI and UX

| Skill | For |
|-------|-----|
| [app-walkthrough](ui-walkthrough/SKILL.md) | going through an app: a picture with every finding, a before and after with every visible fix |
| [calm-ui](ui-calm/SKILL.md) | what a UI does around an action: one loading state, no toasts, Enter submits |
| [modal-dialogs](ui-modal-dialogs/SKILL.md) | the one modal design every project shares |
| [optical-centre](ui-optical-centre/SKILL.md) | a lone block in a large empty area, placed above the middle |
| [mobile-first](ui-mobile-first/SKILL.md) | layout with the phone as the base case |
| [react](ui-react/SKILL.md) | where the logic of a component goes, its tests, and browser-only state without a hydration mismatch |
| [tanstack-start](fe-tanstack-start/SKILL.md) | a Start route, loader or build config, and keeping its PageSpeed up |
| [typescript](fe-typescript/SKILL.md) | types proved by a rejected use, `satisfies` over annotations, parsing over `as`, what `strict` leaves off |

## Backend and data

| Skill | For |
|-------|-----|
| [spring-boot](be-spring-boot/SKILL.md) | Boot 3 against Boot 4, uploads and container memory, transactions, error handling |
| [orm](be-orm/SKILL.md) | Hibernate, JPA and Doctrine: N+1, fetch plans, batches |
| [postgres](be-postgres/SKILL.md) | tables, indexes, upserts, contended writes, live migrations |
| [sqlite](be-sqlite/SKILL.md) | `:name` parameters, bun:sqlite strict mode, another app's database read-only, tests |
| [liquibase](be-liquibase/SKILL.md) | changelogs and what makes a changeset immutable |
| [caching](be-caching/SKILL.md) | when a cache is justified, keys, invalidation |
| [kotlin](be-kotlin/SKILL.md) | own file or nested, enums, a member shadowing an import, money, what gets a unit test |
| [java](be-java/SKILL.md) | text a person pasted (Unicode spaces, `Locale.ROOT`), what a null lookup means, ambiguous matches, parsing outside data, money, tests |

## Testing

| Skill | For |
|-------|-----|
| [e2e-tests](test-e2e/SKILL.md) | browser end-to-end suites and the CI job that runs them |

## Review

| Skill | For |
|-------|-----|
| [doubt-review](review-doubt/SKILL.md) | a cold subagent tries to disprove a claim before anything rests on it |
| [case-twins](review-case-twins/SKILL.md) | the CI lint against names that differ only in case or separators: oxlint, ESLint, detekt, ArchUnit |

## Operations

| Skill | For |
|-------|-----|
| [live-upgrade](ops-live-upgrade/SKILL.md) | an upgrade, migration or restore on a live service: real release notes, the runbook checked on the box, a backup that can bring it back |

## Git, forges and CI

| Skill | For |
|-------|-----|
| [commit-messages](git-commit-messages/SKILL.md) | commit subjects and PR titles |
| [fork](git-fork/SKILL.md) | forking a repo on any forge, always as `fork-<repo>` |
| [forgejo](git-forgejo/SKILL.md) | anything on git.insuit.cz |
| [forgejo-workflows](git-forgejo-workflows/SKILL.md) | writing or porting a Forgejo Actions workflow |
| [pr-review](git-pr-review/SKILL.md) | review comments on a PR: decide, fix, reply in the thread, resolve |
| [pr-watch](git-pr-watch/SKILL.md) | `/pr-watch <url>`: only what changed on a PR (comments, CI, merged), waited on in the background |

## Dependencies and research

| Skill | For |
|-------|-----|
| [dependencies](research-dependencies/SKILL.md) | choosing a new dependency, checking its vulnerabilities |
| [perplexity-research](research-perplexity/SKILL.md) | a deep-research prompt, and taking its answer back |
| [brain](research-brain/SKILL.md) | reading from and writing to the long-term notes |

## Writing

| Skill | For |
|-------|-----|
| [terse-prose](write-terse-prose/SKILL.md) | comments, PR bodies, error messages cut to their core |
| [blog](write-blog/SKILL.md) | an insuit.cz post from a topic or from this session, ending as a hidden MDX file in a PR |
| [bro](write-bro/SKILL.md) | the last answer again, in plain language |
