---
name: case-twins
description: Load before adding a check to CI against case twins, two names in one scope that differ only in case or separators (`MAILS` and `mails`, `MAILS_BOOKED` and `mailsBooked`), and when a review finds one. Carries a ready lint per stack: an oxlint JS plugin that ESLint also loads, a detekt rule for Kotlin, an ArchUnit condition for Java, what Error Prone, PMD and Checkstyle already cover, and how to wire each one in.
trigger-keywords: case twin*, case-twin*, differ only in case, oxlint plugin, jsPlugins, detekt rule, ArchUnit
---

# Case twins in CI

The rule itself is `case-twins` in the rules folder. This is the check that
enforces it. Copy the files for your stack from this folder, keep their header
comment, which says where they came from, and copy the test with them.

| Stack | Files | Runs under |
|---|---|---|
| TypeScript, JavaScript | `case-twins.ts`, `case-twins.test.ts` | oxlint 1.97 or ESLint 10 |
| Kotlin | `CaseTwins.kt`, `CaseTwinsTest.kt` | detekt 1.23 |
| Java (and Kotlin bytecode) | `CaseTwins.java`, `CaseTwinsTest.java` | ArchUnit 1.5 |

Each file has one pure `caseTwins(names)` and its test, which fails when the
normalisation is taken out. A name is lowercased and stripped of everything but
letters and digits (`\p{L}\p{N}`, so a Czech letter counts as a letter). Names
that then match but are spelled differently are twins. A name repeated as it is
is not.

On 2026-12-09 each one was run against a fixture under the version in the
table. They report the same pairs: `MAILS` and `mails`, `MAILS_BOOKED` and
`mailsBooked`, `fooBar` and `foo_bar`, and enum `Open` and `OPEN`. A getter
and its setter, overloads, `#total` behind `total`, a computed key, `type Foo`
beside `const Foo`, a record, and a nested class `Mail` beside `val mail` all
pass. Only `case-twins.test.ts` runs in this repo's `make qa`. The Kotlin and
Java tests run in the project that copies them.

## oxlint

`jsPlugins` in `.oxlintrc.json`. oxlint reads a `.ts` plugin under Bun or under
Node 22.18 and later, so the file needs no build step:

```json
{
  "jsPlugins": ["./lint/case-twins.ts"],
  "rules": { "case-twins/case-twins": "error" },
  "ignorePatterns": ["src/generated/**"]
}
```

It visits `ObjectExpression`, `ClassBody`, `TSInterfaceBody`, `TSTypeLiteral`
and `TSEnumBody`. A computed key, a spread and an index signature have no name
and are skipped.

## ESLint

The same file is an ESLint plugin. For `.ts` it needs `@typescript-eslint/parser`
8, whose enum has the same `TSEnumBody` node:

```js
import tsParser from "@typescript-eslint/parser";
import caseTwins from "./lint/case-twins.ts";

export default [{
  files: ["**/*.ts", "**/*.tsx"],
  ignores: ["src/generated/**"],
  languageOptions: { parser: tsParser },
  plugins: { "case-twins": caseTwins },
  rules: { "case-twins/case-twins": "error" },
}];
```

`eslint.config.mjs` imports the `.ts` plugin as it is under Node 22.18 and later,
which strip the types (checked on Node 26). An older Node needs a `.js` copy.

## Kotlin: detekt

A custom rule goes in a module of its own that the build adds as
`detektPlugins(project(":detekt-rules"))`, with `detekt-api` as `compileOnly`.
Name the provider in
`src/main/resources/META-INF/services/io.gitlab.arturbosch.detekt.api.RuleSetProvider`:

```
lint.casetwins.CaseTwinsRuleSetProvider
```

Then turn it on in `detekt.yml`, with `case-twins: { CaseTwins: { active: true, excludes: ['**/generated/**'] } }`.
It checks every class, object, companion and enum body, including the
constructor's `val`s. Nested classes are left out, because a nested type beside
a value of the same name is the companion case.

detekt has no rule of its own for this. `MemberNameEqualsClassName` compares a
member with its class, not with another member.

## Java: ArchUnit

Nothing that exists covers it whole:

- PMD's `AvoidFieldNameMatchingMethodName` compares a field with a method
  ignoring case, so it catches `MAILS` beside `mails()`, but not separators, so
  `MAILS_BOOKED` beside `mailsBooked` passes.
- Error Prone's `InconsistentCapitalization` compares only a field with a
  parameter, and skips upper-case constants.
- Checkstyle has no check that compares two members.

So the condition here is an ArchUnit test, which reads bytecode and covers
Kotlin classes too:

```java
@AnalyzeClasses(packages = "com.example")
class ArchitectureTest {
	@ArchTest
	static final ArchRule noCaseTwins = classes()
			.that().areNotAnnotatedWith(Generated.class)
			.should(CaseTwins.HAVE_NO_CASE_TWINS);
}
```

It compares fields and methods and leaves out constructors and synthetic
members, because `<init>` beside `init()` and an enum's `$VALUES` beside
`values()` are the compiler's doing, not twins. It reports per class, not per
line.
