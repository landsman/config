// What pr-watch.ts compares, whichever forge a pull request lives on: each
// forge's module turns its own answers into a Snapshot.

export type PullRequest = {
	url: string;
	forge: Forge;
	host: string;
	owner: string;
	repository: string;
	number: number;
};

export enum Forge {
	GitHub = "github",
	/** Forgejo, or Gitea: one API. */
	Forgejo = "forgejo",
}

/** One forge's pull request, reduced to what the watch compares. */
export type Snapshot = {
	state: PullRequestState;
	head: string;
	comments: Comment[];
	checks: Check[];
};

export enum PullRequestState {
	Open = "open",
	Merged = "merged",
	Closed = "closed",
}

export type Comment = {
	/** `<kind>:<id>`: each kind numbers its own ids, so a review and a comment can share one. */
	id: string;
	/** A bot posts a placeholder and rewrites it with the review, so an edit is new too. */
	updatedAt: string;
	author: string;
	body: string;
	url: string;
	/** `path:line` for an inline comment, a review's verdict for a review. */
	where?: string;
};

export type Check = {
	/** Name, prefixed with its workflow when it has one; unique per head commit. */
	name: string;
	status: CheckStatus;
	url: string;
	/** The CI job behind the check, which its log is read by. */
	job?: Job;
};

/** A rerun is a new job on GitHub and a new attempt of the same job on Forgejo. */
export type Job = { id: number; attempt?: number };

export enum CheckStatus {
	Pending = "pending",
	Passed = "passed",
	Failed = "failed",
	Skipped = "skipped",
}
