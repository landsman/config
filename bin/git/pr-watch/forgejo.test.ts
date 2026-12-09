// What forgejo.ts would get wrong silently: a resolved, pending or dismissed
// comment reported as work, an old run's failure reported for the new one, and
// a rerun of the same job not told apart from its first attempt.
import { describe, expect, test } from "bun:test";
import { type ForgejoAnswer, fromForgejo, newestPerWorkflow } from "@bin/git/pr-watch/forgejo";
import { CheckStatus, PullRequestState } from "@bin/git/pr-watch/snapshot";

const answer = (): ForgejoAnswer => ({
	pull: { state: "open", merged: false, head: { sha: "abcdef1234" } },
	comments: [comment(1, "alice", "looks good")],
	reviews: [
		{
			...comment(2, "bob", ""),
			state: "COMMENT",
			dismissed: false,
			comments_count: 2,
			comments: [
				{ ...inline(3, "bot", "a.ts", 12), resolver: null },
				{ ...inline(4, "bot", "b.ts", 1), resolver: { login: "alice" } },
			],
		},
		{
			...comment(5, "bob", ""),
			state: "REQUEST_CHANGES",
			dismissed: false,
			comments_count: 0,
			comments: [],
		},
		{
			...comment(6, "carol", "draft"),
			state: "PENDING",
			dismissed: false,
			comments_count: 1,
			comments: [{ ...inline(8, "carol", "c.ts", 3), resolver: null }],
		},
		{
			...comment(7, "dan", "old"),
			state: "APPROVED",
			dismissed: true,
			comments_count: 0,
			comments: [],
		},
	],
	runs: [
		{
			id: 11457,
			workflow_id: "ci.yml",
			event: "pull_request",
			html_url: "https://git/runs/11431",
			jobs: [
				{
					id: 29471,
					name: "changes",
					status: "success",
					attempt: 1,
					html_url: "https://git/jobs/0",
				},
				{ id: 29477, name: "security", status: "failure", attempt: 2 },
				{ id: 29478, name: "deploy", status: "waiting", attempt: 1 },
				{ id: 29479, name: "migrations", status: "skipped", attempt: 1 },
			],
		},
	],
});

function comment(id: number, login: string, body: string) {
	return {
		id,
		user: { login },
		body,
		html_url: `https://git/${id}`,
		updated_at: `2026-12-08T10:00:0${id % 10}Z`,
	};
}

function inline(id: number, login: string, path: string, line: number) {
	return { ...comment(id, login, "fix this"), path, position: line, original_position: 0 };
}

describe("expected use", () => {
	test("the conversation, verdicts and unresolved inline comments are comments", () => {
		const snapshot = fromForgejo(answer());
		expect(snapshot.comments.map((comment) => [comment.id, comment.author, comment.where])).toEqual(
			[
				["issue:1", "alice", undefined],
				["review:5", "bob", "request changes"],
				["thread:3", "bot", "a.ts:12"],
			],
		);
	});

	test("each job is a check named as Forgejo names its status, with its attempt", () => {
		expect(fromForgejo(answer()).checks).toEqual([
			{
				name: "ci / changes (pull_request)",
				status: CheckStatus.Passed,
				url: "https://git/jobs/0",
				job: { id: 29471, attempt: 1 },
			},
			{
				name: "ci / security (pull_request)",
				status: CheckStatus.Failed,
				url: "https://git/runs/11431",
				job: { id: 29477, attempt: 2 },
			},
			{
				name: "ci / deploy (pull_request)",
				status: CheckStatus.Pending,
				url: "https://git/runs/11431",
				job: { id: 29478, attempt: 1 },
			},
			{
				name: "ci / migrations (pull_request)",
				status: CheckStatus.Skipped,
				url: "https://git/runs/11431",
				job: { id: 29479, attempt: 1 },
			},
		]);
	});

	test("merged wins over closed, which Forgejo also says of a merged PR", () => {
		const merged = answer();
		merged.pull = { ...merged.pull, state: "closed", merged: true };
		expect(fromForgejo(merged).state).toBe(PullRequestState.Merged);
		const closed = answer();
		closed.pull = { ...closed.pull, state: "closed" };
		expect(fromForgejo(closed).state).toBe(PullRequestState.Closed);
	});

	test("only the newest run of each workflow and event counts", () => {
		const run = (id: number, workflow: string, event: string) => ({
			id,
			workflow_id: workflow,
			event,
			html_url: "",
		});
		const runs = [
			run(3, "ci.yml", "pull_request"),
			run(2, "ci.yml", "pull_request"),
			run(1, "ci.yml", "push"),
			run(0, "lint.yaml", "pull_request"),
		];
		expect(newestPerWorkflow(runs).map((kept) => kept.id)).toEqual([3, 1, 0]);
	});
});

describe("bad input", () => {
	test("a deleted author is a ghost and an empty body is empty", () => {
		const ghost = answer();
		ghost.comments = [{ ...ghost.comments[0], user: null, body: null }];
		expect(fromForgejo(ghost).comments[0]).toMatchObject({ author: "ghost", body: "" });
	});

	test("a job status Forgejo adds later waits rather than failing", () => {
		const unknown = answer();
		unknown.runs[0].jobs = [{ id: 1, name: "new", status: "something-new", attempt: 1 }];
		expect(fromForgejo(unknown).checks[0].status).toBe(CheckStatus.Pending);
	});

	test("a commit no workflow ran on has no checks", () => {
		const none = answer();
		none.runs = [];
		expect(fromForgejo(none).checks).toEqual([]);
	});
});
