---
paths:
  - "**/*.kt"
  - "**/*.swift"
---

# The UI thread does no I/O

**Nothing that touches disk, database or network runs on the thread that draws.**
It draws and handles input, and everything else goes to a background dispatcher
or task and comes back as state.

The places it slips through are the ones that do not look like work:

- **A constructor or property initialiser** of a view model, a screen or an app
  graph: `MutableStateFlow(repository.get(id))`. Start empty, load in a
  coroutine.
- **The first read**, which also opens the database and runs its migrations.
- **Building an object that reads while it is built.** Make it `lazy` and touch
  it first in the background.
- **A short branch beside an async one**: the "not signed in" status that reads
  the last sync time before returning.
- **Swift calling Kotlin.** A non-`suspend` function runs on the caller, usually
  the main actor. Wrap it in `Task.detached`, or make it `suspend` and switch
  dispatcher inside.
- **A blocking `suspend` function.** `suspend` alone moves nothing; the function
  that blocks does the `withContext`, so no caller has to know.

**The test:** give the class a dispatcher that does not run until told
(`StandardTestDispatcher`), build it, and assert nothing was read yet. On
Android `StrictMode` with `detectDiskReads` and `detectNetwork` in debug builds
finds the ones a test does not name.

Not this rule: a value already in memory, and a one-off script or CLI with no
screen.
