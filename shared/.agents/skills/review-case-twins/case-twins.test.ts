import { describe, expect, test } from "bun:test";
import { caseTwins } from "./case-twins";

describe("expected use", () => {
	test("names that differ only in case or separators are twins", () => {
		expect(caseTwins(["MAILS", "mails", "MAILS_BOOKED", "mailsBooked", "title"])).toEqual([
			["MAILS", "mails"],
			["MAILS_BOOKED", "mailsBooked"],
		]);
	});

	test("a name repeated as it is, a getter and its setter, is not a twin", () => {
		expect(caseTwins(["total", "total", "count"])).toEqual([]);
	});
});

describe("bad input", () => {
	test("no names and names of separators only give no twins", () => {
		expect(caseTwins([])).toEqual([]);
		expect(caseTwins(["_", "__"])).toEqual([]);
	});
});
