// Lint rule against case twins: two members of one object, class, interface,
// type literal or enum whose names differ only in case or separators, such as
// `MAILS` and `mails`. The same file loads as an oxlint JS plugin and as an
// ESLint plugin; why it exists is in the case-twins rule.
// Source: https://github.com/landsman/config/tree/main/shared/.agents/skills/review-case-twins

export default {
	meta: { name: "case-twins" },
	rules: {
		"case-twins": {
			meta: {
				type: "problem",
				docs: { description: "Members of one scope may not differ only in case or separators" },
				schema: [],
			},
			create(context: RuleContext) {
				const check = (members: MemberNode[]) => reportTwins(context, members);
				return {
					ObjectExpression: (node: { properties: MemberNode[] }) => check(node.properties),
					ClassBody: (node: { body: MemberNode[] }) => check(node.body),
					TSInterfaceBody: (node: { body: MemberNode[] }) => check(node.body),
					TSTypeLiteral: (node: { members: MemberNode[] }) => check(node.members),
					TSEnumBody: (node: { members: MemberNode[] }) => check(node.members),
				};
			},
		},
	},
};

/**
 * Groups the names that differ only in case or separators, each group holding
 * its distinct spellings. A name repeated as it is (a getter and its setter,
 * overloads) is one spelling, not a twin.
 */
export function caseTwins(names: Iterable<string>): string[][] {
	const spellingsByKey = new Map<string, Set<string>>();
	for (const name of names) {
		const key = name.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
		if (key === "") {
			continue;
		}
		const spellings = spellingsByKey.get(key) ?? new Set<string>();
		spellings.add(name);
		spellingsByKey.set(key, spellings);
	}
	return [...spellingsByKey.values()]
		.filter((spellings) => spellings.size > 1)
		.map((spellings) => [...spellings]);
}

function reportTwins(context: RuleContext, members: MemberNode[]) {
	const named = members.flatMap((member) => {
		const name = memberName(member);
		return name === undefined ? [] : [{ member, name }];
	});
	for (const group of caseTwins(named.map((entry) => entry.name))) {
		const [first, ...others] = group;
		for (const spelling of others) {
			const twin = named.find((entry) => entry.name === spelling);
			context.report({
				node: twin!.member,
				message: `\`${spelling}\` differs from \`${first}\` only in case or separators. Name each for what tells it apart.`,
			});
		}
	}
}

/** The member's own name, or undefined for a computed key, a spread or a signature. */
function memberName(member: MemberNode): string | undefined {
	if (member.computed) {
		return undefined;
	}
	const key = member.type === "TSEnumMember" ? member.id : member.key;
	if (key?.type === "Identifier" || key?.type === "PrivateIdentifier") {
		return key.name;
	}
	if (key?.type === "Literal" && typeof key.value === "string") {
		return key.value;
	}
	return undefined;
}

type RuleContext = { report(problem: { node: unknown; message: string }): void };

type MemberNode = {
	type: string;
	computed?: boolean;
	key?: KeyNode;
	id?: KeyNode;
};

type KeyNode = { type: string; name?: string; value?: unknown };
