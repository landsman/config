---
paths:
  - "**/*.kt"
  - "**/*.swift"
---

# The UI thread does no I/O

**Nothing that touches disk, database or network runs on the thread that draws.**
It draws and handles input, and everything else goes to the background (`IO` for
a call that blocks, `Default` for computing) and comes back as state.

The places it slips through are the ones that do not look like work:

- **A coroutine or a `Task` that never left.** Launching one moves nothing:
  `LaunchedEffect`, `viewModelScope` and a `@MainActor` `Task` run on main.
- **A screen's body**: `remember { repository.get() }` in Compose, a SwiftUI
  `body`, `init` or `onChange`.
- **Any method a screen calls that writes before it returns**, Keychain access,
  and PDF or file work in a click handler.
- **A store's or app graph's constructor** that seeds or migrates.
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

`lazy` moves the work to whoever asks first and makes others wait, so no path on
the main thread may ask.

**Work moved off the thread can now arrive out of order.** A late result writes
only over the state it was meant to replace (compare-and-set), and a write that
must survive the screen is awaited by its caller, not launched in the screen's
scope.

**The test:** count at the driver or client, not in the state, which misses a
read that shows nothing. Build the whole app graph over it with a dispatcher
that does not run until told (`StandardTestDispatcher`) and assert zero calls.
On Android `StrictMode` with `detectDiskReads`, `detectDiskWrites` and
`detectNetwork` in debug builds finds the rest. iOS has no such switch for disk;
profile with Instruments.

Not this rule: a value already in memory, and a one-off script or CLI with no
screen.
