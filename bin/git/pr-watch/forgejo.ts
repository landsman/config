// A Forgejo pull request as a Snapshot, through the REST API with a
// read-only token of its own per host, in ~/.config/pr-watch/<host>.token.
//
// Not through the forgejo MCP server: its tools are the agent's, and an agent
// calling them every 30 s is the token bill this script exists to avoid. A
// background process cannot use the MCP's sign-in either. Without a token file
// it asks anonymously, which is enough for a public repo.
import { homedir } from "node:os";
import { join } from "node:path";
import { match, P } from "ts-pattern";
import {
	type Check,
	CheckStatus,
	type Comment,
	type Job,
	type PullRequest,
	PullRequestState,
	type Snapshot,
} from "@bin/git/pr-watch/snapshot";

/** Reads the pull request, its comments, reviews and the Actions runs on its
 *  head commit. */
export async function forgejoSnapshot(pullRequest: PullRequest): Promise<Snapshot> {
	const api = forgejo(pullRequest);
	const number = pullRequest.number;
	const pull: ForgejoPull = await api.json(`/pulls/${number}`);
	const [comments, reviews, runs] = await Promise.all([
		api.pages<ForgejoComment>(`/issues/${number}/comments`),
		api.pages<ForgejoReview>(`/pulls/${number}/reviews`),
		// ponytail: the 50 newest runs on the head commit, no paging.
		api.json<{ workflow_runs: ForgejoRun[] }>(`/actions/runs?head_sha=${pull.head.sha}&limit=50`),
	]);
	return fromForgejo({
		pull,
		comments,
		reviews: await Promise.all(
			reviews.map(async (review) => ({
				...review,
				comments:
					review.comments_count > 0
						? await api.json<ForgejoReviewComment[]>(
								`/pulls/${number}/reviews/${review.id}/comments`,
							)
						: [],
			})),
		),
		runs: await Promise.all(
			newestPerWorkflow(runs.workflow_runs ?? []).map(async (run) => ({
				...run,
				jobs: await api.json<ForgejoJob[]>(`/actions/runs/${run.id}/jobs`),
			})),
		),
	});
}

/** A re-pushed or re-triggered workflow leaves older runs on the same commit;
 *  only the newest of each workflow and event says where CI stands. The API
 *  lists runs newest first. */
export const newestPerWorkflow = (runs: ForgejoRun[]) =>
	runs.filter(
		(run, index) =>
			runs.findIndex(
				(other) => other.workflow_id === run.workflow_id && other.event === run.event,
			) === index,
	);

/** Everything the fetch read, as a Snapshot. Leaves out resolved review
 *  comments, pending (unsubmitted) and dismissed reviews, review requests, and
 *  reviews that carry no text and no verdict. The signed-in account's own
 *  comments stay, as on GitHub. */
export function fromForgejo(answer: ForgejoAnswer): Snapshot {
	const comment = (kind: string, node: ForgejoComment, where?: string): Comment => ({
		id: `${kind}:${node.id}`,
		updatedAt: node.updated_at ?? node.submitted_at ?? "",
		author: node.user?.login ?? "ghost",
		body: node.body ?? "",
		url: node.html_url,
		where,
	});
	const conversation = answer.comments.map((node) => comment("issue", node));
	const reviews = answer.reviews.filter(
		(review) =>
			!review.dismissed &&
			!["PENDING", "REQUEST_REVIEW"].includes(review.state) &&
			(review.body || review.state !== "COMMENT"),
	);
	const verdicts = reviews.map((review) =>
		comment("review", review, review.state.toLowerCase().replaceAll("_", " ")),
	);
	const threads = answer.reviews
		.filter((review) => !review.dismissed && review.state !== "PENDING")
		.flatMap((review) => review.comments)
		.filter((node) => !node.resolver)
		.map((node) =>
			comment("thread", node, `${node.path}:${node.position || node.original_position || "?"}`),
		);
	return {
		state: match(answer.pull)
			.with({ merged: true }, () => PullRequestState.Merged)
			.with({ state: "closed" }, () => PullRequestState.Closed)
			.with({ state: "open" }, () => PullRequestState.Open)
			.exhaustive(),
		head: answer.pull.head.sha,
		comments: [...conversation, ...verdicts, ...threads],
		checks: answer.runs.flatMap((run) => run.jobs.map((job) => checkFromForgejo(run, job))),
	};
}

export type ForgejoAnswer = {
	pull: ForgejoPull;
	comments: ForgejoComment[];
	reviews: (ForgejoReview & { comments: ForgejoReviewComment[] })[];
	runs: (ForgejoRun & { jobs: ForgejoJob[] })[];
};

type ForgejoPull = { state: "open" | "closed"; merged: boolean; head: { sha: string } };

type ForgejoComment = {
	id: number;
	user: { login: string } | null;
	body: string | null;
	html_url: string;
	updated_at?: string;
	submitted_at?: string;
};

type ForgejoReview = ForgejoComment & {
	state: string;
	dismissed: boolean;
	comments_count: number;
};

type ForgejoReviewComment = ForgejoComment & {
	path: string;
	position: number;
	original_position: number;
	resolver: { login: string } | null;
};

type ForgejoRun = { id: number; workflow_id: string; event: string; html_url: string };

type ForgejoJob = { id: number; name: string; status: string; attempt: number; html_url?: string };

/** Named the way Forgejo names the commit status it posts: `ci / test (pull_request)`. */
function checkFromForgejo(run: ForgejoRun, job: ForgejoJob): Check {
	const workflow = run.workflow_id.replace(/\.ya?ml$/, "");
	const status = match(job.status)
		.with("success", () => CheckStatus.Passed)
		.with("skipped", () => CheckStatus.Skipped)
		.with(P.union("failure", "cancelled"), () => CheckStatus.Failed)
		.otherwise(() => CheckStatus.Pending); // waiting, running, blocked, and any new one
	return {
		name: `${workflow} / ${job.name} (${run.event})`,
		status,
		url: job.html_url || run.html_url,
		job: { id: job.id, attempt: job.attempt },
	};
}

const logBytes = 64 * 1024;

/** The end of a job's log, enough for its last 40 lines; nothing when it
 *  cannot be read, as the check's URL still says where to look. */
export async function forgejoJobLog(pullRequest: PullRequest, job: Job) {
	const attempt = job.attempt ? `?attempt=${job.attempt}` : "";
	return forgejo(pullRequest)
		.text(`/actions/jobs/${job.id}/logs${attempt}`, { Range: `bytes=-${logBytes}` })
		.catch(() => undefined);
}

/** The repository's API, with the host's token when there is one. */
function forgejo(pullRequest: PullRequest) {
	const base = `https://${pullRequest.host}/api/v1/repos/${pullRequest.owner}/${pullRequest.repository}`;
	const tokenFile = forgejoTokenFile(pullRequest.host);
	const request = async (path: string, headers: Record<string, string> = {}) => {
		const token = await Bun.file(tokenFile)
			.text()
			.then((text) => text.trim())
			.catch(() => "");
		// A sign-in page in front of the API answers a request without a token
		// with a redirect; following it would read a login form as the PR.
		const response = await fetch(base + path, {
			headers: { ...headers, ...(token ? { Authorization: `token ${token}` } : {}) },
			redirect: "manual",
		});
		if (response.ok) return response;
		const status = response.status >= 300 && response.status < 400 ? 401 : response.status;
		const hint = [401, 403, 404].includes(status)
			? token
				? `: the token in ${tokenFile} lacks read access to this repository`
				: `: a private repository needs a token in ${tokenFile} (.docs-llm/mcp-servers.md, "The pr-watch token")`
			: "";
		throw new HttpError(status, `${pullRequest.host} answered ${status} for ${path}${hint}`);
	};
	const json = async <T>(path: string): Promise<T> => (await request(path)).json() as Promise<T>;
	return {
		json,
		text: async (path: string, headers: Record<string, string>) =>
			(await request(path, headers)).text(),
		/** Every page of a list: a long PR's newest comments are on the last page. */
		pages: async <T>(path: string): Promise<T[]> => {
			const all: T[] = [];
			for (let page = 1; ; page++) {
				const response = await request(`${path}?limit=${pageSize}&page=${page}`);
				const items = (await response.json()) as T[];
				all.push(...items);
				// The total, not a short page: a server with a lower MAX_RESPONSE_ITEMS sends short pages.
				const total = response.headers.get("X-Total-Count");
				const done = total ? all.length >= Number(total) : items.length < pageSize;
				if (done || items.length === 0) return all;
			}
		},
	};
}

const pageSize = 50;

export const forgejoTokenFile = (host: string) =>
	join(homedir(), ".config", "pr-watch", `${host}.token`);

/** Carries the HTTP status, which pr-watch.ts reads to tell a blip from a token gone bad. */
export class HttpError extends Error {
	constructor(
		readonly status: number,
		message: string,
	) {
		super(message);
	}
}
