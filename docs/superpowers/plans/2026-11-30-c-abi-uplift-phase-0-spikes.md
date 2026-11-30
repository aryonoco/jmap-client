# C ABI Uplift Phase 0 (Spikes) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Answer spikes S1–S8 of the C ABI uplift with measured evidence.
Record each answer, with the recipe its owning phase needs, in
`docs/design/19-Phase-0-Spike-Results.md`. Amend doc 18 wherever an answer
changes a decision, after the owner has ruled on it.

**Architecture:** Every spike is a throwaway experiment in the git-ignored
`tmp/spikes/<id>/`. Nim compiled there inherits the repo-root `config.nims`
battery, which was verified on 2026-11-30 with an `Uninit` canary.

Each task:
1. writes its acceptance probes first
2. builds the candidate mechanism
3. measures
4. commits only its section of the results document

A few persistent artefacts are also committed: clang in the devcontainer,
three RFC texts, and (outside this repo) public forks of the
json-serialization set. The last task takes every result that changes a
decision to the owner before doc 18 is amended.

**Tech Stack:**
- Nim 2.2.14 (ARC, threads, panics) and nimble 0.26.2
- GCC and GNU binutils (`ld`, `objcopy`, `nm`, `readelf`), on Debian trixie
  aarch64
- clang-19 with libFuzzer
- the system libcurl 8.14.1 (OpenSSL backend)
- nim-bearssl
- status-im `nim-json-serialization` v0.5.0 and its dependencies
- Python 3 stdlib, for fixture servers only
- the `openssl` CLI, `strace` and `gh`
- Docker, running Stalwart 0.15, James 3.9 and Cyrus 3.12.2

**Spec:** `docs/design/18-C-ABI-Uplift-Design.md`. Read §4 (D4, D9, D10,
D20, D34, D36, D37 and D41), §5, §6.6–§6.9, §7.3, §7.4, §8, §11 and §15
before starting.

## Global Constraints

**Compiler and battery**
- Nim 2.2.14 with `--mm:arc`, `--threads:on` and `--panics:on`, plus
  `strictDefs` and the warning-as-error battery from `config.nims`.
  "Never loosen compiler or analyser settings."
- That rule binds spike code too: no `{.push warning[X]: off.}`, no
  `--warning:X:off`, no `--hint:X:off` beyond what `config.nims` sets, no
  nimalyzer `ruleOff`.
- A spike that needs a suppression to proceed has found something. Record
  it as a finding; do not suppress it.

**Spike workspace**
- Each spike lives in `tmp/spikes/sN-<name>/`, ignored by `.gitignore`'s
  `tmp/` rule.
- Spike code is **never committed** (owner decision, 2026-11-30). It survives
  across sessions on the workspace mount, but nothing may depend on that.

**What is committed in phase 0**
- this plan
- `docs/design/19-Phase-0-Spike-Results.md`
- `docs/rfcs/rfc8030-webpush-protocol.txt`,
  `docs/rfcs/rfc8188-encrypted-content-encoding.txt` and
  `docs/rfcs/rfc8291-webpush-encryption.txt`
- `.devcontainer/Dockerfile` tool additions
- the doc 18 amendments made in Task 11

Nothing under `src/`, `include/`, `tests/`, `ctests/` or `examples/` changes,
and neither does `jmap_client.nimble`, `config.nims`, `justfile` or
`REUSE.toml`.

**Self-contained results**
- Because the probes are throwaway, every results section carries the exact
  recipe its owning phase needs: flags, commands, option lists, and code
  excerpts of no more than about 40 lines each.

**Tools**
- Tools come from apt or mise only.
- Install each one in the running container (`sudo apt-get install -y
  --no-install-recommends …`, or `mise use`). In the same task and commit,
  persist it in `.devcontainer/Dockerfile`'s apt list or in `mise.toml`.
- A tool available from neither: stop and ask the owner about that tool.

**Outward actions**
- Only Tasks 5 and 6 act outside the repo: they create public forks under
  the owner's GitHub account (`gh` is logged in as `aryonoco`), on a branch
  named `jmap-client/battery`, and push it. Approved by the owner on
  2026-11-30.
- No upstream PRs or issues.
- The phase branch is committed, never pushed.

**Branch**
- `phase-0/spikes`, created from `docs/c-abi-uplift-design` at `884a212`.

**Names the spec fixes, used verbatim in probes**
- the runtime entry is renamed with `--nimMainPrefix`
- version node `JMAP_0.2`
- SONAMEs `libjmap_client.so.0.2` and `libjmap_client_core.so.0.2`
- the exported prefix `jmap_`
- installing the allocator after first use is misuse and changes nothing

**Thresholds set by this plan** (the owner may override them in Task 11)
- Cancellation is "prompt" (§6.8) when p99 is 100 ms or less.
- A total deadline may overshoot by at most 500 ms.
- Streaming 256 MiB grows peak RSS (`VmHWM`) by 8 MiB or less.

**Stop rules**
- S1 with no passing mechanism: stop and consult the owner before any
  fallback (§15).
- A result that changes a D-row, a §6/§7 statement or a §8 fact: record it
  under "Consequences for doc 18" and **do not edit doc 18** until Task 11's
  owner review.
- A spike that cannot meet its acceptance criteria with the listed
  candidates: record the failure and stop. Do not invent unlisted
  mechanisms without asking.

**Commits**
- Linux-kernel style. The subject is `subsystem: imperative summary`, under
  75 characters. The body is wrapped at about 75 columns and says why.
- Every body ends with exactly these lines and no other AI attribution:
  ```
  Co-developed-by: Aryan Ameri <github@aryan.ameri.coffee>
  Signed-off-by: Aryan Ameri <github@aryan.ameri.coffee>
  Assisted-by: Claude:claude-5-fable
  ```
- Run `just reuse` before every commit. Task 11 runs `just ci` (my call: the
  intermediate commits touch only documents and the Dockerfile).

**Prose**
- British English. Comments explain why. Wire identifiers keep the RFC
  spelling.

**Host facts**
- Linux aarch64. libcurl headers are in
  `/usr/include/aarch64-linux-gnu/curl/`. `sudo` works.
- The devcontainer's hostname is `jmap-client` on Docker network `jmap-net`.
- Test servers:

  | Server | Session URL | Account |
  |---|---|---|
  | Stalwart | `http://stalwart:8080/jmap/session` | `alice` / `alice123` |
  | James | `http://james:80/jmap/session` | `alice@example.com` / `alice123` |
  | Cyrus | `http://cyrus:8080/jmap` | `alice` / `any` |

  Cyrus answers `PushSubscription/get` with `unknownMethod` (observed
  2026-11-30).

## Review Focus

1. **Allocation sites outside the four libc imports escape the hook.**
   Examples: `strdup`, `posix_memalign`, or C sources compiled into the
   library. Expected: none of jmap's own objects reference a libc allocator.
   Pinned in Task 1 by `no_libc_allocator_refs`.
2. **The host initialised libcurl before jmap's first call.** Expected: jmap
   still works, and libcurl's allocations demonstrably bypass the hooks.
   That is recorded and documented, not left silent. Pinned in Task 1 by
   `host_initialised_curl_first`.
3. **A SIGTERM handler fires cancellation while libcurl is stuck in name
   resolution.** Expected: the call returns cancelled within the threshold,
   with no deadlock in cleanup; the handler does nothing but an atomic
   store. Pinned in Task 3 by `cancel_from_signal_handler_during_dns`.
4. **A consumer links the static archive into its own shared object (a
   plugin), beside another static Nim library.** Expected: it links; lazy
   init and thread-locals work inside the `dlopen`ed plugin. Pinned in Task 7
   by `archive_inside_consumer_shared_object`.
5. **A clean machine restores from `nimble.lock`, with no warm
   `~/.nimble`.** Expected: identical sources, including BearSSL's C files and
   the fork commits, and a build that passes under the battery. Pinned in
   Tasks 5 and 6 by `lock_restores_on_clean_nimble_dir`.

## Results section format

Each spike's section in `docs/design/19-Phase-0-Spike-Results.md` has these
headings, in this order:

```markdown
## S<n>. <title>

**Question.** <verbatim from doc 18 §11>
**Answer.** <one paragraph: yes / no / which mechanism>
**Evidence.** <table: test → result, with numbers, versions and the command that produced it>
**Recipe for phase <k>.** <exact flags, commands, option lists, short code excerpts>
**Consequences for doc 18.** <"None", or each affected D-row/§/fact with the proposed change>
**Open items.** <anything the owning phase must still decide>
```

## Task dependency map

- Task 1 (S1a) → Task 2 (S1b): the same probe library.
- Tasks 1 and 2 → Task 7 (S8): the redirect and fatal hooks are built into
  the archive.
- Task 6 (S4) → Task 7 (S8): BearSSL sources.
- Task 6 (S4) → Task 10 (S5): `decryptPush`.
- Task 5 (S7) → Task 8 (S6): the decode fuzz target.
- Tasks 3, 4 and 9 are independent.
- Task 11 comes last.

---

### Task 1: Branch, results document, and S1a allocator redirect

**Files:**
- Create: `docs/design/19-Phase-0-Spike-Results.md`, with an SPDX comment
  header copied from doc 18's first four lines and a title.
  - Preamble: status line, date, and a link to doc 18 §11.
  - A summary table, filled in by Task 11.
  - One empty section per spike: S1a, S1b, S2a, S2b, S3, S4, S5, S6, S7 and
    S8. S1b is added by this plan, because phase 1's fatal callback depends
    on it.
- Commit: this plan file.
- Workspace (not committed): `tmp/spikes/s1-alloc/`
  - `alloclib.nim`
  - `redirect.h`
  - `trampolines.c`
  - `t_alloc.c`
  - `build.sh`

**Interfaces:**
- Produces (used by Tasks 2 and 7): the hook shape every spike uses.

  ```c
  typedef struct spike_allocator {
      void *(*malloc_fn)(void *ud, size_t size);
      void *(*realloc_fn)(void *ud, void *ptr, size_t size);
      void  (*free_fn)(void *ud, void *ptr);
      void *ud;
  } spike_allocator_t;
  int  spike_set_allocator(const spike_allocator_t *a); /* 0 ok; -1 misuse after first use */
  int  spike_alloc_work(int n);    /* makes >= n Nim heap allocations, incl. seq growth (realloc), strings, refs, a Table */
  int  spike_curl_init(void);      /* curl_global_init_mem(CURL_GLOBAL_DEFAULT, trampolines...) */
  void spike_cleanup(void);        /* spikeNimDestroyGlobals(); curl_global_cleanup() */
  ```

- Produces the trampolines `jmap__malloc`, `jmap__calloc` (overflow-checked
  and zeroing), `jmap__realloc`, `jmap__free` and `jmap__strdup`. Each
  forwards to the installed hooks, or to libc when none are set.
- `spike_set_allocator` lives in `trampolines.c`, not in Nim, and never
  triggers initialisation, because `spikeNimMain` itself allocates. It
  stores the hook table, unless an atomic "initialiser started" flag is set,
  in which case it returns -1.
- Every other export first runs the lazy initialiser: `pthread_once` around
  `spikeNimMain`, emitted the same way as the doc 18 §8 probe. The
  initialiser sets the flag before it runs `spikeNimMain`.
- Build flags: `--app:lib --noMain -d:useMalloc -d:noSignalHandler
  --nimMainPrefix:spike`, plus whichever redirect mechanism passes.

- [ ] **Step 1: Create the branch and commit the plan**

```bash
git switch -c phase-0/spikes docs/c-abi-uplift-design
git add docs/superpowers/plans/2026-11-30-c-abi-uplift-phase-0-spikes.md
git commit   # subject: "docs/plans: add the C ABI uplift phase 0 plan"
```

- [ ] **Step 2: Write the acceptance probe `t_alloc.c`**

It is built with `gcc -std=c11 -Wall -Wextra -Werror
-fsanitize=address,undefined`. Each test runs in a `fork()`ed child, so that
process-wide state starts clean. The hooks count calls with C11 atomics and
forward to libc.

| Test | Assertion |
|---|---|
| `hooks_see_every_allocation` | Install the hooks before the first call. Then `spike_alloc_work(1000)` makes `malloc_count + realloc_count` reach at least 1000. Then call `spike_cleanup()`. Record the outstanding count; don't assert on it. |
| `late_install_is_misuse` | After one call, `spike_set_allocator(&other) == -1`. Later allocations still reach the first hooks; `other`'s counters stay 0. |
| `concurrent_threads` | 8 threads each call `spike_alloc_work(10000)`. The counters reach at least 80000, and there is no ASan or UBSan report. |
| `curl_allocations_routed` | Install the hooks, then `spike_curl_init() == 0`. Then `curl_easy_init()`, `curl_easy_setopt(h, CURLOPT_URL, "https://example.invalid/")` and `curl_easy_cleanup(h)` increase the hook count by more than 0. |
| `host_initialised_curl_first` | `curl_global_init(CURL_GLOBAL_DEFAULT)` runs **before** `spike_set_allocator`. Then call `spike_curl_init()` and do the same easy-handle calls. Record the return code and the hook-count delta; the expected delta is 0. The test passes when the behaviour is observed and printed. Its purpose is documentation (Review Focus 2). |

`build.sh` adds the static test `no_libc_allocator_refs`. It runs `nm -u`
over every object in the spike's nimcache **except** `trampolines.o`. It
fails if it finds any of: `malloc`, `calloc`, `realloc`, `free`, `strdup`,
`strndup`, `posix_memalign`, `aligned_alloc`, `memalign`, `valloc`, `pvalloc`
or `reallocarray`.

- [ ] **Step 3: Run the probe against a plain build (no redirect)**

Run: `bash build.sh plain && ./t_alloc`

Expected: `hooks_see_every_allocation` FAILs (count 0), and
`no_libc_allocator_refs` FAILs, listing `malloc`, `free` and the others.
This proves the probe can detect escapes.

- [ ] **Step 4: Implement candidate M1, a forced-include redirect**

Pass `--passC:"-include $PWD/redirect.h"`. The header includes `<stdlib.h>`
and `<string.h>` **first**, then defines function-like macros. Because the
system prototypes are already declared, the macros never rewrite them:

```c
#include <stdlib.h>
#include <string.h>
void *jmap__malloc(size_t); void *jmap__calloc(size_t, size_t);
void *jmap__realloc(void *, size_t); void jmap__free(void *); char *jmap__strdup(const char *);
#ifndef JMAP_ALLOC_TRAMPOLINES      /* defined only by trampolines.c, which calls the real libc */
#define malloc(n)     jmap__malloc(n)
#define calloc(n, s)  jmap__calloc(n, s)
#define realloc(p, n) jmap__realloc(p, n)
#define free(p)       jmap__free(p)
#define strdup(s)     jmap__strdup(s)
#endif
```

Compile `trampolines.c` into the library with `{.compile.}`, and define
`JMAP_ALLOC_TRAMPOLINES` before the forced include takes effect. Add a macro
for every further symbol that `no_libc_allocator_refs` names.

- [ ] **Step 5: Run the probe on M1**

Run: `bash build.sh m1 && ./t_alloc`

Expected: every test PASSes, and `host_initialised_curl_first` prints its
observed delta.

If M1 fails any test, record why. Then try **M2**: link the shared library
with `-Wl,--wrap=malloc,--wrap=calloc,--wrap=realloc,--wrap=free,--wrap=strdup`
and supply `__wrap_*` trampolines. Rerun.

M3 (`objcopy --redefine-syms` on the prelinked object) is evaluated in
Task 7 only if both M1 and M2 fail.

If none passes, apply the S1 stop rule.

- [ ] **Step 6: Record portability by design**

For the passing mechanism, write down how it maps to the two other targets
(D6), without running anything:
- clang: `-include`
- MSVC: `/FI`
- macOS and Windows: whether an equivalent exists at all for `--wrap`

- [ ] **Step 7: Write the S1a section and commit**

First create `docs/design/19-Phase-0-Spike-Results.md` as described under
**Files**, then fill in S1a. The section must include:
- the trampoline semantics (calloc overflow check; realloc(NULL)/realloc(p,0)
  behaviour; free(NULL))
- the full list of redirected symbols
- the `curl_global_init_mem` call
- the observed host-first behaviour, for the D36 header text

```bash
just reuse
git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S1a (allocator redirect)"
```

---

### Task 2: S1b fatal-path interception and signal hygiene

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (the S1b section).
- Workspace: extend `tmp/spikes/s1-alloc/` with `t_fatal.c`, plus these
  exports in `alloclib.nim`:
  - `spike_set_fatal_handler`
  - `spike_trigger_defect`
  - `spike_set_fail_after`, which makes the hooks return NULL after *n*
    allocations

**Interfaces:**
- Consumes: Task 1's library, hooks and build flags (M-winner).
- Produces (used by Task 7):

  ```c
  typedef void (*spike_fatal_fn)(void *ud, const char *reason); /* reason is a static string */
  int  spike_set_fatal_handler(spike_fatal_fn fn, void *ud);    /* C-side, set-once: a second call returns -1; callable before or after init */
  void spike_trigger_defect(void);                              /* deliberate IndexDefect */
  ```

- The lazy initialiser installs Nim's `outOfMemHook` and
  `unhandledExceptionHook`. Each calls the C handler, if one is set, with a
  static reason (`"out of memory"` or `"internal bug check"`), then calls
  `abort()`.

- [ ] **Step 1: Write `t_fatal.c`**

Every case runs in a `fork()`ed child whose stderr is a pipe. The parent
reads that pipe and `waitpid`s the child.

| Test | Assertion |
|---|---|
| `oom_calls_handler_then_abort` | With `spike_set_fail_after(100)`, `spike_alloc_work(100000)` → `WIFSIGNALED && WTERMSIG == SIGABRT`. The handler wrote `"F:out of memory"` to a marker pipe, and the child's stderr pipe received 0 bytes. |
| `defect_calls_handler_then_abort` | `spike_trigger_defect()` → SIGABRT, marker `"F:internal bug check"`, 0 stderr bytes. |
| `no_handler_still_aborts_silently` | No handler installed; both triggers → SIGABRT, 0 stderr bytes. |
| `hooks_fire_on_foreign_thread` | The library initialises on the main thread; the defect is triggered on a new `pthread`. The handler still fires. If it does not, the hooks are thread-local; record that as a phase-1 consequence. |
| `signal_dispositions_unchanged` | Snapshot `sigaction` for every signal from 1 to `NSIG-1`, skipping SIGKILL and SIGSTOP, before the first call and after the first call plus work. The two snapshots are identical. |
| `signal_control_detects_f2` | The same comparison against a build **without** `-d:noSignalHandler` shows differences. This proves the test can detect F2. |

- [ ] **Step 2: Run against Task 1's library, before the hooks are installed**

Run: `./t_fatal`

Expected: the OOM and defect tests FAIL, with exit status 1 instead of
SIGABRT and non-empty stderr ("out of memory" or "Error: unhandled
exception"). This reproduces F3.

- [ ] **Step 3: Install the two hooks in the lazy initialiser**

Find out whether `outOfMemHook` and `unhandledExceptionHook` are
`{.threadvar.}`; `lib/system.nim` declares them around line 1895. Record
the answer.

- [ ] **Step 4: Run and record**

Run: `./t_fatal`. Expected: every test PASSes.

- [ ] **Step 5: Static exit and stderr audit**

1. Run `nm -u` over the Nim objects of a `-d:release` build. Record every
   remaining reference to `exit`, `_exit`, `fwrite`, `fputs`, `fprintf`,
   `printf`, `puts`, `write`, `stderr` or `stdout`.
2. Grep the generated C for each one's callers.
3. Classify each as one of:
   - unreachable once the hooks are installed
   - reachable, so phase 1 must remove it
   - libc-internal

- [ ] **Step 6: Write the S1b section and commit**

The section must include the hook-installation excerpt and the audit table.

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S1b (fatal paths, signals)"
```

---

### Task 3: S2a libcurl binding, total deadlines and cancellation latency

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S2a).
- Workspace: `tmp/spikes/s2-curl/`
  - `curlbind.nim`: hand-written `importc` bindings. No wrapper package,
    because §5's dependency list has none.
  - `fixture.py`
  - `stall_dns.c`
  - `t_s2a.nim`
  - throwaway `cert.pem` and `key.pem` made with `openssl req -x509`, with
    SAN `DNS:localhost`

**Interfaces:**
- Produces (used by Task 4):
  - **`curlbind.nim`**: one Nim proc per `curl_easy_setopt` argument
    class, all `importc: "curl_easy_setopt", header: "<curl/curl.h>"`, so
    that Nim type-checks each class (`clong`, `cstring`, `pointer`,
    `curl_off_t`, callback). Also the `multi` calls needed below. Linked
    with `{.passL: "-lcurl".}`.
  - **`fixture.py`**: run as `python3 -I fixture.py --port 18080
    --tls-port 18443 --cert cert.pem --key key.pem`. Endpoints:

    | Endpoint | Behaviour |
    |---|---|
    | `GET /hang` | Reads the request and never responds |
    | `GET /drip?n=60` | Sends the headers, then one byte per second |
    | `GET /big?mib=N` | A Content-Length body |
    | `GET /chunked-forever` | Chunked transfer that never ends |
    | `GET /redirect?to=URL` | 302 |
    | `PUT /sink` and `POST /sink` | Discards the body; replies with the byte count |
    | `POST /close-early` | Reads 64 KiB, then closes the socket |

  - **`stall_dns.so`**: an `LD_PRELOAD` shim. Its `getaddrinfo` sleeps
    30 s for any host ending in `.stall.test` and delegates every other
    host.

- [ ] **Step 1: Write `t_s2a.nim`**

It compiles under the battery with `{.push raises: [].}`, uses
`std/monotimes` and `std/atomics`, and prints a results table. It
`doAssert`s every acceptance condition.

| Test | Assertion |
|---|---|
| `deadline_covers_dns` | Runs with `LD_PRELOAD=./stall_dns.so`. GET `http://x.stall.test:18080/` with `CURLOPT_TIMEOUT_MS=2000` returns 28 (`CURLE_OPERATION_TIMEDOUT`) after 2.0–2.5 s. `curl_easy_cleanup` then takes under 100 ms. Record the resolver: `curl_version_info` AsynchDNS, threaded or c-ares. |
| `deadline_covers_slow_body` | `/drip` with `TIMEOUT_MS=2000` → 28 within 2.5 s. This is a total deadline, not a per-read one (F7). |
| `connect_timeout_separate` | `CONNECTTIMEOUT_MS=500` to `http://192.0.2.1:9/` → 28 within 1.0 s. Record it if Docker networking answers "unreachable" instead. |
| `cancel_latency_easy` | `/hang` with an `XFERINFOFUNCTION` that returns 1 once the atomic flag is set. Another thread sets the flag at t = 1 s. Over 20 runs, record p50 and p99 of the time from set to return. |
| `cancel_latency_multi_poll` | The same through the multi interface: `curl_multi_perform`, then `curl_multi_poll(…, 50)`, checking the flag after each poll. Over 20 runs, record p50 and p99. |
| `cancel_latency_multi_wakeup` | The flag set plus `curl_multi_wakeup` from another thread. Over 20 runs, record p50 and p99. |
| `cancel_from_signal_handler_during_dns` | DNS is stalled. A `setitimer` SIGALRM handler at 1 s does **only** the atomic store. Use the best async-signal-safe mechanism above. It returns within 100 ms of the signal, and cleanup takes under 100 ms (Review Focus 3). |

Acceptance: at least one mechanism has p99 ≤ 100 ms both while idle and
during the DNS stall, with a firing path that is async-signal-safe.

- [ ] **Step 2: Run before the shim and fixtures exist**

Run: `nim c -r t_s2a.nim`

Expected: FAILs on missing fixtures. This confirms the harness asserts
rather than passing vacuously.

- [ ] **Step 3: Build `stall_dns.so` and start `fixture.py`**

Rerun the probe: `LD_PRELOAD=$PWD/stall_dns.so ./t_s2a`

- [ ] **Step 4: Record the results**

Record the tables, the binding pattern (an excerpt of `curlbind.nim`), and
any friction with the battery.

If only the multi mechanisms meet the threshold, add this under
"Consequences for doc 18": §6.8 says the driver checks cancellation "from
libcurl's progress callback", which becomes a multi-based driver loop. That
goes to Task 11.

- [ ] **Step 5: Commit**

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S2a (deadlines, cancel)"
```

---

### Task 4: S2b streaming callbacks, signals, redirects and environment isolation

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S2b).
- Workspace: `tmp/spikes/s2-curl/`
  - `t_s2b.nim`
  - `getenv_log.c`: an `LD_PRELOAD` shim that intercepts `getenv` and
    `secure_getenv`. For each call it logs the name and the calling DSO,
    found with `dladdr(__builtin_return_address(0))`, to
    `$GETENV_LOG`.
  - `proxy_trap.py`: listens on 127.0.0.1:18999 and counts connections.

**Interfaces:**
- Consumes: Task 3's `curlbind.nim`, `fixture.py` and certificate.
- Produces (used by Task 11 and phase 3): the isolating per-handle option
  set, and the list of residual process-wide inputs.

- [ ] **Step 1: Write `t_s2b.nim`**

| Test | Assertion |
|---|---|
| `upload_streams_constant_memory` | PUT 268435456 bytes to `/sink` from a `READFUNCTION` generator, with `INFILESIZE_LARGE` set. The server reports 268435456. `VmHWM` grows by 8 MiB or less. |
| `download_streams_constant_memory` | `/big?mib=256` into a discarding `WRITEFUNCTION`: 268435456 bytes, `VmHWM` growth of 8 MiB or less. |
| `write_callback_abort` | Return `CURL_WRITEFUNC_ERROR` after 1 MiB → 23 (`CURLE_WRITE_ERROR`), within 100 ms of the callback returning. |
| `chunked_cap` | `/chunked-forever` with `CURLOPT_MAXFILESIZE_LARGE = 1048576`. Record whether libcurl stops mid-stream with 63. Either way, show that a counting write callback stops at no more than 1 MiB plus one chunk; that is the core's own budget path. |
| `no_sigpipe` | The test explicitly sets SIGPIPE to `SIG_DFL`. POST 8 MiB to `/close-early` over HTTP and over HTTPS (`CAINFO=cert.pem`) with `NOSIGNAL=1`. The process survives; record the result (55 or 56). |
| `signal_dispositions_unchanged` | `sigaction` snapshots for 1..NSIG-1, taken before `curl_global_init` and after init plus every transfer above, are identical. |
| `redirect_not_followed` | `/redirect?to=https://localhost:18443/sink` → status 302, and `CURLINFO_REDIRECT_URL` equals the target. `CURLOPT_PROTOCOLS_STR "https,http"` makes `file:///etc/hostname` fail with 1 (`CURLE_UNSUPPORTED_PROTOCOL`). |
| `environment_isolation` | See below. |

`environment_isolation` runs as a child under `LD_PRELOAD=getenv_log.so`,
with these variables set:

| Variable | Value |
|---|---|
| `http_proxy`, `HTTP_PROXY`, `https_proxy`, `HTTPS_PROXY`, `ALL_PROXY` | `http://127.0.0.1:18999` |
| `NO_PROXY` | empty |
| `CURL_CA_BUNDLE`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `OPENSSL_CONF` | `/nonexistent` |
| `SSLKEYLOGFILE` | `$PWD/keys.log` |
| `CURL_SSL_BACKEND` | `bogus` |
| `HOME`, `CURL_HOME` | a temporary directory holding a `.netrc` and a `.curlrc` |

It performs an HTTPS GET to `https://localhost:18443/big?mib=1` with the
candidate option set:

| Option | Value |
|---|---|
| `PROXY` | `""` |
| `NETRC` | `CURL_NETRC_IGNORED` |
| `PROTOCOLS_STR` | `"https,http"` |
| `FOLLOWLOCATION` | 0 |
| `CAINFO` | `cert.pem` |
| `CAPATH` | NULL |
| `SSL_VERIFYPEER` | 1 |
| `SSL_VERIFYHOST` | 2 |
| `NOSIGNAL` | 1 |
| `USERAGENT` | explicit |
| `SSLVERSION` | `CURL_SSLVERSION_TLSv1_2` |
| `COOKIEFILE`, `HSTS`, `ALTSVC` | unset |

Assertions:
- the transfer succeeds
- `proxy_trap.py` counted 0 connections
- record the full getenv log, split into names read at init and names read
  per transfer, with the calling DSO
- record whether `keys.log` was written
- record the effect of `CURL_SSL_BACKEND`

Separately, run `strace -f -e trace=openat` on the same child and record the
files it opens, such as `openssl.cnf`, the CA bundle and `.netrc`.

- [ ] **Step 2: Run before the shims exist**

Run: `nim c -r t_s2b.nim`

Expected: `environment_isolation` FAILs (no log). The others either run, or
FAIL on missing fixtures.

- [ ] **Step 3: Build the shims and the proxy trap, then run everything**

Iterate on the option set until no proxy connection happens and every
remaining getenv call comes from libcurl's or OpenSSL's process-wide
initialisation.

- [ ] **Step 4: Write the S2b section and commit**

The section must include:
- the final option table
- the residual-inputs list (verbatim material for the header's D36 text)
- the streaming numbers
- the redirect and SIGPIPE results

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S2b (streams, environment)"
```

---

### Task 5: S7 json-serialization fork set, public forks, lock and `results` shadowing

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S7).
- Workspace: `tmp/spikes/s7-json/`
  - `upstream/`: clones of status-im's `nim-json-serialization` at tag
    `v0.5.0`, plus whatever `serialization`, `faststreams`, `stew` and
    `results` revisions its `.nimble` resolves to
  - `sandbox/sandbox.nimble`
  - `sandbox/config.nims`: it only includes `nimble.paths`; the repo-root
    `config.nims` still applies
  - `sandbox/jmapdecode.nim`
  - `sandbox/t_decode.nim`
- Outward: public forks `aryonoco/<repo>`, only for packages that need
  patches, each with a branch `jmap-client/battery`.

**Interfaces:**
- Produces (used by Task 8 and phase 2):
  - `jmapdecode.nim` carries the L2 module header verbatim: `{.push raises:
    [], noSideEffect.}` followed by `{.experimental: "strictCaseObjects".}`.
  - It exports:

    ```nim
    func decodeSession*(s: string, conf: JsonReaderConf): Result[SessionLite, string]
    ```

    `SessionLite` holds:
    - `capabilities: Table[string, JsonString]`
    - `accounts: Table[string, AccountLite]`
    - `apiUrl`, `downloadUrl`, `uploadUrl`, `eventSourceUrl` and `state`,
      all `string`
  - Also: the fork URLs and commit SHAs, and the working `requires` lines.

- [ ] **Step 1: Inventory**

Record:
- json-serialization v0.5.0's commit SHA and its `requires`
- the revision of each dependency that nimble resolves, with its SHA

- [ ] **Step 2: Write `t_decode.nim`** (testament style: `doAssert`, no `unittest`)

Each test calls a pure `func` wrapper that returns `Result`.

| Test | Assertion |
|---|---|
| `typedDecodeWorks` | `[{"id":"e1","subject":"hi","size":3},{"id":"e2","size":4}]` → 2 items; `e2.subject.isNone` |
| `unknownFieldsAllowed` | `{"id":"e1","size":1,"unknownProp":true}` decodes with `allowUnknownFields` |
| `stringLimitEnforced` | `conf.stringLengthLimit = 8` with a 23-character subject → err |
| `arrayLimitEnforced` | `conf.arrayElementsLimit = 2` with 3 elements → err |
| `depthLimitEnforced` | `"[" * 100000 & "]" * 100000` → err; no crash |
| `loneSurrogateRejected` | `"\ud800"` → err |
| `escapedNulPreserved` | `"nul \u0000 inside"` → ok, `len == 11` |
| `rawInvalidUtf8Accepted` | Raw bytes `\xff\xfe` in a string → ok. This documents why our own UTF-8 hook is needed. |
| `rawSliceCapture` | `{"name":"Email/get","args":{"list":[]},"callId":"c0"}` with `args: JsonString` → `string(args) == "{\"list\":[]}"` |
| `distinctIdValidated` | A custom `readValue` for a `distinct string` Id rejects `""` and a 256-octet id |
| `optAbsentVersusNull` | `Opt[string]` with the field absent, and with `null`. Record whether the two are distinguishable; JMAP needs it for `/set` patches. |
| `tableDecode` | `decodeSession` on `tests/testdata/captured/session-stalwart.json` → ok, `accounts.len >= 1` |
| `int53Bounds` | A custom reader for JMAP `UnsignedInt` rejects 9007199254740992 and `-1` |

- [ ] **Step 3: Compile against upstream, unpatched, under the battery**

Run: `nim c -r t_decode.nim` in `sandbox/`.

Expected: FAIL with battery errors, as in doc 18 §8 (for example `Uninit` in
`reader_desc.nim`).

- [ ] **Step 4: Patch until clean**

Iterate: compile, take the first error, patch it in the local clone of the
owning package, then recompile. For each patch:
- One commit per (package, warning class), based on the pinned upstream
  revision.
- Minimal and behaviour-preserving. The message explains the warning, and
  why the change is safe, in upstream's style.
- Run the package's own test suite (`nimble test`, under upstream's config)
  after its patches. It must pass, so the patches stay upstreamable.

- [ ] **Step 5: Create the public forks and push**

For each patched package only:

```bash
gh repo fork status-im/<repo> --clone=false --remote=false
git -C upstream/<repo> remote add fork git@github.com:aryonoco/<repo>.git
git -C upstream/<repo> push fork HEAD:refs/heads/jmap-client/battery
```

Record each fork URL and branch-head SHA. Open no upstream PRs.

- [ ] **Step 6: Lock against the forks**

In `sandbox.nimble`, add `requires "https://github.com/aryonoco/<repo>#<sha>"`
for each fork. Then run `nimble lock`.

If json-serialization's own `requires "serialization"` (by name) clashes
with a forked dependency's URL, try in this order and record which works:
1. the top-level URL `requires` alone
2. the fork's `.nimble` rewritten to point at the sibling forks by URL

Record the `nimble.lock` entries: URL, `vcsRevision` and checksum.

- [ ] **Step 7: Check that the vendored copy shadows upstream `results`**

Run: `nim c --processing:filenames --listFullPaths:on t_decode.nim 2>&1 | grep -E '/results\.nim'`

Expected: only `/workspaces/jmap-client/vendor/nim-results/results.nim`. If
an upstream `results` path appears, try `--path` ordering, record the fix,
and rerun until exactly one `results` module is processed.

- [ ] **Step 8: Test `lock_restores_on_clean_nimble_dir`** (Review Focus 5)

1. Copy `sandbox/` to `sandbox-clean/`.
2. Install from the lock into an empty `--nimbleDir`, and write
   `nimble.paths` with `nimble --nimbleDir:<empty> setup`.
3. Compile and run `t_decode.nim`.

Expected:
- every test PASSes under the battery
- the installed revisions equal the lock's

Record the exact commands that worked.

- [ ] **Step 9: Write the S7 section and commit**

The section must include:
- the patch list, with fork links and SHAs
- the warning classes
- the lock layout and the shadowing mechanism
- the `optAbsentVersusNull` behaviour
- the exact commands from Step 8

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S7 (json-serialization forks)"
```

---

### Task 6: S4 RFC 8291 decryption on nim-bearssl, pinned and locked

**Files:**
- Create: `docs/rfcs/rfc8030-webpush-protocol.txt`,
  `docs/rfcs/rfc8188-encrypted-content-encoding.txt` and
  `docs/rfcs/rfc8291-webpush-encryption.txt`. Each is fetched verbatim from
  `https://www.rfc-editor.org/rfc/rfcNNNN.txt`. `REUSE.toml` already
  annotates `docs/rfcs/**`.
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S4).
- Workspace: `tmp/spikes/s4-push-crypto/sandbox/`
  - `sandbox.nimble`: `requires "bearssl == <newest tag>"`. That was v0.3.1
    when this plan was written; record the tag's date. Doc 18 §8's "v0.2.7"
    is stale.
  - `webpush.nim`
  - `t_webpush.nim`
  - `decrypt_cli.nim`

**Interfaces:**
- Produces (used by Tasks 7 and 10):

  ```nim
  type
    PushKeys* = object
      privateKey*: array[32, byte]
      p256dh*: array[65, byte]        # uncompressed X9.62 point, first octet 0x04
      auth*: array[16, byte]
    PushDecryptError* = enum
      headerTruncated, recordSizeTooSmall, keyIdNotP256Point,
      invalidPublicKey, authenticationFailed, paddingDelimiterInvalid,
      paddingNotZero
  proc generatePushKeys*(): Result[PushKeys, string]   # HMAC-DRBG seeded by BearSSL's system seeder
  func decryptPush*(body: openArray[byte], keys: PushKeys): Result[seq[byte], PushDecryptError]
  func encryptPushForTest*(plaintext: openArray[byte], asPrivate: array[32, byte],
      salt: array[16, byte], uaPublic: array[65, byte], auth: array[16, byte],
      rs: uint32, delimiter: byte, padLen: int): seq[byte]   # test-only sender
  func b64url*(data: openArray[byte]): string
  func unb64url*(s: string): Result[seq[byte], string]
  ```

  `decrypt_cli <body-file> <keys-file>` prints the plaintext, or the error
  name.
- Derivation and framing follow RFC 8291 §3.3–§3.4 and RFC 8188 §2. Accept
  a single record only (RFC 8291 §4). The final delimiter must be 0x02, and
  any padding after it must be zero.

- [ ] **Step 1: Fetch and commit the three RFC texts**

```bash
for n in 8030:webpush-protocol 8188:encrypted-content-encoding 8291:webpush-encryption; do
  curl -fsS -o "docs/rfcs/rfc${n%%:*}-${n#*:}.txt" "https://www.rfc-editor.org/rfc/rfc${n%%:*}.txt"; done
just reuse && git add docs/rfcs/rfc8030-* docs/rfcs/rfc8188-* docs/rfcs/rfc8291-*
git commit   # subject: "docs/rfcs: add RFC 8030, RFC 8188 and RFC 8291"
```

- [ ] **Step 2: Write `t_webpush.nim`**

All values are base64url, from RFC 8291 §5 and Appendix A.

| Name | Value |
|---|---|
| `ua_private` | `q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94` |
| `ua_public` | `BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4` |
| `as_private` | `yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw` |
| `as_public` | `BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8` |
| `auth_secret` | `BTBZMqHH6r4Tts7J_aSIgg` |
| `salt` | `DGv6ra1nlYgDCS1FRnbzlw` |
| `ecdh_secret` | `kyrL1jIIOHEzg3sM2ZWRHDRB62YACZhhSlknJ672kSs` |
| `PRK_key` | `Snr3JMxaHVDXHWJn5wdC52WjpCtd2EIEGBykDcZW32k` |
| `IKM` | `S4lYMb_L0FxCeq0WhDx813KgSYqU26kOyzWUdsXYyrg` |
| `PRK` | `09_eUZGrsvxChDCGRCdkLiDXrReGOEVeSCdCcPBSJSc` |
| `CEK` | `oIhVW04MRdy2XN9CiKLxTg` |
| `NONCE` | `4h_95klXJ5E_qnoN` |
| body | `DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN` |

The body decodes to **144** octets: an 86-octet header (rs = 4096,
idlen = 65) plus 58 octets of ciphertext. The RFC's example
`Content-Length: 145` is off by one; this was verified on 2026-11-30.

| Test | Assertion |
|---|---|
| `appendixAIntermediates` | Each derived value equals the table: `ecdh_secret`, `PRK_key`, `IKM`, `PRK`, `CEK`, `NONCE`. |
| `appendixABodyDecrypts` | Decrypting the body with the `ua` keys gives `"When I grow up, I want to be a watermelon"` (41 octets). |
| `appendixAEncryptMatches` | `encryptPushForTest(plaintext, as_private, salt, ua_public, auth, 4096, 0x02, 0)` equals the body, byte for byte. |
| `tamperedTagRejected` | Flipping the body's last octet gives `authenticationFailed`. |
| `wrongAuthSecretRejected` | `authenticationFailed` |
| `truncatedHeaderRejected` | The first 85 octets give `headerTruncated`. |
| `recordSizeBelow18Rejected` | rs = 17 gives `recordSizeTooSmall`. |
| `keyIdLengthNot65Rejected` | idlen = 64 gives `keyIdNotP256Point`. |
| `invalidPointRejected` | A keyid that is not on P-256 gives `invalidPublicKey`. |
| `delimiterNot2Rejected` | Re-encrypted with delimiter 0x01 → `paddingDelimiterInvalid`. |
| `zeroPaddingAccepted` | Delimiter 0x02 plus 5 zero octets → the plaintext. |
| `nonZeroPaddingRejected` | `paddingNotZero` |
| `generatedKeysRoundTrip` | `generatePushKeys()` gives `p256dh[0] == 0x04`, and a payload encrypted to the generated keys with a random AS key decrypts. |

`build.sh` adds the static test `bearsslAllocatesNothing`: `nm -u` over the
BearSSL C objects in the nimcache finds no `malloc`, `calloc`, `realloc` or
`free`.

- [ ] **Step 3: Run before implementing**

Run: `nim c -r t_webpush.nim`

Expected: FAIL (undeclared `decryptPush`).

- [ ] **Step 4: Implement `webpush.nim` on nim-bearssl's P-256, HKDF, AES-GCM and HMAC-DRBG**

Use BearSSL's constant-time implementations, and record which ones (for
example `br_ec_p256_m31` or `br_ec_all_m31`, `br_aes_ct64_ctr` and
`br_ghash_ctmul64`).

Try `decryptPush` as a `func` under `{.push raises: [], noSideEffect.}`. If
nim-bearssl's imports are not `noSideEffect`, make it a `proc` for the spike
and record the calls involved as a Task 11 question. **Add no
`{.cast(noSideEffect).}`.**

If the battery trips inside nim-bearssl's own code, fork it the way Task 5
does (D34 already prescribes a fork pin; the owner approved public forks).

- [ ] **Step 5: Run every test, including the static one, until all pass**

Run: `bash build.sh && ./t_webpush`. Expected: every test PASSes.

- [ ] **Step 6: Lock it, and test `lock_restores_on_clean_nimble_dir`** (Review Focus 5)

1. Run `nimble lock`.
2. Copy the sandbox and restore it into an empty `--nimbleDir`.

Expected:
- BearSSL's `csources` C files are present, with the same file count and
  checksums as the warm install
- `./t_webpush` PASSes

Record whether `nimble.lock` captures BearSSL's sources as a git submodule,
or as files in the package repository.

- [ ] **Step 7: Write the S4 section and commit**

The section must include:
- the version pin and its date
- the purity finding
- the constant-time implementation list
- the allocation result
- the lock and submodule finding
- excerpts of the key derivation and record parsing

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S4 (RFC 8291 on BearSSL)"
```

---

### Task 7: S8 static archive recipe

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S8).
- Workspace: `tmp/spikes/s8-static/`
  - `corelib.nim`
  - `otherlib.nim`
  - `allowlist.txt`
  - `jmap.map`
  - `consumer.c`
  - `plugin.c`
  - `plugin_host.c`
  - `build.sh`

**Interfaces:**
- Consumes:
  - Tasks 1 and 2: the trampolines, the redirect mechanism, and the
    fatal-hook installation
  - Task 6: the nim-bearssl sandbox, whose `nimble.paths` puts BearSSL's C
    sources into the archive
- `corelib.nim` builds with `--nimMainPrefix:jmap` and exports:

  ```c
  int      jmap_spike_answer(void);       /* 42 */
  unsigned jmap_spike_init_count(void);   /* times the lazy initialiser ran */
  uintptr_t jmap_spike_tls_id(void);      /* value of a {.threadvar.} set on first use per thread */
  int      jmap_spike_sha256(const uint8_t *p, size_t n, uint8_t out[32]); /* BearSSL br_sha256 */
  ```

- `otherlib.nim` is a plain Nim static library: default `NimMain`, its own
  `{.threadvar.}`, and an export `other_answer()` returning 7.
- `jmap.map` is `JMAP_0.2 { global: jmap_*; local: *; };`.

- [ ] **Step 1: Write the acceptance checks in `build.sh` and the C programs**

| Test | Assertion |
|---|---|
| `archive_exports_only_allowlist` | `nm -g --defined-only libjmap_client_core.a` gives exactly the set in `allowlist.txt`. |
| `links_beside_other_nim_static_lib` | `consumer.c` links against both archives in both orders without a multiple-definition error. It prints `42` and `7`. |
| `lazy_init_once_under_race` | 64 threads race their first call, 3 runs. `jmap_spike_init_count() == 1` and every answer is 42. |
| `tls_per_thread` | 8 threads get 8 distinct `jmap_spike_tls_id()` values. |
| `bearssl_inside_archive` | `sha256("abc") == ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad` |
| `archive_inside_consumer_shared_object` | `libplugin.so` is built from `plugin.c` and the archive with `-shared`. `plugin_host.c` `dlopen`s it and calls through. It prints 42, and the 8-thread TLS test passes inside the plugin (Review Focus 4). |
| `fully_static_executable` | `gcc -static consumer.c …` runs and prints `42 7`. Record any linker warnings. |
| `hygiene_in_static_link` | Task 2's signal-disposition and empty-stderr checks pass in the `consumer` binary. |
| `shared_from_same_object` | The shared library is built from the **same** prelinked object with `-Wl,--version-script=jmap.map -Wl,-soname,libjmap_client_core.so.0.2`. `readelf -d` shows that SONAME, and `nm -D --defined-only` lists only `jmap_*@@JMAP_0.2`. |

- [ ] **Step 2: Run against a plain `--app:staticlib` archive**

Run: `bash build.sh plain`

Expected: `archive_exports_only_allowlist` FAILs, listing `NimMain`,
`nimGC…` and similar. `links_beside_other_nim_static_lib` FAILs with
multiple definitions. This is F1 in static form.

- [ ] **Step 3: Implement recipe R1**

1. Compile with `nim c --app:staticlib --noMain --nimMainPrefix:jmap
   -d:useMalloc -d:noSignalHandler --passC:-fPIC`, plus the S1 redirect, to
   produce `libcore_raw.a`.
2. `ld -r --whole-archive libcore_raw.a -o core_prelinked.o`.
3. `objcopy --keep-global-symbols=allowlist.txt core_prelinked.o
   core_local.o`.
4. `ar rcs libjmap_client_core.a core_local.o`.

If Task 1 fell through to M3, add `--redefine-syms` here and rerun Task 1's
probe against this object.

- [ ] **Step 4: Run every check until all pass**

Run: `bash build.sh r1`. Expected: every check PASSes.

- [ ] **Step 5: Record portability by design, without running it**

- macOS: `ld -r -exported_symbols_list`.
- Windows: MSVC static libraries cannot localise symbols. Record what that
  means for D41 on Windows as an open item for Task 11.

- [ ] **Step 6: Write the S8 section and commit**

The section must include the full `build.sh` recipe and the check table.

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S8 (static archive)"
```

---

### Task 8: S6 libFuzzer over Nim-generated C

**Files:**
- Modify: `.devcontainer/Dockerfile`. Add `clang-19 libclang-rt-19-dev` to
  the existing apt `install` list. If `llvm-symbolizer-19` is missing after
  the install, add `llvm-19` too.
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S6).
- Workspace: `tmp/spikes/s6-fuzz/`
  - `planted.nim`
  - `harness.c`
  - `decode_target.nim`, which imports Task 5's `jmapdecode`
  - `build.sh`

**Interfaces:**
- Consumes: Task 5's `decodeSession`, its sandbox `nimble.paths`, and the
  fork pins.
- Each Nim fuzz library builds with `--nimMainPrefix:fuzz` and exports
  `int fuzz_one(const uint8_t *data, size_t len)`.
- `harness.c` defines `LLVMFuzzerInitialize`, which calls `fuzzNimMain()`,
  and `LLVMFuzzerTestOneInput`, which calls `fuzz_one`.
- Task 2's `unhandledExceptionHook` is installed, so a Defect becomes
  `abort()`.

- [ ] **Step 1: Install the toolchain and persist it**

```bash
sudo apt-get update && sudo apt-get install -y --no-install-recommends clang-19 libclang-rt-19-dev
```

Edit `.devcontainer/Dockerfile`'s apt list to match, then verify:
- `clang-19 --version` prints 19.1.x
- `libclang_rt.fuzzer` exists under `/usr/lib/llvm-19/lib/clang/19/lib/`

```bash
just reuse && git add .devcontainer/Dockerfile
git commit   # subject: "devcontainer: add clang and libFuzzer for fuzzing"
```

- [ ] **Step 2: Write the planted target and its acceptance test**

`planted.nim`'s `fuzz_one` reads `data[len]` (out of bounds, so an
`IndexDefect`) only when `len >= 4` and the bytes are `'J'`, `'M'`, `'A'`
and `'P'`, compared one byte at a time.

| Test | Assertion |
|---|---|
| `planted_bug_found` | `./fuzz_planted -max_total_time=120 -seed=1` on an empty corpus exits non-zero, and writes a `crash-*` file beginning with `JMAP`. |
| `control_without_nim_instrumentation_misses` | With the Nim objects built **without** `-fsanitize=fuzzer-no-link`, there is no crash in 120 s. This proves that coverage of the Nim code drives discovery; record the result if it still finds the bug. |
| `defect_reported_as_crash` | The crash report shows a deadly signal (SIGABRT) and a symbolised stack naming the Nim proc. |

- [ ] **Step 3: Implement the build recipe and run**

Nim side: `--cc:clang --clang.exe:clang-19 --clang.linkerexe:clang-19
--app:staticlib --noMain --nimMainPrefix:fuzz -d:useMalloc
--passC:"-fsanitize=fuzzer-no-link,address,undefined -g -O1"`.

Harness: `clang-19 -fsanitize=fuzzer,address,undefined harness.c libplanted.a
-o fuzz_planted`.

Run: `bash build.sh planted && ./fuzz_planted -max_total_time=120 -seed=1`.
Expected: `planted_bug_found` PASSes. Then build and run the control.

- [ ] **Step 4: Run the decode target**

Seed the corpus from `tests/testdata/captured/*session*.json`, then run
`./fuzz_decode corpus/ -max_total_time=600 -detect_leaks=1
-rss_limit_mb=2048`.

Record exec/s, the final `cov:` and `ft:` values, and any crash or leak.

A finding is a result, not a failure. Triage it to json-serialization or to
the probe type, and record it.

- [ ] **Step 5: Write the S6 section and commit**

The section must include:
- the recipe
- the numbers
- the toolchain versions
- the implications for the fuzz gate's CI time budget

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S6 (libFuzzer over Nim)"
```

---

### Task 9: S3 generator architecture

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S3).
- Workspace: `tmp/spikes/s3-gen/`
  - `spec_tables.nim`: the candidate input format
  - `impl.nim`: tiny hand-written stubs
  - `macro_gen.nim`: prototype M
  - `gen.nim`: prototype P
  - `synth.nim`: writes 900 synthetic specs. Each one forwards to one of the
    four `impl.nim` stubs of its kind, so only the generated layer scales.
  - `nimalyzer.cfg`: a copy of the repo's with the `directory` lines
    pointing at the spike directory

**Interfaces:**
- `spec_tables.nim` holds a `const` sequence of function specs. Each spec
  carries:
  - the C name
  - the kind: getter, setter, add or free
  - the owner type
  - the parameters: name, C type, and nullability as an enum, not a bool
  - the return C type
  - the lifetime class: borrowed-from-owner or owned-by-caller
  - the Nim implementation symbol
  - the RFC section
  - the doc text
- The slice covers four functions, one per kind:
  - `jmap_email_subject`: a NULL-safe getter returning `jmap_str_t`
  - `jmap_email_query_args_set_limit`: a typed `uint32_t` setter whose
    validation failure appends a diagnostic
  - `jmap_request_add_email_query`: fallible, with an out-parameter ref that
    is left untouched on failure
  - `jmap_email_free`
- Prototype M: `macro genExports(specs)` emits the `exportc` procs.
- Prototype P: the `gen` program writes `generated_exports.nim` and
  `jmap_spike.h`.

- [ ] **Step 1: Write the measurement script, `measure.sh`**

| Measure | What it records |
|---|---|
| `both_compile_under_battery` | The 4-function slice builds as `--app:lib` with M and with P. |
| `macro_can_write_header` | Whether M can write the header at compile time under the repo config without `vmopsDanger`, which the config deliberately leaves off. If it cannot, M needs a companion program, so it is a hybrid. |
| `nimalyzer_on_output` | `nimalyzer nimalyzer.cfg` over P's generated file and over M's module: findings, and whether nimalyzer sees M's expanded code at all. |
| `compile_time_900` | The median of 3 runs of `nim c --app:lib`, cold (nimcache removed) and warm, for M and P with 900 synthetic specs. |
| `diagnostic_quality` | Two injected defects: (a) a spec return type of `uint32_t` for an implementation returning `string`; (b) an unknown implementation symbol. Capture the first error line verbatim for M and P, and whether it points at the spec entry or at a generated line. |
| `deterministic_output` | P run twice gives identical SHA-256 for both outputs. |
| `h20_agreement` | The prototypes from `nim c --header` for the four functions match the generated header's, after whitespace normalisation. |

- [ ] **Step 2: Run against the stubs alone**

Run: `bash measure.sh`. Expected: FAIL, because neither prototype exists
yet.

- [ ] **Step 3: Implement M and P to the interfaces above, then rerun**

Run: `bash measure.sh`. Expected: every measure produces a value.

- [ ] **Step 4: Decide and record**

Rule: choose P unless M is strictly better on all three of nimalyzer
coverage, compile time and diagnostic quality.

Doc 18 §7.3 delegates this choice to S3. Record the choice and the evidence;
Task 11 still shows it to the owner.

- [ ] **Step 5: Write the S3 section and commit**

The section must include the input-format excerpt, the measurement table,
and verbatim diagnostics.

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S3 (generator architecture)"
```

---

### Task 10: S5 live PushSubscription against the test servers

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (S5).
- Workspace: `tmp/spikes/s5-push/`
  - `ca/`: a throwaway CA, and a leaf certificate with SAN
    `DNS:jmap-client`, made with the `openssl` CLI
  - `receiver.py`: HTTPS on `0.0.0.0:8443` and plain HTTP on `0.0.0.0:8088`.
    It appends `{ts, method, path, headers, body_b64}` to
    `received.jsonl` and replies 201.
  - `jmap.sh`: `curl` plus `jq` helpers that POST JMAP requests with Basic
    auth to each server's `apiUrl`

**Interfaces:**
- Consumes: Task 6's `generatePushKeys` and `decrypt_cli`.
- Produces: the per-server support matrix, and a proposal for permanent
  receiver infrastructure, which goes to Task 11.

- [ ] **Step 1: Write the expected matrix as checks in `run.sh`**

For each of Stalwart and James, `run.sh` asserts and records:

| Check | Assertion |
|---|---|
| `create_accepted` | A `PushSubscription/set` create with `deviceClientId "spike-<server>"`, `url "https://jmap-client:8443/<server>/1"` and `types ["Mailbox","Email"]` returns `created`. Record any server-set `expires`. |
| `verification_delivered` | A POST with a PushVerification body (`"@type":"PushVerification"`, `pushSubscriptionId`, `verificationCode`) appears in `received.jsonl` within 60 s. James runs under QEMU, hence the allowance. |
| `verification_accepted` | `/set` update with `{verificationCode}` → `updated` |
| `statechange_delivered` | `Mailbox/set` creating a mailbox for alice → a POST with `"@type":"StateChange"` and `changed.<accountId>.Mailbox` within 60 s |
| `encrypted_delivery` | A subscription created with `keys {p256dh, auth}` from `generatePushKeys` → the next StateChange POST carries `Content-Encoding: aes128gcm`, and `decrypt_cli` yields StateChange JSON. Plaintext despite keys is recorded as a deviation. |
| `types_filter_honoured` | With `types ["Mailbox"]`, an `Identity/set` change → no POST within 60 s |
| `expires_handling` | Requesting `now + 10 days` → record what the server returns |

For Cyrus, record the `unknownMethod` already observed, and confirm it once.

- [ ] **Step 2: Start the receiver and run**

Run: `bash run.sh`

Expected: some checks may FAIL at first. When `verification_delivered`
fails, read `docker logs <server> --since 5m` for TLS-trust, private-address
or SSRF refusals, then try in this order:
1. a plain `http://jmap-client:8088/...` URL, which records whether the
   server accepts non-HTTPS push URLs
2. trusting the throwaway CA inside the running container. For Stalwart,
   use its trust store, or its configuration for trusted or invalid
   certificates. For James, `keytool -importcert` into the JVM `cacerts`.

Record exactly what each server needed.

- [ ] **Step 3: Rerun until every check that the server supports passes**

Record each remaining failure as unsupported, with the evidence.

- [ ] **Step 4: Clean up so the running servers match `.devcontainer/`**

1. Destroy every spike subscription.
2. Run `just stalwart-reset` and `just james-reset`.
3. Stop `receiver.py`.

No server change persists, so nothing runs that `.devcontainer/` does not
define.

- [ ] **Step 5: Write the S5 section and commit**

The section must include:
- the matrix
- each server's requirements: HTTPS, certificate trust, private addresses
- the observed `expires` and `types` behaviour
- the proposed permanent receiver for phases 5 and 7, as a compose service,
  with how CA trust reaches each server, flagged for Task 11

Server support gaps go here, not into `known-server-deviations.md`, which
records client-code leniencies.

```bash
just reuse && git add docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: record spike S5 (live push delivery)"
```

---

### Task 11: Owner review, doc 18 amendments and phase close

**Files:**
- Modify: `docs/design/19-Phase-0-Spike-Results.md` (the summary table and
  status line).
- Modify: `docs/design/18-C-ABI-Uplift-Design.md`, only as the owner rules:
  - the status line
  - §4 rows
  - §6 and §7 statements
  - §8 facts
  - §11: add a Result column that links to doc 19's sections
  - §15
- Not in the repo: the memory file `c-abi-uplift-scope.md`. Add the phase 0
  status there.

- [ ] **Step 1: Fill in the summary table**

One row per spike: answer, mechanism chosen, and the doc 18 items affected.

- [ ] **Step 2: Collect every item that needs the owner**

That means every "Consequences for doc 18" entry that is not "None", plus
every open item that changes what a later phase builds.

Expected candidates:
- S2a's cancellation mechanism, and the §6.8 wording
- S2b's residual-environment list, for the D36 text
- S4's version pin, the purity finding, and any fork of nim-bearssl
- S3's choice
- S5's permanent receiver
- S8's Windows implication for D41
- S1b, if the hooks are thread-local
- any threshold that a spike could not meet

- [ ] **Step 3: Ask the owner with the question tool**

For each item, first write a text comparison whose options list "Pros:" and
"Cons:" grounded in doc 14 P1–P29 and CLAUDE.md's principles, cited by
number or name. Then ask through `AskUserQuestion` with short option
descriptions and **no `preview`**. Wait until every item has an answer.

- [ ] **Step 4: Amend doc 18 exactly as ruled**

1. Correct §8 fact 6: replace "v0.2.7" with the pinned version.
2. Add the phase 0 verified facts to §8, citing doc 19.
3. Add §11's Result column.
4. Set the status line to "Phase 0 complete (doc 19); phase 1 next".

Change nothing that the owner did not rule on.

- [ ] **Step 5: Run the full gate**

Run: `just ci`. Expected: it finishes green.

- [ ] **Step 6: Commit**

```bash
git add docs/design/18-C-ABI-Uplift-Design.md docs/design/19-Phase-0-Spike-Results.md
git commit   # subject: "docs/design: close phase 0 and amend the uplift design"
```

- [ ] **Step 7: Update memory and report**

Update `c-abi-uplift-scope.md` with:
- phase 0 complete
- the branch name
- the fork URLs
- the owner's rulings

Report to the owner, and stop. The phase 1 plan is written only when the
owner says so.
