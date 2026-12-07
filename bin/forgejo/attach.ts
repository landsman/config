#!/usr/bin/env bun
// Attaches screenshots or a recording to a Forgejo issue or pull request and
// prints the URL that shows them: a new comment, or with -d the description
// itself (an issue or a pull request the agent has just opened).
//
//   attach.ts <owner>/<repo> <number> [-d] [-m <text>] <file>...
//
// Why a script and not the forgejo MCP: that server runs on the Pi and cannot
// read this machine's files, so an image would have to pass through the agent's
// context as base64 (about 20k tokens for one screenshot) and a video cannot go
// at all. This uploads straight from disk. It goes away once forgejo-mcp can take
// a file out of band: https://git.b4mad.industries/agentic-forges/forgejo-mcp/issues/796
// or MCP's https://github.com/modelcontextprotocol/experimental-ext-file-uploads
//
// The token is a static Forgejo access token with issue write scope only, put by
// hand into ~/.config/forgejo-attach/token, so an agent working alone never waits
// on a person. FORGEJO_ATTACH_TOKEN wins when set. Making it:
// .docs-llm/mcp-servers.md, "The attachments token".
import { homedir } from "node:os";
import { basename, join } from "node:path";
import { match } from "ts-pattern";
import { warn } from "@lib/term";

/** Where the pictures go. */
export enum Target {
	/** A new comment, with the files attached to it. */
	Comment = "comment",
	/** Appended to the issue's or pull request's own description. */
	Description = "description",
}

/** Uploads every file to the target and shows them there; returns its URL. */
export async function attach(request: AttachRequest, forgejo: Forgejo): Promise<string> {
	const api = `${forgejo.url}/api/v1/repos/${request.repository}/issues`;
	const authorization = { Authorization: `token ${await forgejo.token()}` };
	const call = (url: string, method: string, body: unknown) =>
		send(forgejo.fetch, url, {
			method,
			headers: { ...authorization, "Content-Type": "application/json" },
			body: JSON.stringify(body),
		});
	return match(request.target)
		.with(Target.Comment, async () => {
			// Forgejo attaches a file to a comment that exists, so the comment comes
			// first, with the text, and gets its pictures once they are uploaded.
			const comment = await call(`${api}/${request.number}/comments`, "POST", {
				body: request.text ?? "",
			});
			const commentUrl = field(comment, "html_url", "the comment", []);
			const commentApi = `${api}/comments/${field(comment, "id", "the comment", [])}`;
			const uploaded = await uploadAll(
				`${commentApi}/assets`,
				request.files,
				authorization,
				forgejo,
			);
			const body = [request.text, pictures(request.files, uploaded)].filter(Boolean).join("\n\n");
			await call(commentApi, "PATCH", { body }).catch((error: Error) => {
				throw new Error(`showing them failed: ${error.message}${alreadyAttached(uploaded)}`);
			});
			return commentUrl;
		})
		.with(Target.Description, async () => {
			const issueApi = `${api}/${request.number}`;
			const uploaded = await uploadAll(`${issueApi}/assets`, request.files, authorization, forgejo);
			// ponytail: read, then write; a description edited in between loses that
			// edit. Fine for one the agent has just opened, which is what -d is for.
			const issue = await call(issueApi, "GET", undefined);
			const body = [issue.body, request.text, pictures(request.files, uploaded)]
				.filter(Boolean)
				.join("\n\n");
			const edited = await call(issueApi, "PATCH", { body }).catch((error: Error) => {
				throw new Error(`showing them failed: ${error.message}${alreadyAttached(uploaded)}`);
			});
			return field(edited, "html_url", "the description", uploaded);
		})
		.exhaustive();
}

export type AttachRequest = {
	repository: string;
	number: string;
	target: Target;
	text?: string;
	files: string[];
};

export type Forgejo = {
	url: string;
	token: () => Promise<string>;
	fetch: (url: string, init: RequestInit) => Promise<Response>;
};

/** Uploads the files one by one; a failure names the file and what is already up. */
async function uploadAll(
	url: string,
	files: string[],
	authorization: Record<string, string>,
	forgejo: Forgejo,
): Promise<string[]> {
	const uploaded: string[] = [];
	for (const path of files) {
		const form = new FormData();
		// A bare Bun.file would send its whole local path as the name, home folder included.
		form.append("attachment", new File([Bun.file(path)], basename(path)));
		const asset = await send(forgejo.fetch, url, {
			method: "POST",
			headers: authorization,
			body: form,
		}).catch((error: Error) => {
			throw new Error(`upload failed: ${path}: ${error.message}${alreadyAttached(uploaded)}`);
		});
		uploaded.push(field(asset, "browser_download_url", path, uploaded));
	}
	return uploaded;
}

/** The response's JSON, or an error with Forgejo's own reason (a type not allowed, too large). */
async function send(
	fetcher: Forgejo["fetch"],
	url: string,
	init: RequestInit,
): Promise<Record<string, unknown>> {
	const response = await fetcher(url, init);
	const text = await response.text();
	if (!response.ok) {
		throw new Error(`HTTP ${response.status}: ${text}`);
	}
	return JSON.parse(text);
}

/** A field of a response, so a missing one fails instead of posting `![](undefined)`. */
function field(
	response: Record<string, unknown>,
	name: string,
	what: string,
	uploaded: string[],
): string {
	const value = response[name];
	if ((typeof value !== "string" && typeof value !== "number") || value === "") {
		throw new Error(`no ${name} for ${what}${alreadyAttached(uploaded)}`);
	}
	return String(value);
}

/** What a rerun would upload a second time, since nothing removes it. */
function alreadyAttached(uploaded: string[]): string {
	if (uploaded.length === 0) return "";
	return `\nalready attached, a rerun uploads them again:\n${uploaded.map((url) => `  ${url}`).join("\n")}`;
}

function pictures(files: string[], uploaded: string[]): string {
	return files.map((path, index) => markdown(basename(path), uploaded[index]!)).join("\n");
}

/** The line a file becomes: an image shows inline; anything else (a recording)
 *  is a link, since Forgejo's Markdown does not play a video from an attachment.
 *  Any type goes up; this only picks how it is shown, from Bun's MIME table.
 *  The name is escaped, so a `]` in it cannot close the label, and a line break
 *  cannot start a Markdown line of its own. */
export function markdown(name: string, url: string): string {
	const label = name.replace(/[[\]\\]/g, "\\$&").replace(/[\r\n]+/g, " ");
	const image = Bun.file(name.toLowerCase()).type.startsWith("image/");
	return image ? `![${label}](${url})` : `[${label}](${url})`;
}

/** The arguments, checked before any token is read: the repository and the
 *  number go into the URL the token is sent to, so `..` or a `/` must not steer it. */
export async function parseArguments(argv: string[]): Promise<AttachRequest> {
	const [repository = "", number = "", ...rest] = argv;
	// A segment of dots only (`.`, `..`) is dropped or climbs when the URL is parsed.
	const dotsOnly = repository.split("/").some((segment) => /^\.+$/.test(segment));
	if (!/^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(repository) || dotsOnly) {
		throw new UsageError(`not an <owner>/<repo>: ${repository}`);
	}
	if (!/^[0-9]+$/.test(number)) {
		throw new UsageError(`not an issue number: ${number}`);
	}
	let target = Target.Comment;
	let text: string | undefined;
	while (rest[0] === "-m" || rest[0] === "-d") {
		const option = rest.shift();
		if (option === "-d") {
			target = Target.Description;
			continue;
		}
		text = rest.shift();
		if (!text) throw new UsageError("-m needs a text");
	}
	if (rest.length === 0) {
		throw new UsageError("no files to attach");
	}
	for (const file of rest) {
		if (file === "-m" || file === "-d") throw new UsageError(`${file} goes before the files`);
		if (!(await Bun.file(file).exists())) throw new UsageError(`no such file: ${file}`);
	}
	return { repository, number, target, text, files: rest };
}

export class UsageError extends Error {}

const defaultUrl = "https://git.insuit.cz";

/** The Forgejo this machine talks to; the token goes nowhere but https, and the
 *  stored one nowhere but the default host: another host brings its own token. */
export function forgejoFrom(environment: Record<string, string | undefined>): Forgejo {
	const url = (environment.FORGEJO_URL ?? defaultUrl).replace(/\/+$/, "");
	if (!url.startsWith("https://")) {
		throw new UsageError(`FORGEJO_URL must be https, the token goes there: ${url}`);
	}
	if (url !== defaultUrl && !environment.FORGEJO_ATTACH_TOKEN) {
		throw new UsageError(`FORGEJO_URL ${url} needs its own FORGEJO_ATTACH_TOKEN`);
	}
	const stored = join(environment.HOME ?? homedir(), ".config/forgejo-attach/token");
	return {
		url,
		token: async () => {
			if (environment.FORGEJO_ATTACH_TOKEN) return environment.FORGEJO_ATTACH_TOKEN;
			const token = (await Bun.file(stored).exists()) ? (await Bun.file(stored).text()).trim() : "";
			if (!token) {
				throw new Error(
					`no token at ${stored}: put one there by hand (.docs-llm/mcp-servers.md, "The attachments token")`,
				);
			}
			return token;
		},
		fetch,
	};
}

if (import.meta.main) {
	try {
		const request = await parseArguments(process.argv.slice(2));
		console.log(await attach(request, forgejoFrom(process.env)));
	} catch (error) {
		warn(`attach.ts: ${(error as Error).message}`);
		if (error instanceof UsageError) {
			process.stderr.write("usage: attach.ts <owner>/<repo> <number> [-d] [-m <text>] <file>...\n");
		}
		process.exit(error instanceof UsageError ? 2 : 1);
	}
}
