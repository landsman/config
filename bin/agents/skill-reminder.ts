#!/usr/bin/env bun
// UserPromptSubmit hook: a prompt that names a skill's topic gets a reminder to load it,
// and one that links a PR, an issue or a CI run this session did not deal with gets a
// reminder to check that the link belongs here (rules/session-scope.md).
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
import { calls, content, entries, isPrompt } from "@lib/transcript";

type Skill = { name: string; keywords: string[] };
type Link = { url: string; names: string[]; number: string };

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
const FORGE_LINK = new RegExp(
	String.raw`https?://(?:github\.com|[^\s/]*gitlab[^\s/]*|git\.insuit\.cz|dev\.azure\.com)` +
		String.raw`/([^\s?#]+?)/(?:-/)?(?:_git/)?(?:pull|pulls|merge_requests|issues|actions/runs|pipelines|jobs|runs|pullrequest)/(\d+)`,
	"giu",
);

/** The PR, MR, issue and CI run links in a prompt, apart from the ones inside a code block.
 *  `names` are the path's words (owner and repo, groups, an Azure organisation), lower case. */
function links(prompt: string): Link[] {
	return [...prompt.replace(CODE_FENCE, "").matchAll(FORGE_LINK)].map((match) => ({
		url: match[0],
		names: match[1]
			.toLowerCase()
			.split("/")
			.filter((name) => name !== "_git"),
		number: match[2],
	}));
}

function git(cwd: string, ...args: string[]): string {
	try {
		return execFileSync("git", ["-C", cwd, ...args], { encoding: "utf8", stdio: "pipe" }).trim();
	} catch {
		return "";
	}
}

/** Whether the session has already seen the link: the user pasted it before, or a tool or
 *  the model wrote it. The last entry is left out when it is the prompt being handled. */
function seenBefore(link: Link, transcriptPath: string | undefined): boolean {
	const repository = link.names.at(-1) ?? "";
	const seen = entries(transcriptPath, repository);
	const last = seen.at(-1);
	const earlier = last && isPrompt(last) ? seen.slice(0, -1) : seen;
	const mention = new RegExp(`${RegExp.escape(repository)}/[^\\s"]*?/${link.number}(?!\\d)`, "iu");
	return earlier.some((entry) =>
		content(entry).some((block) => mention.test(JSON.stringify(block))),
	);
}

const promptCount = (transcriptPath: string | undefined) =>
	entries(transcriptPath, '"type":"user"').filter(isPrompt).length;

/** What to tell the model about a link that may not belong to this session, if anything. */
function linkReminder(link: Link, cwd: string, transcriptPath: string | undefined) {
	const origin = git(cwd, "remote", "get-url", "origin").toLowerCase();
	const inThisRepository = link.names.every((name) => origin.includes(name));
	// Phrased as a question to settle, like the keyword reminder: a hook cannot know the subject.
	const ask =
		" Before any change: read the link read-only. Unless it fits what this session has been doing," +
		" reply in two or three lines (what the link is, what this session has been doing) and ask" +
		" whether to continue. Questions about it need no confirmation.";
	if (!inThisRepository)
		return (
			`The prompt links ${link.url}, a different repository from this session's working` +
			` directory (${origin || cwd}, branch ${git(cwd, "branch", "--show-current") || "unknown"}).${ask}`
		);
	const freshSession = promptCount(transcriptPath) <= 1;
	if (freshSession || seenBefore(link, transcriptPath)) return undefined;
	return `The prompt links ${link.url}, which this session has not dealt with before.${ask}`;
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
	const hits = [...new Set(named.map((s) => s.name))].filter((name) => !loaded.has(name));
	const reminders = hits.map(
		(h) =>
			`A keyword in this prompt matches the ${h} skill. Load it before acting` +
			" if the prompt is really about what its description says; otherwise ignore this.",
	);
	const cwd = input.cwd ?? process.cwd();
	const seenLinks = new Set<string>();
	for (const link of links(input.prompt ?? "")) {
		if (seenLinks.has(link.url)) continue;
		seenLinks.add(link.url);
		const reminder = linkReminder(link, cwd, input.transcript_path);
		if (reminder) reminders.push(reminder);
	}
	// Not "IMPORTANT: load it": a keyword is a guess, and the model
	// judges relevance well once it is asked to (brain: skill-activation-hooks).
	if (reminders.length)
		answer({
			hookSpecificOutput: {
				hookEventName: "UserPromptSubmit",
				additionalContext: reminders.join("\n"),
			},
		});
}
