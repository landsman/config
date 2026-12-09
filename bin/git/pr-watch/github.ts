// A GitHub pull request as a Snapshot, through Octokit with the token
// `gh auth login` keeps (GH_TOKEN wins).
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { $ } from "bun";
import { Octokit } from "octokit";
import { match, P } from "ts-pattern";
import {
	type Check,
	CheckStatus,
	type Comment,
	type PullRequest,
	PullRequestState,
	type Snapshot,
} from "@bin/git/pr-watch/snapshot";

export async function gitHubSnapshot(pullRequest: PullRequest): Promise<Snapshot> {
	const answer = await (
		await github()
	).graphql<GitHubAnswer>(query, {
		owner: pullRequest.owner,
		name: pullRequest.repository,
		number: pullRequest.number,
	});
	return fromGitHub(answer);
}

const query = readFileSync(join(import.meta.dir, "github.graphql"), "utf8");
let client: Octokit | undefined;

/** Signed in as `gh` is, so there is no second token to make and keep. */
async function github() {
	client ??= new Octokit({
		auth: process.env.GH_TOKEN || (await $`gh auth token`.quiet().text()).trim(),
	});
	return client;
}

/** The GraphQL answer as a Snapshot. Leaves out resolved threads and review
 *  wrappers that carry no text and no verdict. The signed-in account's own
 *  comments stay: an agent replies as me, but I review as me too. */
// ponytail: last 100 of each, and the first 100 checks, with no paging; a PR past
// that is read on the web. A reply in a thread already resolved is not seen at all.
export function fromGitHub(answer: GitHubAnswer): Snapshot {
	const pull = answer.repository.pullRequest;
	const comment = (kind: string, node: GitHubComment, where?: string): Comment => ({
		id: `${kind}:${node.databaseId}`,
		updatedAt: node.updatedAt,
		author: node.author?.login ?? "ghost",
		body: node.body,
		url: node.url,
		where,
	});
	const conversation = pull.comments.nodes.map((node) => comment("issue", node));
	const reviews = pull.reviews.nodes
		.filter((review) => review.body || review.state !== "COMMENTED")
		.map((review) => comment("review", review, review.state.toLowerCase().replaceAll("_", " ")));
	const threads = pull.reviewThreads.nodes
		.filter((thread) => !thread.isResolved)
		.flatMap((thread) => thread.comments.nodes)
		.map((node) =>
			comment("thread", node, `${node.path}:${node.line ?? node.originalLine ?? "?"}`),
		);
	const contexts = pull.commits.nodes[0]?.commit.statusCheckRollup?.contexts.nodes ?? [];
	return {
		state: match(pull.state)
			.with("OPEN", () => PullRequestState.Open)
			.with("MERGED", () => PullRequestState.Merged)
			.with("CLOSED", () => PullRequestState.Closed)
			.exhaustive(),
		head: pull.headRefOid,
		comments: [...conversation, ...reviews, ...threads],
		checks: contexts.map(checkFromGitHub),
	};
}

/** The part of github.graphql's answer that is read. */
export type GitHubAnswer = {
	repository: {
		pullRequest: {
			state: "OPEN" | "CLOSED" | "MERGED";
			headRefOid: string;
			comments: Nodes<GitHubComment>;
			reviews: Nodes<GitHubComment & { state: string }>;
			reviewThreads: Nodes<{
				isResolved: boolean;
				comments: Nodes<
					GitHubComment & { path: string; line: number | null; originalLine: number | null }
				>;
			}>;
			commits: Nodes<{ commit: { statusCheckRollup: { contexts: Nodes<GitHubContext> } | null } }>;
		};
	};
};

type Nodes<T> = { nodes: T[] };

type GitHubComment = {
	databaseId: number;
	author: { login: string } | null;
	body: string;
	url: string;
	updatedAt: string;
};

type GitHubContext =
	| {
			__typename: "CheckRun";
			databaseId: number;
			name: string;
			status: string;
			conclusion: string | null;
			detailsUrl: string;
			checkSuite: { workflowRun: { workflow: { name: string } } | null } | null;
	  }
	| { __typename: "StatusContext"; context: string; state: string; targetUrl: string | null };

function checkFromGitHub(context: GitHubContext): Check {
	return match(context)
		.with({ __typename: "CheckRun" }, (run) => {
			const workflow = run.checkSuite?.workflowRun?.workflow.name;
			return {
				name: workflow ? `${workflow} / ${run.name}` : run.name,
				status:
					run.status === "COMPLETED" ? statusOfConclusion(run.conclusion) : CheckStatus.Pending,
				url: run.detailsUrl,
				// Only a GitHub Actions run has a job, and a log to read by its id.
				job: workflow ? { id: run.databaseId } : undefined,
			};
		})
		.with({ __typename: "StatusContext" }, (status) => ({
			name: status.context,
			status: match(status.state)
				.with("SUCCESS", () => CheckStatus.Passed)
				.with(P.union("FAILURE", "ERROR"), () => CheckStatus.Failed)
				.otherwise(() => CheckStatus.Pending),
			url: status.targetUrl ?? "",
		}))
		.exhaustive();
}

const statusOfConclusion = (conclusion: string | null) =>
	match(conclusion)
		.with("SUCCESS", () => CheckStatus.Passed)
		.with(P.union("NEUTRAL", "SKIPPED"), () => CheckStatus.Skipped)
		.otherwise(() => CheckStatus.Failed);

/** A job's whole log, or nothing when it expired or cannot be read: the
 *  check's URL still says where to look. */
export async function gitHubJobLog(pullRequest: PullRequest, job: { id: number }) {
	const log = await (
		await github()
	).rest.actions
		.downloadJobLogsForWorkflowRun({
			owner: pullRequest.owner,
			repo: pullRequest.repository,
			job_id: job.id,
		})
		.catch(() => undefined);
	return log && String(log.data);
}
