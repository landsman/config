#!/usr/bin/env bun
// usage: pr-watch.ts <command> <pr-url>
//   check <pr-url>   print what changed on the pull request since the last call
//   wait <pr-url>    poll quietly until there is something to act on, then print it
//
// What an agent watching a pull request needs and nothing more: new comments
// from others, CI checks that finished (a failed one with the end of its log
// and its exit code), and the PR merged or closed. What was already printed is
// remembered per PR in ~/.local/state/pr-watch/, so the next call says only
// what is new. `wait` is meant for a background task: the agent sleeps for free
// and its exit wakes it with a prompt saying what to fix. No change, no wake,
// no tokens.
//
// GitHub and Forgejo, one module each under pr-watch/ that turns the
// forge's answers into a Snapshot. Another forge is one more module, and a case
// in forgeOf().
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { match } from "ts-pattern";
import { forgejoJobLog, forgejoSnapshot } from "@bin/git/pr-watch/forgejo";
import { gitHubJobLog, gitHubSnapshot } from "@bin/git/pr-watch/github";
import {
	type Check,
	CheckStatus,
	type Comment,
	Forge,
	type PullRequest,
	PullRequestState,
	type Snapshot,
} from "@bin/git/pr-watch/snapshot";
import { cli } from "@lib/cli";

const pollSeconds = 30;

/** Fetches the PR and compares it with what was printed for it last time. */
async function look(pullRequest: PullRequest): Promise<Report> {
	const snapshot = await fetchSnapshot(pullRequest);
	return compare(readSeen(stateFile(pullRequest)), snapshot);
}

/** Reads the logs of what failed, and marks all of it as printed. */
async function remember(pullRequest: PullRequest, report: Report) {
	report.failedLogs = await failedLogs(pullRequest, report.finishedChecks);
	writeSeen(pullRequest, report.snapshot);
}

function writeSeen(pullRequest: PullRequest, snapshot: Snapshot) {
	const statePath = stateFile(pullRequest);
	mkdirSync(dirname(statePath), { recursive: true });
	writeFileSync(statePath, JSON.stringify(seenOf(snapshot)));
}

export function parseUrl(url = ""): PullRequest {
	const found = url.match(
		/^https:\/\/([^/]+)\/([^/]+)\/([^/]+)\/(?:-\/)?(pull|pulls|merge_requests)\/(\d+)/,
	);
	if (!found) throw new Error(`not a pull request URL: ${url || "(none)"}`);
	const [, host, owner, repository, kind, number] = found;
	return {
		url: found[0],
		forge: forgeOf(host, kind),
		host,
		owner,
		repository,
		number: Number(number),
	};
}

/** The host decides GitHub; on any other host, the path's `pulls` (Forgejo)
 *  or `merge_requests` (GitLab) does. Gitea also has `pulls`, but its runs and
 *  jobs name their fields differently, so a Gitea pull request is not supported. */
function forgeOf(host: string, kind: string): Forge {
	if (host === "github.com") return Forge.GitHub;
	if (kind === "pulls") return Forge.Forgejo;
	throw new Error(`${host} is not supported yet, only GitHub and Forgejo`);
}

function fetchSnapshot(pullRequest: PullRequest): Promise<Snapshot> {
	return match(pullRequest.forge)
		.with(Forge.GitHub, () => gitHubSnapshot(pullRequest))
		.with(Forge.Forgejo, () => forgejoSnapshot(pullRequest))
		.exhaustive();
}

/** What was already printed for a PR. */
export type Seen = {
	state: PullRequestState;
	head: string;
	/** Each as `id@updatedAt`, so an edited comment reads as new. */
	comments: string[];
	/** Check name to its result, as `status@jobId[.attempt]` when it is a job,
	 *  since a rerun that fails again has the same name and status. */
	checks: Record<string, string>;
};

export const seenOf = (snapshot: Snapshot): Seen => ({
	state: snapshot.state,
	head: snapshot.head,
	comments: snapshot.comments.map(commentVersion),
	checks: Object.fromEntries(snapshot.checks.map((check) => [check.name, checkResult(check)])),
});

const checkResult = (check: Check) =>
	check.job
		? `${check.status}@${check.job.id}${check.job.attempt ? `.${check.job.attempt}` : ""}`
		: check.status;

function stateFile(pullRequest: PullRequest) {
	const root = process.env.XDG_STATE_HOME || join(homedir(), ".local", "state");
	const { host, owner, repository, number } = pullRequest;
	return join(root, "pr-watch", host, owner, repository, `${number}.json`);
}

function readSeen(path: string): Seen | undefined {
	try {
		return JSON.parse(readFileSync(path, "utf8"));
	} catch {
		return undefined; // never watched, or a broken file: start over
	}
}

const commentVersion = (comment: Comment) => `${comment.id}@${comment.updatedAt}`;

export function compare(seen: Seen | undefined, snapshot: Snapshot): Report {
	const seenComments = new Set(seen?.comments);
	// A new head runs every check again, so the old head's results say nothing.
	const seenChecks = seen?.head === snapshot.head ? seen.checks : {};
	return {
		snapshot,
		firstLook: seen === undefined,
		stateChanged: seen !== undefined && seen.state !== snapshot.state,
		headChanged: seen !== undefined && seen.head !== snapshot.head,
		newComments: snapshot.comments.filter((comment) => !seenComments.has(commentVersion(comment))),
		finishedChecks: snapshot.checks.filter(
			(check) =>
				check.status !== CheckStatus.Pending && seenChecks[check.name] !== checkResult(check),
		),
		failedLogs: new Map(),
	};
}

export type Report = {
	snapshot: Snapshot;
	/** Nothing was remembered for this PR yet, so everything in it counts as new. */
	firstLook: boolean;
	stateChanged: boolean;
	headChanged: boolean;
	newComments: Comment[];
	finishedChecks: Check[];
	/** The end of a failed job's log, by check name. */
	failedLogs: Map<string, string>;
};

/** Worth waking an agent for, because there is something for it to do: a
 *  comment to answer, CI that settled with a failure to fix, or the PR merged
 *  or closed, whether that happened now or before the watch began. Green CI is
 *  not, and neither is one job failing while others still run, or one CI run
 *  would wake it once per job. */
export function needsAction(report: Report): boolean {
	const ciSettled = report.snapshot.checks.every((check) => check.status !== CheckStatus.Pending);
	return (
		report.snapshot.state !== PullRequestState.Open ||
		report.newComments.length > 0 ||
		(ciSettled && failed(report).length > 0)
	);
}

const failed = (report: Report) =>
	report.finishedChecks.filter((check) => check.status === CheckStatus.Failed);

const logLines = 40;

async function failedLogs(pullRequest: PullRequest, checks: Check[]) {
	const downloads = checks
		.filter((check) => check.status === CheckStatus.Failed)
		.map(async (check) => {
			const job = check.job;
			if (!job) return [check.name, undefined] as const;
			const log = await match(pullRequest.forge)
				.with(Forge.GitHub, () => gitHubJobLog(pullRequest, job))
				.with(Forge.Forgejo, () => forgejoJobLog(pullRequest, job))
				.exhaustive();
			return [check.name, log && logTail(log)] as const;
		});
	const logs = new Map<string, string>();
	for (const [name, log] of await Promise.all(downloads)) {
		if (log) logs.set(name, log);
	}
	return logs;
}

/** The last lines of a job log before the runner's own cleanup steps, which is
 *  where the error and the exit code are, without the timestamp on each line.
 *  GitHub starts cleaning up with `Post job cleanup.`, Forgejo with `⭐ Run Post`. */
export function logTail(log: string) {
	const lines = log.split("\n").map((line) => line.replace(/^\d{4}-\d\d-\d\dT[\d:.]+Z /, ""));
	const cleanup = lines.findIndex(
		(line) => line.startsWith("Post job cleanup.") || line.startsWith("⭐ Run Post "),
	);
	return lines
		.slice(0, cleanup === -1 ? undefined : cleanup)
		.join("\n")
		.trimEnd()
		.split("\n")
		.slice(-logLines)
		.join("\n");
}

const bodyLimit = 1500;

/** The report, ending in what to do about it: when `wait` exits, this is the
 *  prompt the agent wakes up to. */
export function render(report: Report, url: string): string {
	const { snapshot } = report;
	const lines = [`${snapshot.state}, head ${snapshot.head.slice(0, 7)}`];
	if (report.stateChanged) lines[0] += ` (was not ${snapshot.state} last time)`;
	if (report.headChanged) lines.push("new commits pushed since last time");
	lines.push(checksLine(snapshot.checks));
	for (const check of failed(report)) {
		const log = report.failedLogs.get(check.name);
		const exitCode = exitCodeOf(log);
		lines.push(`  failed: ${check.name}${exitCode ? ` (exit ${exitCode})` : ""} ${check.url}`);
		if (log) lines.push(indent(log, "    | "));
	}
	if (report.newComments.length === 0) lines.push("no new comments");
	for (const comment of report.newComments) {
		lines.push(
			`comment by @${comment.author}${comment.where ? ` (${comment.where})` : ""} ${comment.url}`,
		);
		const body = cleanBody(comment.body);
		if (body) lines.push(indent(body, "    "));
	}
	return [...lines, "", ...todo(report, url)].join("\n");
}

/** GitHub writes `exit code 2`, Forgejo `exitcode '2'`; the last one is the job's. */
const exitCodeOf = (log?: string) => [...(log?.matchAll(/exit ?code '?(\d+)/g) ?? [])].at(-1)?.[1];

function todo(report: Report, url: string): string[] {
	const script = "~/projects/landsman/config/bin/git/pr-watch.ts";
	if (report.snapshot.state !== PullRequestState.Open)
		return [
			`The PR is ${report.snapshot.state}: stop watching, push nothing to it, tell me in one line with ${url}.`,
		];
	const steps = [
		failed(report).length > 0 &&
			"Fix each failed check above in a new commit; check the PR is still open before pushing.",
		report.newComments.length > 0 &&
			"Answer every comment above with the pr-review skill: fix or decline, reply in its thread, resolve what was fixed.",
	].filter((step): step is string => Boolean(step));
	if (steps.length === 0) return ["Nothing to act on."];
	return [
		"What to do:",
		...steps.map((step, index) => `${index + 1}. ${step}`),
		`${steps.length + 1}. Then run \`${script} check ${url}\`, so your own replies count as seen, and \`${script} wait ${url}\` in the background.`,
	];
}

function checksLine(checks: Check[]) {
	if (checks.length === 0) return "CI: no checks";
	const counts = Object.values(CheckStatus)
		.map((status) => [status, checks.filter((check) => check.status === status).length] as const)
		.filter(([, count]) => count > 0)
		.map(([status, count]) => `${count} ${status}`);
	const pending = checks.filter((check) => check.status === CheckStatus.Pending);
	const running =
		pending.length > 0 ? ` (running: ${pending.map((check) => check.name).join(", ")})` : "";
	return `CI: ${counts.join(", ")}${running}`;
}

/** A bot's comment without its HTML comments and folded sections, cut short. */
export function cleanBody(body: string) {
	const clean = body
		.replace(/<!--[\s\S]*?-->/g, "")
		.replace(/<details>[\s\S]*?<\/details>/g, "[folded section left out]")
		.replace(/\n{3,}/g, "\n\n")
		.trim();
	return clean.length > bodyLimit
		? `${clean.slice(0, bodyLimit)}… (${clean.length - bodyLimit} more characters, open the URL)`
		: clean;
}

const indent = (text: string, prefix: string) =>
	text
		.split("\n")
		.map((line) => prefix + line)
		.join("\n");

if (import.meta.main) {
	await cli(import.meta.path, {
		check: async (url) => {
			const pullRequest = parseUrl(url);
			const report = await look(pullRequest);
			await remember(pullRequest, report);
			console.log(render(report, pullRequest.url));
		},
		wait: async (url) => {
			const pullRequest = parseUrl(url);
			let failuresInRow = 0;
			while (true) {
				// ponytail: no deadline; merged or closed ends it, and the session's end
				// kills a watch on a PR left open forever.
				const report = await look(pullRequest).catch((error) => {
					if (!retryable(error, ++failuresInRow)) throw error;
				});
				if (report) {
					failuresInRow = 0;
					if (report.firstLook && report.snapshot.state === PullRequestState.Open) {
						// `check` was skipped: take today's PR as seen rather than wake for all of it.
						writeSeen(pullRequest, report.snapshot);
					} else if (needsAction(report)) {
						await remember(pullRequest, report);
						return console.log(render(report, pullRequest.url));
					}
				}
				await Bun.sleep(pollSeconds * 1000);
			}
		},
	});
}

const failuresBeforeGivingUp = 10;

/** A network blip, a 502 or a rate limit is waited out, since waking the agent
 *  for it costs tokens it cannot act on. A missing or rejected token (401, 403, 404) is
 *  not, and neither is an outage that outlasts ten polls. */
export function retryable(error: unknown, failuresInRow: number): boolean {
	const status = (error as { status?: number } | undefined)?.status;
	return ![401, 403, 404].includes(status ?? 0) && failuresInRow < failuresBeforeGivingUp;
}
