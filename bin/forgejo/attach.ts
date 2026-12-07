#!/usr/bin/env bun
// Attaches screenshots or a recording to a Forgejo issue or pull request, as one
// comment that shows them, and prints the comment's URL.
//
//   attach.ts <owner>/<repo> <number> [-m <text>] <file>...
//
// Why a script and not the forgejo MCP: that server runs on the Pi and cannot
// read this machine's files, so an image would have to pass through the agent's
// context as base64 (about 20k tokens for one screenshot) and a video cannot go
// at all. This uploads straight from disk.
//
// The token is a Forgejo access token with issue write scope only, kept in
// 1Password and copied out of it once by `make claude`
// (bin/forgejo/attach-token.sh) into ~/.config/forgejo-attach/token, because an
// agent working alone cannot answer a Touch ID prompt on every run.
// FORGEJO_ATTACH_TOKEN wins when set. Making the token:
// .docs-llm/mcp-servers.md, "The attachments token".
import { homedir } from "node:os";
import { basename, join } from "node:path";
import { match, P } from "ts-pattern";
import { warn } from "@lib/term";

/** Uploads every file, then posts one comment that shows them; returns its URL. */
export async function attach(request: AttachRequest, forgejo: Forgejo): Promise<string> {
	const api = `${forgejo.url}/api/v1/repos/${request.repository}/issues/${request.number}`;
	const authorization = { Authorization: `token ${await forgejo.token()}` };
	const uploaded: string[] = [];
	for (const path of request.files) {
		const form = new FormData();
		// A bare Bun.file would send its whole local path as the name, home folder included.
		form.append("attachment", new File([Bun.file(path)], basename(path)));
		const asset = await send(forgejo.fetch, `${api}/assets`, {
			method: "POST",
			headers: authorization,
			body: form,
		}).catch((error: Error) => {
			throw new Error(`upload failed: ${path}: ${error.message}${alreadyAttached(uploaded)}`);
		});
		uploaded.push(field(asset, "browser_download_url", path, uploaded));
	}
	const pictures = request.files.map((path, index) => markdown(basename(path), uploaded[index]!));
	const body = [request.text, pictures.join("\n")].filter(Boolean).join("\n\n");
	const comment = await send(forgejo.fetch, `${api}/comments`, {
		method: "POST",
		headers: { ...authorization, "Content-Type": "application/json" },
		body: JSON.stringify({ body }),
	}).catch((error: Error) => {
		throw new Error(`comment failed: ${error.message}${alreadyAttached(uploaded)}`);
	});
	return field(comment, "html_url", "the comment", uploaded);
}

export type AttachRequest = {
	repository: string;
	number: string;
	text?: string;
	files: string[];
};

export type Forgejo = {
	url: string;
	token: () => Promise<string>;
	fetch: (url: string, init: RequestInit) => Promise<Response>;
};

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

/** A string field of a response, so a missing one fails instead of posting `![](undefined)`. */
function field(
	response: Record<string, unknown>,
	name: string,
	what: string,
	uploaded: string[],
): string {
	const value = response[name];
	if (typeof value !== "string" || value === "") {
		throw new Error(`no ${name} for ${what}${alreadyAttached(uploaded)}`);
	}
	return value;
}

/** What a rerun would upload a second time, since nothing removes it. */
function alreadyAttached(uploaded: string[]): string {
	if (uploaded.length === 0) return "";
	return `\nalready attached, a rerun uploads them again:\n${uploaded.map((url) => `  ${url}`).join("\n")}`;
}

/** The line a file becomes: an image shows inline; anything else (a recording)
 *  is a link, since Forgejo's Markdown does not play a video from an attachment.
 *  The name is escaped, so a `]` in it cannot close the label, and a line break
 *  cannot start a Markdown line of its own. */
export function markdown(name: string, url: string): string {
	const label = name.replace(/[[\]\\]/g, "\\$&").replace(/[\r\n]+/g, " ");
	const extension = name.split(".").pop()?.toLowerCase() ?? "";
	return match(extension)
		.with(P.union("png", "jpg", "jpeg", "gif", "webp"), () => `![${label}](${url})`)
		.otherwise(() => `[${label}](${url})`);
}

/** The arguments, checked before any token is asked for: the repository and the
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
	let text: string | undefined;
	if (rest[0] === "-m") {
		text = rest[1];
		if (!text) throw new UsageError("-m needs a text");
		rest.splice(0, 2);
	}
	if (rest.length === 0) {
		throw new UsageError("no files to attach");
	}
	for (const file of rest) {
		if (file === "-m") throw new UsageError("-m goes before the files");
		if (!(await Bun.file(file).exists())) throw new UsageError(`no such file: ${file}`);
	}
	return { repository, number, text, files: rest };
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
					`no token at ${stored}: run make claude, which copies it from 1Password once (.docs-llm/mcp-servers.md, "The attachments token")`,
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
			process.stderr.write("usage: attach.ts <owner>/<repo> <number> [-m <text>] <file>...\n");
		}
		process.exit(error instanceof UsageError ? 2 : 1);
	}
}
