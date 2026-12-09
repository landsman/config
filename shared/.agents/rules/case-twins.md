---
paths:
  - "**/*.ts"
  - "**/*.tsx"
  - "**/*.js"
  - "**/*.jsx"
  - "**/*.mjs"
  - "**/*.kt"
  - "**/*.java"
---

# Case twins

**Two names in one scope never differ only in case or separators.** `MAILS`
beside `mails`, or `MAILS_BOOKED` beside `mailsBooked`, is one name to a
reader. Autocomplete offers both, and a search for one misses the other. What
the two hold does not matter: a constant beside a function of the same name in
another casing is still a twin.

**The fix is a name for what tells them apart, never only case.** A catalogue
that held `MAILS: 'setup-mails'` beside `mails: (which) => ...` became two
plain constants, `MAILS_BOOKED` and `MAILS_CANCELLED`, and a two-entry lookup
where they are used. A function keeps its own name, such as
`mailsFieldsetId(which)`. A TypeScript backing field is `#total` behind
`get total()`, the same name and so not a twin, never `_total`.

One scope means the members of one object literal, class (with its
constructor's parameter properties), interface, type literal or enum in
TypeScript and JavaScript. In Kotlin it is the members of one class, object
or enum, including the constructor's `val`s and the companion's members, and
in Java the fields and methods of one class.

Not a twin:

- **A name repeated as it is**, such as a getter and its setter, overloads, or
  a record's field and its accessor.
- **A type and a value that share a name on purpose**, such as `type Foo`
  beside `const Foo` as its companion, or a component beside its props type.
  Those live at the top level of a file, which is not checked, because a class
  `Mail` beside its instance `mail` is fine there.
- **The same name in different scopes.**
- **Generated code.** Exclude it in the lint's config, by path or name, never
  by `@Generated`, which is gone from the bytecode. Do not rename it.

**CI enforces this, not review.** No common linter does, so load the
`case-twins` skill. It has the lint for oxlint, ESLint, detekt and ArchUnit,
each a file in `shared/.agents/skills/review-case-twins/` of the config repo,
ready to copy.
