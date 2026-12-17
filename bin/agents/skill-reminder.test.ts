// What skill-reminder.ts would get wrong silently: a keyword missed for its
// inflection or its diacritics, a skill reminded of inside an unrelated word, or
// one reminded of again after it was loaded. A throwaway HOME with its own skills.
import { afterAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runHook } from "@lib/testing";

const hook = join(import.meta.dir, "skill-reminder.ts");
const home = mkdtempSync(join(tmpdir(), "skill-reminder-"));
afterAll(() => rmSync(home, { recursive: true }));

function skill(dir: string, frontmatter: string) {
	mkdirSync(dir, { recursive: true });
	writeFileSync(join(dir, "SKILL.md"), `---\n${frontmatter}\n---\n`);
}
skill(
	join(home, ".claude/skills/git"),
	"name: commit-messages\ntrigger-keywords: commit*, pull request",
);
skill(
	join(home, ".claude/skills/pg"),
	"name: postgres\ntrigger-keywords: postgres, index*, rešerš*",
);
skill(join(home, ".claude/skills/quiet"), "name: quiet\ndescription: no keywords");
skill(join(home, ".claude/skills/forge"), "name: forgejo\ntrigger-keywords: git.insuit.cz");
skill(join(home, "project/.claude/skills/local"), "name: local\ntrigger-keywords: deploy");

/** The skills the hook reminds of for this prompt. */
async function reminded(prompt: string, more: { transcript_path?: string; project?: string } = {}) {
	const answer = await runHook(
		hook,
		{ prompt, transcript_path: more.transcript_path },
		{ HOME: home, CLAUDE_PROJECT_DIR: more.project },
	);
	return [
		...(answer?.hookSpecificOutput.additionalContext ?? "").matchAll(/matches the (\S+) skill/g),
	].map((m) => m[1]);
}

test("a whole word, in any case", async () =>
	expect(await reminded("why is Postgres slow")).toEqual(["postgres"]));
test("a prefix keyword catches an inflected form", async () =>
	expect(await reminded("napiš zprávu ke commitu")).toEqual(["commit-messages"]));
test("a multi-word keyword", async () =>
	expect(await reminded("open a pull request")).toEqual(["commit-messages"]));
test("no partial word without *", async () =>
	expect(await reminded("postgresql is fine")).toEqual([]));
test("no match inside a word", async () => expect(await reminded("the recommit flag")).toEqual([]));
test("a keyword with diacritics matches a prompt without", async () =>
	expect(await reminded("udelej reserse")).toEqual(["postgres"]));
test("a host in a pasted link", async () =>
	expect(await reminded("zapracuj https://git.insuit.cz/o/r/pulls/7")).toEqual(["forgejo"]));
test("an unrelated prompt is silent", async () => expect(await reminded("hello")).toEqual([]));

test("a skill loaded this session is not repeated", async () => {
	const transcript = join(home, "t.jsonl");
	writeFileSync(
		transcript,
		`${JSON.stringify({
			type: "assistant",
			message: { content: [{ type: "tool_use", name: "Skill", input: { skill: "postgres" } }] },
		})}\n`,
	);
	expect(await reminded("add an index", { transcript_path: transcript })).toEqual([]);
});

test("the project's own skills count", async () =>
	expect(await reminded("deploy it", { project: join(home, "project") })).toEqual(["local"]));

// A link to a PR, an issue or a CI run that may belong to another session.
describe("a pasted link", () => {
	const repository = join(home, "work/app");
	mkdirSync(repository, { recursive: true });
	Bun.spawnSync(["git", "-C", repository, "init", "-q"]);
	Bun.spawnSync([
		"git",
		"-C",
		repository,
		"remote",
		"add",
		"origin",
		"git@github-work:Acme/app.git",
	]);

	async function hookAnswer(prompt: string, cwd = repository) {
		return runHook(hook, { prompt, cwd }, { HOME: home, CLAUDE_PROJECT_DIR: undefined });
	}
	const reminder = async (prompt: string, cwd?: string): Promise<string | undefined> =>
		(await hookAnswer(prompt, cwd))?.hookSpecificOutput.additionalContext;

	describe("expected use", () => {
		test("another repository is called a different repository", async () =>
			expect(await reminder("rebase https://github.com/acme/other/pull/12")).toContain(
				"a different repository",
			));
		test("this repository is named as such, whatever the remote's form or case", async () =>
			expect(await reminder("rebase https://github.com/acme/app/pull/12")).toContain(
				"in this repository",
			));
		test("a sibling whose name starts like this one is another repository", async () =>
			expect(await reminder("rebase https://github.com/acme/app-api/pull/12")).toContain(
				"a different repository",
			));
		test("a repository whose owner ends like this one's is another repository", async () =>
			expect(await reminder("rebase https://github.com/cme/app/pull/12")).toContain(
				"a different repository",
			));
		test("a GitLab merge request in a nested group", async () =>
			expect(await reminder("see https://gitlab.com/g/sub/x/-/merge_requests/3")).toContain(
				"a different repository",
			));
		test("an Azure DevOps pull request", async () =>
			expect(await reminder("https://dev.azure.com/o/p/_git/r/pullrequest/9")).toContain(
				"a different repository",
			));
		test("a mismatch also reaches the user, a match does not", async () => {
			const other = await hookAnswer("https://github.com/acme/other/pull/12");
			const own = await hookAnswer("https://github.com/acme/app/pull/12");
			expect([other.systemMessage, own.systemMessage]).toEqual([
				expect.stringContaining("acme/other"),
				undefined,
			]);
		});
		test("the reminder comes before the keyword reminders, and pr-review is held back", async () => {
			skill(join(home, ".claude/skills/review"), "name: pr-review\ntrigger-keywords: review*");
			skill(join(home, ".claude/skills/forgejoish"), "name: forgejo2\ntrigger-keywords: komentar*");
			const text = await reminder("odpovez na komentare https://github.com/acme/other/pull/12");
			expect(text?.startsWith("The prompt links")).toBe(true);
			expect(text).toContain("forgejo2");
			expect(await reminder("review https://github.com/acme/other/pull/12")).not.toContain(
				"pr-review",
			);
			expect(await reminder("review this")).toContain("pr-review");
		});
	});

	describe("bad input", () => {
		test("a bare number has no repository to compare", async () =>
			expect(await reminder("fix the comments on #12")).toBeUndefined());
		test("a link inside a code block is left alone", async () =>
			expect(
				await reminder("log:\n```\nhttps://github.com/acme/other/pull/12\n```"),
			).toBeUndefined());
		test("a link handed over by a slash command is left alone", async () =>
			expect(await reminder("/pr-watch https://github.com/acme/other/pull/12")).toBeUndefined());
		test("a page that is no forge's PR or issue is left alone", async () =>
			expect(await reminder("https://example.com/blog/post")).toBeUndefined());
		test("the same link twice is one reminder", async () => {
			const text = await reminder(
				"https://github.com/acme/other/pull/12 and https://github.com/acme/other/pull/12",
			);
			expect(text?.match(/The prompt links/g)).toHaveLength(1);
		});
		test("a folder that is not a repository still gets a reminder", async () =>
			expect(await reminder("https://github.com/acme/other/pull/12", home)).toContain(
				"a different repository",
			));
		test("a link followed by a full stop or a parenthesis", async () =>
			expect(await reminder("(https://github.com/acme/other/pull/12).")).toContain(
				"a different repository",
			));
	});
});
