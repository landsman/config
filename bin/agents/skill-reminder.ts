#!/usr/bin/env bun
// UserPromptSubmit hook, two jobs on one process start. A prompt that names a skill's
// topic gets a reminder to load it. A prompt that links a PR, an issue or a CI run gets a
// reminder to check that the link belongs to this session (rules/session-scope.md).
//
// A skill opts in with `trigger-keywords:` in its SKILL.md frontmatter, comma
// separated, matched case-insensitively as whole words. A trailing `*` matches
// any ending, because Czech inflects: `commit*` catches "commitu" and "commity",
// where a plain `commit` would not. Diacritics are dropped on both sides, so
// `komentář*` also catches "komentar" typed without them. Only user skills
// (~/.claude/skills, which is ~/.agents/skills) and the project's own
// .claude/skills are read; a skill already loaded this session is not reminded of
// again.
//
// Adapted from skill-keyword-reminder in github.com/fprochazka/claude-code-plugins.
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join } from "node:path";
import { answer, event } from "@lib/hook";
import { fold, frontmatter } from "@lib/text";
import { calls } from "@lib/transcript";

type Skill = { name: string; keywords: string[] };
type Link = { url: string; path: string };

// A word character in any script, as Python's \w; JavaScript's own \w is ASCII only.
const WORD = String.raw`[\p{L}\p{N}_]`;

function skillFiles(): string[] {
	const dirs = [join(homedir(), ".claude/skills")];
	if (process.env.CLAUDE_PROJECT_DIR)
		dirs.push(join(process.env.CLAUDE_PROJECT_DIR, ".claude/skills"));
	return dirs
		.filter(existsSync)
		.flatMap((dir) => readdirSync(dir).map((name) => join(dir, name, "SKILL.md")))
		.filter(existsSync)
		.sort();
}

function skill(path: string): Skill {
	const meta = frontmatter(readFileSync(path, "utf8"));
	const keywords = (meta["trigger-keywords"] ?? "")
		.split(",")
		.map((k) => fold(k.trim()))
		.filter(Boolean);
	return { name: meta.name || basename(dirname(path)), keywords };
}

/** Whether the prompt holds one of the keywords as a whole word, `x*` with any ending. */
function mentions(prompt: string, keywords: string[]): boolean {
	const words = keywords.map((k) =>
		k.endsWith("*") ? `${RegExp.escape(k.slice(0, -1))}${WORD}*` : `${RegExp.escape(k)}(?!${WORD})`,
	);
	return new RegExp(`(?<!${WORD})(?:${words.join("|")})`, "iu").test(prompt);
}

const CODE_FENCE = /```[\s\S]*?```/g;
// Any host: a forge is told by the path, and a false hit costs one line of context.
const FORGE_LINK =
	/https?:\/\/[^\s/]+\/([^\s?#]+?)\/(?:-\/)?(?:pull|pulls|merge_requests|issues|actions\/runs|pipelines|jobs|runs|pullrequest|work_items)\/\d+/giu;
// A prompt that starts one of these hands over a link on purpose.
const LINK_ON_PURPOSE = /^\s*\/(?:pr-watch|loop|steward|ship)\b/u;

/** The PR, MR, issue and CI run links in a prompt, apart from the ones inside a code block.
 *  `path` is the repository's path in the link (`owner/repo`, nested groups, Azure's
 *  `org/project/repo`), lower case. */
function links(prompt: string): Link[] {
	return [...prompt.replace(CODE_FENCE, "").matchAll(FORGE_LINK)].map((match) => ({
		url: match[0],
		path: match[1].toLowerCase().replace("_git/", ""),
	}));
}

function git(cwd: string, ...args: string[]): string {
	try {
		return execFileSync("git", ["-C", cwd, ...args], { encoding: "utf8", stdio: "pipe" }).trim();
	} catch {
		return "";
	}
}

/** A remote's repository path, whatever its form: `git@host:o/r.git`, `https://token@host/o/r`,
 *  `ssh://git@host/o/r`, Azure's `v3/org/project/repo`. */
function repositoryPath(remote: string): string {
	return remote
		.toLowerCase()
		.replace(/^[a-z+]+:\/\//, "")
		.replace(/^[^@/]*@/, "")
		.replace(/^[^/:]+[:/]/, "")
		.replace(/\.git$/, "")
		.replace("_git/", "");
}

/** What to tell the model about a link that may not belong to this session. A fresh session in
 *  this repository gets the same words: the model has the conversation, a regex does not. */
function linkReminder(link: Link, cwd: string) {
	const origin = git(cwd, "remote", "get-url", "origin");
	const branch = git(cwd, "branch", "--show-current") || "none";
	const ownPath = repositoryPath(origin);
	const inThisRepository = ownPath === link.path || ownPath.endsWith(`/${link.path}`);
	const where = inThisRepository
		? `in this repository (branch ${branch})`
		: `a different repository from this session (${origin || cwd}, branch ${branch})`;
	const context =
		`The prompt links ${link.url}, ${where}. If the user asks you to change anything about it` +
		" (rebase, push, resolve, reply, fix, merge), do not start yet. Unless it clearly fits what" +
		" this session has been doing, reply in two or three lines (what the link is, what this" +
		" session has been doing) and ask whether to continue; a different project is no reason to" +
		" proceed. Read it read-only first with the signed-in tool (gh, forgejo, az); one try," +
		" otherwise judge from the URL. A question about it just gets answered. If nobody can answer" +
		" (loop, background), stop and report the mismatch.";
	return {
		context,
		notice: inThisRepository
			? undefined
			: `Link is from ${link.path}, this session is in ${origin || cwd}`,
	};
}

const input = await event<{ prompt?: string; transcript_path?: string; cwd?: string }>();
if (input) {
	const prompt = fold(input.prompt ?? "");
	const named = skillFiles()
		.map(skill)
		.filter((s) => s.keywords.length && mentions(prompt, s.keywords));
	// The transcript is the slow part, so it is read only when there is something to remind of.
	const loaded = new Set(
		named.length ? calls(input.transcript_path, "Skill").map((c) => String(c.skill)) : [],
	);
	let hits = [...new Set(named.map((s) => s.name))].filter((name) => !loaded.has(name));

	// A bug in the link check must never cost the keyword reminders or the prompt.
	const linkReminders = [];
	try {
		const seenLinks = new Set<string>();
		for (const link of LINK_ON_PURPOSE.test(input.prompt ?? "") ? [] : links(input.prompt ?? "")) {
			if (seenLinks.has(link.url)) continue;
			seenLinks.add(link.url);
			linkReminders.push(linkReminder(link, input.cwd ?? process.cwd()));
		}
	} catch {}
	// The review and watch skills are procedures that pull toward doing the work the scope
	// check says to wait on, so they wait too. The forgejo skill stays: it says how to read the link.
	if (linkReminders.length)
		hits = hits.filter((name) => name !== "pr-review" && name !== "pr-watch");

	const keywordReminders = hits.map(
		(h) =>
			`A keyword in this prompt matches the ${h} skill. Load it before acting` +
			" if the prompt is really about what its description says; otherwise ignore this.",
	);
	const reminders = [...linkReminders.map((r) => r.context), ...keywordReminders];
	const notices = linkReminders.flatMap((r) => r.notice ?? []);
	// Not "IMPORTANT: load it": a keyword is a guess, and the model
	// judges relevance well once it is asked to (brain: skill-activation-hooks).
	if (reminders.length)
		answer({
			...(notices.length && { systemMessage: notices.join("\n") }),
			hookSpecificOutput: {
				hookEventName: "UserPromptSubmit",
				additionalContext: reminders.join("\n"),
			},
		});
}
