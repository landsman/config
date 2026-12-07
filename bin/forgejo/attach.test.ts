// What attach.ts would get wrong silently: the token sent somewhere else, a bad
// argument reaching the network, a missing URL posted as a broken
// picture with success reported, and a failed upload hiding what it left behind.
import { afterAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { attach, forgejoFrom, markdown, parseArguments, UsageError } from "@bin/forgejo/attach";

const directory = mkdtempSync(join(tmpdir(), "attach-"));
afterAll(() => rmSync(directory, { recursive: true }));
const shot = join(directory, "shot.png");
const awkward = join(directory, "a;b].png");
const second = join(directory, "second.webm");
for (const path of [shot, awkward, second]) writeFileSync(path, "bytes");

describe("expected use", () => {
	test("a screenshot shows inline, in any case of extension", () => {
		expect(markdown("shot.png", "https://x/a")).toBe("![shot.png](https://x/a)");
		expect(markdown("SHOT.JPEG", "https://x/a")).toBe("![SHOT.JPEG](https://x/a)");
	});

	test("a line break in a name stays inside the label", () => {
		expect(markdown("a\n![](https://evil)\n.png", "https://x/a")).toBe(
			"![a !\\[\\](https://evil) .png](https://x/a)",
		);
	});

	test("a recording is a link", () => {
		expect(markdown("flow.webm", "https://x/a")).toBe("[flow.webm](https://x/a)");
	});

	test("the arguments become a request", async () => {
		expect(await parseArguments(["o/r", "7", "-m", "hello", shot])).toEqual({
			repository: "o/r",
			number: "7",
			text: "hello",
			files: [shot],
		});
	});

	test("every file goes to the issue's assets, then one comment shows them", async () => {
		const forgejo = fakeForgejo();
		const url = await attach(
			{ repository: "o/r", number: "7", text: "hello", files: [shot, awkward] },
			forgejo,
		);
		expect(url).toBe("https://x/comment");
		expect(forgejo.calls.map((call) => call.url)).toEqual([
			"https://git.example/api/v1/repos/o/r/issues/7/assets",
			"https://git.example/api/v1/repos/o/r/issues/7/assets",
			"https://git.example/api/v1/repos/o/r/issues/7/comments",
		]);
		expect(forgejo.calls.every((call) => call.authorization === "token SECRET")).toBe(true);
		expect(forgejo.uploadedNames).toEqual(["shot.png", "a;b].png"]);
		expect(forgejo.comment).toBe(
			"hello\n\n![shot.png](https://x/asset-1)\n![a;b\\].png](https://x/asset-2)",
		);
	});

	test("the token comes from FORGEJO_ATTACH_TOKEN when set, and the host defaults to https", async () => {
		const forgejo = forgejoFrom({ FORGEJO_ATTACH_TOKEN: "from-env" });
		expect(forgejo.url).toStartWith("https://");
		expect(await forgejo.token()).toBe("from-env");
	});

	test("otherwise from the file make claude wrote, without its line break", async () => {
		const home = join(directory, "home");
		mkdirSync(join(home, ".config/forgejo-attach"), { recursive: true });
		writeFileSync(join(home, ".config/forgejo-attach/token"), "stored\n");
		expect(await forgejoFrom({ HOME: home }).token()).toBe("stored");
	});

	test("another host is allowed with a token of its own, without a trailing slash", () => {
		expect(
			forgejoFrom({ FORGEJO_URL: "https://git.example/", FORGEJO_ATTACH_TOKEN: "T" }).url,
		).toBe("https://git.example");
	});

	test("the file's bytes and name arrive at a real server", async () => {
		const received: File[] = [];
		using server = Bun.serve({
			port: 0,
			fetch: async (request) => {
				if (request.url.endsWith("/comments")) return Response.json({ html_url: "https://x/c" });
				received.push((await request.formData()).get("attachment") as File);
				return Response.json({ browser_download_url: "https://x/a" });
			},
		});
		const forgejo = { url: server.url.origin, token: async () => "T", fetch };
		await attach({ repository: "o/r", number: "7", files: [shot] }, forgejo);
		expect(received.map((file) => file.name)).toEqual(["shot.png"]);
		expect(await received[0]!.text()).toBe("bytes");
	});
});

describe("bad input", () => {
	test.each([
		[["o/r", "1"], "no files"],
		[["o/r", "1", join(directory, "missing.png")], "no such file"],
		[["o/r", "1", shot, "-m", "x"], "-m goes before the files"],
		[["o/r", "1", "-m", "", shot], "-m needs a text"],
		[["o/r/../../x", "1", shot], "not an <owner>/<repo>"],
		[["o/..", "1", shot], "not an <owner>/<repo>"],
		[["./.", "1", shot], "not an <owner>/<repo>"],
		[["o/r", "1/../../y", shot], "not an issue number"],
		[[], "not an <owner>/<repo>"],
	])("%p is refused: %s", async (argv, message) => {
		const refusal = parseArguments(argv);
		await expect(refusal).rejects.toThrow(UsageError);
		await expect(refusal).rejects.toThrow(message);
	});

	test("a plain http host never gets the token", () => {
		expect(() => forgejoFrom({ FORGEJO_URL: "http://evil", FORGEJO_ATTACH_TOKEN: "T" })).toThrow(
			"must be https",
		);
	});

	test("the stored token never goes to a host from the environment", () => {
		expect(() => forgejoFrom({ FORGEJO_URL: "https://evil.example" })).toThrow(
			"needs its own FORGEJO_ATTACH_TOKEN",
		);
	});

	test("no stored token says to run make claude", async () => {
		const home = join(directory, "empty-home");
		await expect(forgejoFrom({ HOME: home }).token()).rejects.toThrow("run make claude");
	});

	test("a missing download URL fails and posts nothing", async () => {
		const forgejo = fakeForgejo({ asset: () => ({}) });
		await expect(
			attach({ repository: "o/r", number: "7", files: [shot] }, forgejo),
		).rejects.toThrow("no browser_download_url");
		await Bun.sleep(0);
		expect(forgejo.comment).toBeUndefined();
	});

	test("a failed upload names the file, shows Forgejo's reason and what is already attached", async () => {
		const forgejo = fakeForgejo({ failOn: 2 });
		const failure = attach({ repository: "o/r", number: "7", files: [shot, second] }, forgejo);
		await expect(failure).rejects.toThrow(`upload failed: ${second}: HTTP 422: type not allowed`);
		await expect(failure).rejects.toThrow(
			"already attached, a rerun uploads them again:\n  https://x/asset-1",
		);
	});
});

/** A Forgejo that answers in memory and records what it was sent. */
function fakeForgejo(options: { asset?: (index: number) => object; failOn?: number } = {}) {
	const asset =
		options.asset ?? ((index) => ({ browser_download_url: `https://x/asset-${index}` }));
	const state = {
		url: "https://git.example",
		calls: [] as { url: string; authorization: string }[],
		uploadedNames: [] as string[],
		comment: undefined as string | undefined,
		token: async () => "SECRET",
		fetch: async (url: string, init: RequestInit) => {
			const headers = new Headers(init.headers);
			state.calls.push({ url, authorization: headers.get("Authorization") ?? "" });
			if (url.endsWith("/comments")) {
				state.comment = JSON.parse(String(init.body)).body;
				return Response.json({ html_url: "https://x/comment" });
			}
			const index = state.uploadedNames.length + 1;
			if (index === options.failOn) return new Response("type not allowed", { status: 422 });
			const file = (init.body as FormData).get("attachment") as File;
			state.uploadedNames.push(file.name);
			return Response.json(asset(index));
		},
	};
	return state;
}
