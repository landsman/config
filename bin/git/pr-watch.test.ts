// What pr-watch.ts would get wrong silently: a comment printed twice or never,
// an agent woken once per CI job, a stale head's result reported as current,
// and a failed job's exit code lost under GitHub's cleanup steps.
import { describe, expect, test } from "bun:test";
import {
	cleanBody,
	compare,
	needsAction,
	logTail,
	parseUrl,
	render,
	retryable,
	seenOf as seenOfSnapshot,
} from "@bin/git/pr-watch";
import { fromGitHub, type GitHubAnswer } from "@bin/git/pr-watch/github";
import { CheckStatus, Forge, PullRequestState, type Snapshot } from "@bin/git/pr-watch/snapshot";

const answer = (): GitHubAnswer => ({
	repository: {
		pullRequest: {
			state: "OPEN",
			headRefOid: "abcdef1234",
			comments: { nodes: [comment(1, "alice", "looks good")] },
			reviews: {
				nodes: [
					{ ...comment(2, "bob", ""), state: "COMMENTED" },
					{ ...comment(3, "bob", ""), state: "CHANGES_REQUESTED" },
				],
			},
			reviewThreads: {
				nodes: [
					{ isResolved: false, comments: { nodes: [inline(4, "bot", "a.ts", 12)] } },
					{ isResolved: true, comments: { nodes: [inline(5, "bot", "b.ts", 1)] } },
				],
			},
			commits: {
				nodes: [
					{
						commit: {
							statusCheckRollup: {
								contexts: {
									nodes: [
										{
											__typename: "CheckRun",
											databaseId: 77,
											name: "test",
											status: "COMPLETED",
											conclusion: "FAILURE",
											detailsUrl: "https://ci/77",
											checkSuite: { workflowRun: { workflow: { name: "qa" } } },
										},
										{
											__typename: "StatusContext",
											context: "deploy",
											state: "PENDING",
											targetUrl: null,
										},
									],
								},
							},
						},
					},
				],
			},
		},
	},
});

const comment = (id: number, login: string, body: string) => ({
	databaseId: id,
	author: { login },
	body,
	url: `https://x/${id}`,
	updatedAt: "2026-12-08T10:00:00Z",
});

const inline = (id: number, login: string, path: string, line: number) => ({
	...comment(id, login, "fix this"),
	path,
	line,
	originalLine: null,
});

const url = "https://github.com/o/r/pull/12";

/** What the watch would have remembered after printing this snapshot. */
const seenOf = (snapshot: Snapshot, checks: Record<string, string>) => ({
	...seenOfSnapshot(snapshot),
	checks,
});

const settled = (snapshot: Snapshot): Snapshot => ({
	...snapshot,
	checks: snapshot.checks.map((check) => ({ ...check, status: CheckStatus.Passed })),
});

describe("expected use", () => {
	test("a GitHub pull request URL, with anything after the number", () => {
		expect(parseUrl("https://github.com/o/r/pull/12/files#diff")).toEqual({
			url: "https://github.com/o/r/pull/12",
			forge: Forge.GitHub,
			host: "github.com",
			owner: "o",
			repository: "r",
			number: 12,
		});
	});

	test("a pulls URL on any other host is Forgejo", () => {
		expect(parseUrl("https://git.example.org/o/r/pulls/3/files").forge).toBe(Forge.Forgejo);
		expect(parseUrl("https://codeberg.org/o/r/pulls/3").forge).toBe(Forge.Forgejo);
	});

	test("unresolved threads, verdicts and the conversation are comments; the rest is not", () => {
		const snapshot = fromGitHub(answer());
		expect(snapshot.comments.map((comment) => [comment.id, comment.where])).toEqual([
			["issue:1", undefined],
			["review:3", "changes requested"],
			["thread:4", "a.ts:12"],
		]);
		expect(snapshot.state).toBe(PullRequestState.Open);
	});

	test("an Actions check has its workflow in the name and a job id; a status has neither", () => {
		expect(fromGitHub(answer()).checks).toEqual([
			{ name: "qa / test", status: CheckStatus.Failed, url: "https://ci/77", job: { id: 77 } },
			{ name: "deploy", status: CheckStatus.Pending, url: "" },
		]);
	});

	test("green CI with nothing new does not wake the agent", () => {
		const snapshot = settled(fromGitHub(answer()));
		const report = compare(seenOf(snapshot, {}), snapshot);
		expect(report.finishedChecks).toHaveLength(2);
		expect(needsAction(report)).toBe(false);
		expect(render(report, url)).toEndWith("Nothing to act on.");
	});

	test("the same state a second time is not new", () => {
		const snapshot = fromGitHub(answer());
		const seen = seenOfSnapshot(snapshot);
		const report = compare(seen, snapshot);
		expect(report.newComments).toEqual([]);
		expect(report.finishedChecks).toEqual([]);
		expect(needsAction(report)).toBe(false);
	});

	test("a failure wakes the agent only once CI has settled", () => {
		const snapshot = fromGitHub(answer());
		const running = compare(seenOf(snapshot, {}), snapshot);
		expect(running.finishedChecks.map((check) => check.name)).toEqual(["qa / test"]);
		expect(needsAction(running)).toBe(false);
		const done = {
			...snapshot,
			checks: [snapshot.checks[0], { ...snapshot.checks[1], status: CheckStatus.Passed }],
		};
		expect(needsAction(compare(seenOf(snapshot, {}), done))).toBe(true);
	});

	test("a new comment wakes the agent, and the prompt says to answer it", () => {
		const snapshot = settled(fromGitHub(answer()));
		const seen = {
			...seenOf(snapshot, {}),
			comments: seenOfSnapshot(snapshot).comments.slice(0, 2),
		};
		const report = compare(seen, snapshot);
		expect(report.newComments.map((comment) => comment.id)).toEqual(["thread:4"]);
		expect(needsAction(report)).toBe(true);
		const prompt = render(report, url);
		expect(prompt).toContain("1. Answer every comment above with the pr-review skill");
		expect(prompt).toContain(
			`2. Then run \`~/projects/landsman/config/bin/git/pr-watch.ts check ${url}\``,
		);
	});

	test("a comment rewritten in place, as a bot does its review, is new again", () => {
		const placeholder = settled(fromGitHub(answer()));
		const edited = answer();
		edited.repository.pullRequest.comments.nodes[0].updatedAt = "2026-12-08T10:01:00Z";
		const report = compare(seenOf(placeholder, {}), settled(fromGitHub(edited)));
		expect(report.newComments.map((comment) => comment.id)).toEqual(["issue:1"]);
		expect(needsAction(report)).toBe(true);
	});

	test("a rerun that fails again is a new failure", () => {
		const snapshot = settled(fromGitHub(answer()));
		const failedOnce = {
			...snapshot,
			checks: [{ ...snapshot.checks[0], status: CheckStatus.Failed }, snapshot.checks[1]],
		};
		const rerun = {
			...failedOnce,
			checks: [{ ...failedOnce.checks[0], job: { id: 78 } }, failedOnce.checks[1]],
		};
		const report = compare(seenOfSnapshot(failedOnce), rerun);
		expect(report.finishedChecks.map((check) => check.name)).toEqual(["qa / test"]);
		expect(needsAction(report)).toBe(true);
		expect(needsAction(compare(seenOfSnapshot(failedOnce), failedOnce))).toBe(false);
	});

	test("a new head forgets the old head's results", () => {
		const snapshot = settled(fromGitHub(answer()));
		const seen = {
			...seenOf(snapshot, { "qa / test": CheckStatus.Passed, deploy: CheckStatus.Passed }),
			head: "old",
		};
		const report = compare(seen, snapshot);
		expect(report.headChanged).toBe(true);
		expect(report.finishedChecks).toHaveLength(2);
	});

	test("a merge wakes the agent to stop", () => {
		const snapshot = fromGitHub(answer());
		const merged = { ...snapshot, state: PullRequestState.Merged };
		const report = compare(seenOf(snapshot, {}), merged);
		expect(needsAction(report)).toBe(true);
		expect(render(report, url)).toEndWith(
			`The PR is merged: stop watching, push nothing to it, tell me in one line with ${url}.`,
		);
	});

	test("a PR merged before the watch began wakes the agent at once", () => {
		const merged = { ...fromGitHub(answer()), state: PullRequestState.Merged };
		expect(needsAction(compare(seenOf(merged, {}), merged))).toBe(true);
	});

	test("the log ends at the exit code, not at GitHub's cleanup", () => {
		const log = [
			"2026-12-07T10:00:00.1234567Z make: *** [lint] Error 1",
			"2026-12-07T10:00:00.2Z ##[error]Process completed with exit code 2.",
			"2026-12-07T10:00:01.0Z Post job cleanup.",
			"2026-12-07T10:00:01.1Z git version 2.56.1",
		].join("\n");
		expect(logTail(log)).toBe(
			"make: *** [lint] Error 1\n##[error]Process completed with exit code 2.",
		);
	});

	test("a Forgejo log ends at its exit code too", () => {
		const log = [
			"2026-12-08T17:23:50.6Z Ran 86 rules on 2400 files: 1 finding.",
			"2026-12-08T17:23:51.1Z ⚙️ [runner]: exitcode '1': failure",
			"2026-12-08T17:23:51.1Z ⭐ Run Post 📥 Checkout",
			"2026-12-08T17:23:51.4Z 🏁  Job failed",
		].join("\n");
		const tail = logTail(log);
		expect(tail).toBe("Ran 86 rules on 2400 files: 1 finding.\n⚙️ [runner]: exitcode '1': failure");
		const report = compare(undefined, fromGitHub(answer()));
		report.failedLogs.set("qa / test", tail);
		expect(render(report, url)).toContain("failed: qa / test (exit 1)");
	});

	test("a failed check is printed with its exit code and log", () => {
		const report = compare(undefined, fromGitHub(answer()));
		report.failedLogs.set("qa / test", "boom\n##[error]Process completed with exit code 2.");
		const text = render(report, url);
		expect(text).toContain("failed: qa / test (exit 2) https://ci/77");
		expect(text).toContain("    | boom");
		expect(text).toContain("CI: 1 pending, 1 failed (running: deploy)");
		expect(text).toContain("1. Fix each failed check above in a new commit");
	});
});

describe("bad input", () => {
	test("no URL, a repository URL, or an issue is refused", () => {
		expect(() => parseUrl(undefined)).toThrow("not a pull request URL: (none)");
		expect(() => parseUrl("https://github.com/o/r")).toThrow("not a pull request URL");
		expect(() => parseUrl("https://github.com/o/r/issues/3")).toThrow("not a pull request URL");
	});

	test("a forge that is not supported yet says so", () => {
		expect(() => parseUrl("https://gitlab.com/o/r/-/merge_requests/3")).toThrow(
			"gitlab.com is not supported yet",
		);
		// GitHub's path on another host: GitHub Enterprise, not read yet.
		expect(() => parseUrl("https://github.example.org/o/r/pull/3")).toThrow(
			"github.example.org is not supported yet",
		);
	});

	test("a PR with no commits checked yet has no checks, not a crash", () => {
		const empty = answer();
		empty.repository.pullRequest.commits = { nodes: [] };
		expect(fromGitHub(empty).checks).toEqual([]);
		expect(render(compare(undefined, fromGitHub(empty)), url)).toContain("CI: no checks");
	});

	test("a review and a comment with the same number are two comments", () => {
		const same = answer();
		same.repository.pullRequest.reviews.nodes[1].databaseId = 1;
		const snapshot = fromGitHub(same);
		const seen = {
			...seenOf(snapshot, {}),
			comments: seenOfSnapshot(snapshot).comments.slice(0, 1),
		};
		expect(compare(seen, snapshot).newComments.map((comment) => comment.id)).toEqual([
			"review:1",
			"thread:4",
		]);
	});

	test("a failed poll is retried, unless the token is refused or it keeps failing", () => {
		expect(retryable(new Error("fetch failed"), 1)).toBe(true);
		expect(retryable({ status: 502 }, 9)).toBe(true);
		expect(retryable({ status: 401 }, 1)).toBe(false);
		expect(retryable({ status: 404 }, 1)).toBe(false);
		expect(retryable({ status: 502 }, 10)).toBe(false);
	});

	test("a deleted author is a ghost", () => {
		const ghost = answer();
		ghost.repository.pullRequest.comments.nodes[0].author = null;
		expect(fromGitHub(ghost).comments[0].author).toBe("ghost");
	});

	test("a bot's HTML comments and folded sections are left out, and a long body is cut", () => {
		expect(cleanBody("<!-- hidden -->Fix it\n<details>long</details>")).toBe(
			"Fix it\n[folded section left out]",
		);
		expect(cleanBody("x".repeat(2000))).toContain("… (500 more characters, open the URL)");
	});
});
