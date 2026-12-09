---
name: spring-boot
description: Load before writing, reviewing or upgrading Spring Boot code — a dependency or starter, a test with MockMvc or a mocked bean, Jackson customisation, a retry, nullability annotations, an HTTP client interface, a file upload or a send to object storage, the heap and memory limit of a container (`-Xmx`, OOMKilled, exit 137), a `@Transactional` boundary or after-commit listener, an error handler, method security, a `@Scheduled` job. Carries how to tell Boot 3 from Boot 4 before writing anything, the API that moved between them (in boot-4.md), and the upload, memory, transaction, security, scheduling and error-handling traps that hold on every version.
trigger-keywords: spring boot, spring-boot, springboot, @SpringBootTest, @MockBean, @MockitoBean, @Retryable, @TransactionalEventListener, jackson, jspecify, problemdetail*, @Scheduled, @PreAuthorize, @RolesAllowed, MultipartFile, upload, BlobClient, Xmx, JAVA_TOOL_OPTIONS, OOMKilled, exit 137
---

# Spring Boot

## Read the version first

Boot 3 and Boot 4 are both in use, and code written for the wrong one either fails to compile or compiles against an API that is on its way out. Before writing anything, read the version the project actually builds with:

    ~/.agents/skills/be-spring-boot/boot-version.sh <project-dir>

It reads Maven (parent or BOM, `${property}` resolved) and Gradle (plugin, BOM, version catalog, `gradle.properties`) without running the build, and prints each declaration with its file. Exit 1 means no clean version is declared in the repo — a corporate parent, a convention plugin, or a build file it cannot read. Then ask the build, which resolves it (about a second on a small project, longer on a large one):

    ./mvnw -q -o dependency:list -DincludeArtifactIds=spring-boot -DoutputFile=/dev/stdout | grep -m1 spring-boot:jar
    ./gradlew -q dependencyInsight --dependency org.springframework.boot:spring-boot --configuration runtimeClasspath | grep -m1 spring-boot:

Drop `-o` when the dependencies were never downloaded.

- **Follow the project's version, never the newest.** A Boot 3 project gets Boot 3 code, even where Boot 4 has a nicer API. Upgrading is its own task, asked for, in its own diff.
- **Match what the module already does.** If it still uses Spring Retry or `org.springframework.lang.Nullable`, a new file does too, unless the task is the migration.
- Every fact below says which version it applies to. A fact without a version holds on both.

## Boot 4: read [boot-4.md](boot-4.md)

When the version is 4.x, or the task is an upgrade to it, read it before writing anything: the starters, test annotations, Jackson packages and properties that moved, and core retry, JSpecify nullability and `@HttpExchange` clients. On Boot 3 skip it, and keep the two things that differ inside 3.x:

- **`@MockitoBean` from Boot 3.4** (Spring Framework 6.2); `@MockBean` is deprecated there. On 3.3 and older only `@MockBean` exists.
- **Retry is Spring Retry**: `@EnableRetry`, `maxAttempts` (total calls), `@Backoff`, `@Recover`.

## Uploads and file-sized arrays: every version

- **No `file.bytes`, `readBytes()` or `readAllBytes()` on an upload** unless the consumer really takes an array. Under G1 each file-sized array is *humongous* (at least half a region, often 1 MB regions): it goes straight to the old generation, needs contiguous free regions, and a few in parallel grow the heap to `-Xmx`, where it stays.
- **Open the part again instead of keeping it.** Boot's multipart threshold is 0, so every part is already a temp file and each `getInputStream()` is a new stream over it. It lives until the request ends, so an async job needs its own copy.
- **Detect the type from a probe** (the first kilobyte, the last one when the format has a trailer), never from the whole file.
- **Check what the storage SDK buffers.** Azure's `BlobClient.upload` sends up to 256 MB in one request and holds the whole stream for it: set `ParallelTransferOptions` (block size, single-upload limit, concurrency). Content type goes with the upload, not in a second call.
- **Test byte equality** of the stored object with a file larger than one block, against an emulator (Azurite for Blob). "Upload succeeded" hides a lost block or a wrong offset.

## A JVM in a container: every version

- **The limit counts the process, not the heap**: metaspace, code cache, thread stacks, direct buffers, GC structures, an APM agent and child processes live outside `-Xmx`. Leave at least 25 to 40 % of the container to them.
- **Exit 137 is the platform's SIGKILL, `OutOfMemoryError: Java heap space` is the heap.** On 137, raising `-Xmx` inside the same limit makes it worse: lower it, raise the limit, or stop the code that grows the heap.
- **Watch committed memory, not used.** G1 rarely gives committed heap back, so telemetry that shows only heap used cannot explain a kill.
- **Size on the worst workload** (a migration, a batch, the nightly e2e), not a weekly mean, and keep limit and heap the same in every environment, or the small one fails for reasons of its own.

## Transactions — every version

- **A caught failure still rolls back.** An inner `REQUIRED` call that throws marks the shared transaction rollback-only; catching the exception does not clear it, and the outer commit throws `UnexpectedRollbackException`.
- **`REQUIRES_NEW` holds a second pooled connection** while the outer one waits. Under load that is how the pool runs dry.
- **A retry wraps the transaction, from another bean.** Retrying inside a transaction that already failed re-runs code in one marked rollback-only. The retrying method calls the `@Transactional` one on a different bean, and holds no transaction of its own.
- **The proxy is skipped** by a call on `this` and by a private method — for `@Transactional`, `@Retryable` and `@Cacheable` alike.
- **No external call inside a transaction.** An HTTP call, a mail or a payment provider holds the connection and every lock for as long as the other side takes. Reserve in one short transaction, call with none open, record the outcome in another; mint any id up front.
- **Checked exceptions commit** unless `rollbackFor` says otherwise.
- **`readOnly = true` is a hint**, not write protection and not routing to a replica.
- **`AFTER_COMMIT` is not delivery.** The listener is skipped when no transaction is active, a crash after the commit loses the event, and a database write from inside it needs `REQUIRES_NEW`. Required delivery is an outbox — see the `postgres` skill.

## Security and scheduling — every version

- **`@RolesAllowed` and `@PreAuthorize` on a bean are inert without `@EnableMethodSecurity`** (`@EnableWebSecurity` does not turn it on). Check the configuration before relying on one; without it, the role check is explicit code against the principal.
- **`@Scheduled` runs on every instance.** Without ShedLock or similar, a job is idempotent or claims its rows with `FOR UPDATE SKIP LOCKED` (see the `postgres` skill).
- **A new cron gets a second nobody else uses.** Copying a neighbour's `0 */5 * * * *` starts both on one tick of a small scheduler pool, sharing whatever rate limit they call. Offset the second or the minute.

## Errors — every version

- **Keep the error contract the API already has.** Problem Details (`spring.mvc.problemdetails.enabled`) is for an API that uses it or a migration that was asked for.
- **`@RestControllerAdvice` does not see the security filter chain.** A 401 or 403 from a filter goes through `AuthenticationEntryPoint` and `AccessDeniedHandler`, which need the same format.
- **A 500 returns a generic message**; the exception goes to the log, never into the body.
