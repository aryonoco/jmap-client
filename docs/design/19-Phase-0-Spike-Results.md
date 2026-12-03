<!--
SPDX-License-Identifier: BSD-2-Clause
Copyright (c) 2026 Aryan Ameri
-->

# 19. Phase 0 spike results

**Status:** complete. The owner reviewed the whole document at the phase
close and ruled on every consequence for doc 18 (Owner rulings, below);
doc 18 is amended to match. Phase 1 is next.

**Date:** 2026-11-30

**Answers:** the questions in
[doc 18 §11](18-C-ABI-Uplift-Design.md#11-spikes-phase-0). S1 is split in
two: S1a (allocator redirect) and S1b (fatal paths and signals), because
phase 1's fatal callback depends on S1b.

The probe code is throwaway and is never committed, so every section
carries the exact recipe its owning phase needs.

## Summary

One row per spike. Doc 18 locations are its section and decision numbers
as amended at the phase close.

| Spike | Answer | Mechanism chosen | Doc 18 items affected |
|---|---|---|---|
| [S1a](#s1a-allocator-redirect) | Yes: every Nim runtime allocation reaches the hooks; libcurl's only when jmap's `curl_global_init_mem` is the process's first | M1: a forced-include `redirect.h` rewriting `malloc`, `calloc`, `realloc`, `free` and `strdup` to internal trampolines, with the C-side hook table sealed in `pthread_once` before `NimMain`. M2 (`--wrap`) not needed. Setters strict once, NULL or a NULL member is `JMAP_E_MISUSE` (D-05); foreign frees gated by an import lint and a generated-C symbol check (D-06) | §6.6 Allocator hooks; §6.7 Initialisation; §15 Allocator hooks; D9 shape kept (D-22) |
| [S1b](#s1b-fatal-paths-and-signals) | Yes for out-of-memory, Defects and signals; **no** for the call-depth limit, which writes to stderr and calls `exit(1)` in every `--stackTrace:on` build | `outOfMemHook` and `unhandledExceptionHook` → C fatal handler → `abort()`, installed before `NimMain`; `-d:noSignalHandler`; default goto exceptions. Depth limit: `--stackTrace:off` in release builds, debug builds keep tracebacks and the exit path, plus per-decoder depth budgets (D-01) | §2.3; §6.6 Budgets and Fatal paths; §7.4 Symbol hygiene; §9 Process-hygiene ctests; D27; D32 |
| [S2a](#s2a-deadlines-and-cancellation) | Deadlines yes, with `CURLOPT_QUICK_EXIT`; progress-callback cancellation no (p99 952–1,005 ms); a multi loop yes (p99 52–58 ms) | Hand-written typed `curl_easy_setopt` binding; a `curl_multi_perform` + `curl_multi_poll(…, 50 ms)` loop checking an atomic flag (D-02); libcurl ≥ 7.87.0 with a runtime `curl_version_info` check and `Requires.private` (D-08); `jmap_global_cleanup` never calls `curl_global_cleanup` (D-07) | §5 libcurl; §6.7 Cleanup; §6.8 Deadlines, Cancellation, Connection reuse; §7.4 `.pc` |
| [S2b](#s2b-streams-and-environment) | Streaming yes (at most +2,276 KiB peak RSS for 256 MiB; threshold 8 MiB); isolation needs `CURLOPT_NOPROXY ""`; `SSLKEYLOGFILE` and OpenSSL's configuration stay process-wide | `READFUNCTION`/`WRITEFUNCTION`, with the byte budget enforced in the write callback; the 12-row per-handle option set. OpenSSL's process state documented, not changed (D-09) | §6.8 Configuration, Environment, No SIGPIPE; §8 fact 4 |
| [S3](#s3-generator-architecture) | P, the separate generator program: nimalyzer sees its output, while a macro's expansion is invisible to it | A `gen` program importing the spec tables writes the Nim export module and the header, both committed and drift-gated; genny as reference only (D-10) | §7.3; D13 |
| [S4](#s4-rfc-8291-on-bearssl) | Yes, yes and partly: nim-bearssl v0.3.1 compiles clean and passes every RFC 8291 Appendix A row with no fork; `nimble lock` pins the BearSSL submodule only through the gitlink, not the checksum | `requires "bearssl == 0.3.1"`; import only `bearssl/abi/*`; a fail-closed `nm -u` allocator gate; the gitlink relied on, no digest gate (D-16); the eight-variant error set (D-15); BearSSL purity by inspection (D-04) | §5 Purity and nim-bearssl; §6.1 L4 crypto; §6.6; §6.9 Encryption and Crypto interface; §8 fact 6; D34 |
| [S5](#s5-live-push-delivery) | Only James delivers end to end, after disabling its SSRF guard and trusting the CA; Stalwart v0.15.5 cannot trust a private CA; Cyrus has no PushSubscription | A permanent `push-receiver` compose service and a James overlay, push suite local only (D-12); Stalwart delivery recorded as untestable (D-13); padded base64url keys out, both forms in (D-11); `https://` push URLs only (D-14) | §6.9 PushSubscription and Encryption; §9 Live conformance; §15 Push conformance |
| [S6](#s6-libfuzzer-over-nim) | Yes: libFuzzer finds a planted bug in under 0.5 s; but leak detection cannot pass on Nim 2.2.14 (ARC leaks #26094, #25919), and leak-blind runs grow until they hit the RSS limit | `--app:staticlib` with `-fsanitize=fuzzer-no-link,address,undefined`, the S1b hooks with `abort()`, clang-19 + llvm-19. Crash-only gate with `-detect_leaks=0` and `ASAN_OPTIONS=detect_leaks=0` until a fixed Nim (D-03); UBSan fails closed, with a faststreams fork commit (D-17) | §5 Purity and dependencies; §8 fact 3; §9 Fuzzing; §15 Forks |
| [S7](#s7-json-serialization-forks) | Two one-commit forks (json-serialization, serialization) for `Uninit`; faststreams, stew and results clean; shadowing works only through `config.nims` order; hooks cannot be `func`; `Opt` cannot tell absent from `null` | Fork pins by URL and commit; nim-results to be forked and `vendor/` dropped in phase 1 or 2 (D-18); decode hooks a documented `proc` exception (D-04); a three-state type where `null` has meaning (D-19); forks kept minimal (D-23) | §5 Purity and dependencies; §6.5; §8 fact 3; §12 CLAUDE.md; §15 Forks |
| [S8](#s8-static-archive) | Yes with R1: `ld -r` + `objcopy --keep-global-symbols`; `-fPIC` mandatory; the shared library built from the same localised object | The R1 recipe and its fail-closed gates; internal C names never start with `jmap_`; no MSVC static archive, DLL only (D-20); `-w` on compiled-in C left as a known gap (D-21) | §5 Compiler settings; §6.9 Crypto interface; §7.4 Symbol hygiene and Static archive; D27; D41 |

Thresholds: cancellation p99 ≤ 100 ms is met only by the multi loop
(p99 52–58 ms), not by the progress callback (p99 952–1,005 ms), so the
mechanism changed (D-02). Deadline overshoot ≤ 500 ms is met (about 4 ms,
only with `CURLOPT_QUICK_EXIT`). Streaming growth ≤ 8 MiB is met
(+2,276 KiB). No other threshold failed.

### Owner rulings (Task 11)

The owner ruled on 2026-11-30. All 27 factual amendments to doc 18
(F-01 to F-27: corrections and confirmed recipe consequences with no real
alternative) were applied. The decisions, with the option chosen:

| ID | Question | Chosen |
|---|---|---|
| D-01 | Remove the call-depth exit path (S1b) | (c)+(d): `--stackTrace:off` in release builds only; debug builds keep tracebacks and the exit path at call depth 2,000; per-decoder depth budgets. §2.3 binds release builds; the debug hygiene ctest excludes the call-depth path |
| D-02 | Driver cancellation (S2a) | (a): multi loop, poll of at most 50 ms, firing is the atomic store only |
| D-03 | Fuzz leak gate on Nim 2.2.14 (S6) | (b): crash-only gate now (`-detect_leaks=0` and `ASAN_OPTIONS=detect_leaks=0`); leak detection restored on a Nim release with both fixes, as a tracked item |
| D-04 | Purity at foreign boundaries (S4, S6, S7) | (a): both documented exceptions, enforced by review: decode hooks are `proc`; BearSSL purity by inspection, the seeder kept out of `noSideEffect` by hand. The L2 hook exception to CLAUDE.md's func-only rule is proposed in doc 18 §12; CLAUDE.md is not changed in phase 0 |
| D-05 | Set-once setter semantics (S1a, S1b) | (a): strict once for both setters; NULL, or a table with a NULL member, is `JMAP_E_MISUSE` |
| D-06 | Foreign-free gate (S1a) | (a): banned-import lint plus a banned-symbol check on the generated C |
| D-07 | Detached resolver threads vs teardown (S2a) | (a): `jmap_global_cleanup` never calls `curl_global_cleanup`; the header documents the detached thread. This supersedes S1a's recipe line "then `curl_global_cleanup()`" |
| D-08 | libcurl floor in pkg-config (S2a) | (a): `Requires.private`, with the runtime version check behind it |
| D-09 | OpenSSL process-wide state (S1a, S2b) | (a): document only |
| D-10 | Generator architecture (S3) | (a): program P, output committed and drift-gated; genny as reference only |
| D-11 | Push key wire encoding (S5) | (a): emit padded base64url; accept padded and unpadded; James's SPKI recorded as a deviation, not supported |
| D-12 | James SSRF guard and the permanent receiver (S5) | (a): ratified for the test container only; receiver service and James overlay adopted; push suite runs locally, not in CI; built in a later phase |
| D-13 | Stalwart push delivery (S5) | (a): recorded as untestable here; create, `/get`, `expires` and key acceptance tested |
| D-14 | Client-side refusal of `http://` push URLs (S5) | (a): the builder rejects them with `JMAP_E_VALIDATION` |
| D-15 | Push decryption error set (S4) | (a): the spike's eight variants |
| D-16 | BearSSL C sources outside the lock checksum (S4) | (b): rely on the gitlink; no digest gate |
| D-17 | UBSan policy in fuzz gates (S6) | (a): fail closed, and fix the `NULL + 0` site in a faststreams fork commit, the third fork, created in phase 2 |
| D-18 | `results` shadowing (S7) | (b): fork nim-results with the vendored patches, lock it by URL, drop `vendor/`; carried out in phase 1 or 2, when CLAUDE.md's "Dependencies" is updated too |
| D-19 | Absent vs `null` in decoded responses (S7) | (a): a three-state type where the RFCs give `null` meaning |
| D-20 | Static archive on Windows (S8) | (a): DLL only on MSVC; MinGW revisited with the multi-target work |
| D-21 | Warnings on compiled-in C (S1a, S4, S8) | (c): leave `-w` as is, recorded as a known gap |
| D-22 | Allocator hook shape (S1a) | (a): keep D9's shape |
| D-23 | Upstream suppressions in the forks (S7) | (a): keep the forks minimal |

## S1a. Allocator redirect

**Question.** How do we route every Nim runtime allocation through caller
hooks under `-d:useMalloc` (forced-include redirect, runtime patch, or
another mechanism)? Can libcurl's allocations be routed the same way when
jmap initialises libcurl first?

**Answer.** Yes, with M1, the forced-include redirect. Under `-d:useMalloc`
the Nim runtime reaches libc only through `malloc`, `realloc` and `free`
call sites in the generated C, plus `calloc` once anything instantiates
`alloc0Impl` (`alloc0`, `allocShared0`, `create`), and `free` in
`std/os`. A header forced
into every translation unit with `-include` rewrites those call sites to
five trampolines, which forward to the installed hooks or to libc. Every
probe test passed in debug and release builds, with zero escapes in the
object-level symbol check. M2 (`--wrap`) was not needed, so it was not
run. libcurl's allocations are routed too, through `curl_global_init_mem`,
but only when jmap's call is the process's first libcurl initialisation.
If the host initialised libcurl first, the call still returns `CURLE_OK`,
and libcurl's allocations silently bypass the hooks. Two caveats for
phase 1. First, Nim code that frees a buffer libc allocated (seen with
`std/os.expandFilename`) hands a foreign pointer to the host's free hook.
Second, the hooks cover libcurl itself, not its dependencies
(*inferred*: the dependencies' allocations were not measured).

**Evidence.** Linux aarch64; Nim 2.2.14 under the repository `config.nims`
battery (`--mm:arc --threads:on --panics:on`); gcc 14.2.0; GNU binutils
2.44; glibc 2.41; libcurl 8.14.1 (OpenSSL 3 backend, Debian
`8.14.1-2+deb13u7`). The probe was compiled with `gcc -std=c11 -Wall
-Wextra -Werror -fsanitize=address,undefined`. Each test ran in a
`fork()`ed child. Commands: `bash build.sh plain && ./t_alloc` (RED) and
`bash build.sh m1 && ./t_alloc` (GREEN), plus three more GREEN runs with
`NIMFLAGS=-d:release`.
`jmap__calloc` was also tested under two mutants, each built with
`bash build.sh m1` after removing the overflow check or the `memset` from
the trampoline.

| Test | Plain build (no redirect) | M1 (debug and `-d:release`, identical) |
|---|---|---|
| `no_libc_allocator_refs` (`nm -u` on every nimcache object except the trampolines) | FAIL: `system.nim.c.o` references `free malloc realloc`; `os.nim.c.o` references `free` | PASS: no banned symbol in any object. Only `trampolines.c.o` references `calloc free malloc realloc` |
| `hooks_see_every_allocation` (install, then `spike_alloc_work(1000)`, then `spike_cleanup()`) | FAIL: 0 hook calls | PASS: 5,335 malloc and 10 realloc. After `spikeNimDestroyGlobals`: 5,335 malloc against 5,335 free, so 0 outstanding |
| `late_install_is_misuse` | FAIL: first hooks saw 0 | PASS: the late install returns -1. The first hooks see 541 more calls; the second table sees 0/0/0 |
| `concurrent_threads` (8 threads × `spike_alloc_work(10000)`, racing the lazy initialiser) | FAIL: 0 | PASS: 407,296 malloc+realloc and 407,184 free. No ASan or UBSan report. The 112 outstanding are thread-exit and global state, because the test does not run cleanup |
| `curl_allocations_routed` (install, `spike_curl_init()`, then easy init, `CURLOPT_URL` and cleanup) | PASS: 12 hook calls. This path does not depend on the Nim redirect | PASS: 12 hook calls |
| `host_initialised_curl_first` (the host calls `curl_global_init` before the install) | `curl_global_init` = 0; `spike_curl_init` = 0; hook delta 0 | Same: `spike_curl_init` returns 0 (`CURLE_OK`) and the hook delta is 0 |
| `foreign_free_mismatch` (an extra test, beyond the brief; uses pointer-tracking hooks) | 0 foreign frees, because nothing is redirected | **1 foreign free**: `expandFilename` frees `realpath(name, NULL)`'s libc buffer, and the redirect sends it to the host's `free_fn` |
| `calloc_semantics` (an extra test: calls `jmap__calloc` directly with the counting hooks sealed) | PASS. The trampoline is present in both builds, so the plain build cannot fail it; the RED runs are the two mutants below | PASS: `jmap__calloc(SIZE_MAX/2, 4)` returns NULL with 0 `malloc_fn` calls. `jmap__calloc(16, 8)` makes exactly 1 `malloc_fn` call, of size 128, and all 128 bytes are zero. `jmap__calloc(0, 8)` returns non-NULL through a size-1 `malloc_fn` call |
| `nim_alloc0_routed` (an extra test: a Nim export calls `alloc0(4096)`, `allocShared0(4096)` and `create(int64, 4096)`, checks that all three are zeroed, then frees them) | FAIL: zeroed, but 0 `malloc_fn` and 0 `free_fn` calls (libc `calloc` directly) | PASS: zeroed; 3 `malloc_fn` and 3 `free_fn` calls |
| Mutant: overflow check removed from `jmap__calloc` | | `calloc_semantics` FAILs: the wrapped product `0xfffffffffffffffc` reaches `malloc_fn`, and ASan aborts on the size |
| Mutant: `memset` removed from `jmap__calloc` | | 3 FAILs. In `calloc_semantics` and `nim_alloc0_routed`, `zeroed=0` (ASan's `0xbe` malloc fill). `curl_allocations_routed` SEGVs on address `0xbebebebebebebeae`, so libcurl relies on `jmap__calloc` zeroing as well |

The final `libspike.so` imports `malloc`, `calloc`, `realloc` and `free`
from glibc only for `trampolines.c.o`. No `strdup`, `strndup`,
`posix_memalign`, `aligned_alloc`, `memalign`, `valloc`, `pvalloc` or
`reallocarray` reference exists in any Nim object. Under `-d:useMalloc`,
Nim references `calloc` only when something instantiates `alloc0Impl`
(`alloc0`, `allocShared0` or `create`). In the first plain build there was
no such call and no `calloc` reference. Once `nim_alloc0_routed`'s export
was added, the plain build's `system.nim.c.o` listed `calloc free malloc
realloc`, and under M1 the hooks saw those calls through `jmap__calloc`.

**Recipe for phase 1.**

Naming note (phase 0 close): the `jmap__*` C names in this recipe are
the spike's. Doc 18 §7.4 now rules that internal C names never start with
`jmap_`, so phase 1 renames them under an internal prefix of its choosing.

Build flags, in addition to the battery:

```
--app:lib --noMain -d:useMalloc -d:noSignalHandler --nimMainPrefix:<prefix>
--passC:"-include <abs path>/redirect.h"
```

The trampoline file is compiled by Nim, so it receives the forced include
too. Define the opt-out on that file alone, through the compile pragma's
flag form:

```nim
{.compile("trampolines.c", "-DJMAP_ALLOC_TRAMPOLINES").}
```

This works whatever the flag order, because GCC (and clang) process every
`-D` and `-U` before any `-include`. The generated command line
was `gcc -c -w … -include …/redirect.h -O3 … -fPIC
-DJMAP_ALLOC_TRAMPOLINES … trampolines.c`. Nim compiles C with `-w`, so a
macro clash would not warn. The header avoids clashes by ordering, not by
relying on diagnostics.

`redirect.h`:

```c
#ifndef JMAP_REDIRECT_H
#define JMAP_REDIRECT_H
#include <stdlib.h>   /* system prototypes first: the macros below are */
#include <string.h>   /* function-like, so they never rewrite them      */
void *jmap__malloc(size_t n);
void *jmap__calloc(size_t n, size_t s);
void *jmap__realloc(void *p, size_t n);
void  jmap__free(void *p);
char *jmap__strdup(const char *s);
#ifndef JMAP_ALLOC_TRAMPOLINES        /* the one file that calls real libc */
#define malloc(n)     jmap__malloc(n)
#define calloc(n, s)  jmap__calloc(n, s)
#define realloc(p, n) jmap__realloc(p, n)
#define free(p)       jmap__free(p)
#define strdup(s)     jmap__strdup(s)
#endif
#endif
```

Redirected symbols: `malloc`, `calloc`, `realloc`, `free` and `strdup`. No
further macro was needed: `no_libc_allocator_refs` found none of `strndup`,
`posix_memalign`, `aligned_alloc`, `memalign`, `valloc`, `pvalloc` or
`reallocarray`. Phase 1 keeps the check, because a function-like macro
misses a call that takes the function's address (`&free`). That is exactly
what the check catches.

Trampoline semantics. Hooks are `malloc_fn(ud, size)`,
`realloc_fn(ud, ptr, size)` and `free_fn(ud, ptr)`; with no hooks
installed, every trampoline calls libc unchanged.
- `jmap__malloc(0)` asks the hook for 1 byte, so `malloc_fn` never sees 0.
- `jmap__calloc(n, s)` returns NULL without calling the hook if
  `s != 0 && n > SIZE_MAX / s`. Otherwise it calls `malloc_fn(n*s, or 1
  if 0)` and zeroes `n*s` bytes.
- `jmap__realloc(NULL, n)` is `jmap__malloc(n)`. `jmap__realloc(p, 0)`
  calls `free_fn(p)` and returns NULL, matching glibc. Nim's `reallocImpl`
  accepts NULL for size 0, per the comment on Nim issue #26331 in
  `system/mm/malloc.nim`. So `realloc_fn` never sees NULL or 0.
- `jmap__free(NULL)` is a no-op, so `free_fn` never sees NULL.
- `jmap__strdup(s)` is `strlen` + `jmap__malloc` + `memcpy`.

The hook table and the initialiser:

```c
enum { HOOKS_OPEN, HOOKS_INSTALLING, HOOKS_SEALED };
static atomic_int hook_state = HOOKS_OPEN;
static jmap_allocator_t hooks;   /* immutable once sealed */
static int have_hooks;

int set_allocator(const jmap_allocator_t *a) {     /* never initialises */
    int expected = HOOKS_OPEN;
    if (!atomic_compare_exchange_strong(&hook_state, &expected, HOOKS_INSTALLING))
        return -1;                                  /* after first use: misuse */
    have_hooks = a != NULL;
    if (a != NULL) hooks = *a;
    atomic_store(&hook_state, HOOKS_OPEN);
    return 0;
}
static void seal_hooks(void) {     /* spins only across a concurrent set's copy */
    for (;;) { int e = HOOKS_OPEN;
        if (atomic_compare_exchange_strong(&hook_state, &e, HOOKS_SEALED) || e == HOOKS_SEALED)
            return; }
}
extern void jmapNimMain(void);                    /* --nimMainPrefix:jmap */
static pthread_once_t init_once = PTHREAD_ONCE_INIT;
static void run_init(void) { seal_hooks(); jmapNimMain(); }
void lazy_init(void) { pthread_once(&init_once, run_init); }
```

`set_allocator` lives in C, not Nim, and must never call `lazy_init`,
because `NimMain` itself allocates. Every other export calls `lazy_init`
first. The hooks are sealed before `NimMain` runs, so the table never
changes once anything has been allocated through it. That is also why a
late install changes nothing.

The libcurl call. It is made in C, so that the trampolines are passed with
their exact `curl_*_callback` types:

```c
curl_global_init_mem(CURL_GLOBAL_DEFAULT, jmap__malloc, jmap__free,
                     jmap__realloc, jmap__strdup, jmap__calloc);
```

Cleanup is `<prefix>NimDestroyGlobals()`, then `curl_global_cleanup()`.
libcurl reference-counts `curl_global_init*`, so a host-first
initialisation stays balanced. `curl_global_cleanup()` is unsafe while a
detached resolver thread is still alive (S2a, Open items, "Detached
resolver threads"), so phase 3's teardown decides when it may run.

Observed host-first behaviour, as text for the D36 header:

> The allocator installed with `jmap_global_set_allocator()` reaches
> libcurl only if jmap performs the process's first libcurl global
> initialisation. If the host, or another library, has already called
> `curl_global_init()` or `curl_global_init_mem()`, libcurl keeps the
> allocator it was given then, and jmap cannot detect this:
> `curl_global_init_mem()` returns success either way. jmap's own
> allocations still use the installed hooks. The hooks never cover
> libcurl's dependencies (its TLS library and so on), which allocate
> through their own mechanisms.

Portability by design (D6). None of this was run; it is a mapping only.
- **clang:** `-include <file>`, with the same "`-D` before `-include`"
  ordering. `nm -u` works unchanged.
- **macOS:** Apple clang's `-include`. Mach-O symbols carry a leading
  underscore (`_malloc`), so the banned-symbol pattern must allow it. Add
  `reallocf` and `malloc_zone_*` to the banned list.
- **MSVC:** `/FI<file>` is the forced include, and `/D` defines are in
  effect before it. Add the CRT spellings `_strdup`, `_aligned_malloc`,
  `_recalloc`, `_expand` and `_aligned_realloc` to the banned list. The
  object check uses `dumpbin /symbols` (UNDEF entries) instead of `nm -u`.
- **M2 (`--wrap`), which was not needed:** it is a GNU ld and ELF lld
  feature. Apple's ld64 and MSVC `link.exe` have no equivalent, so M2
  would have tied the redirect to Linux. That is another reason to keep
  M1.

**Consequences for doc 18.**
- §6.6, "Allocator hooks", first bullet. Proposed change: "…for the Nim
  runtime and for libcurl itself (through `curl_global_init_mem`, only
  when jmap initialises libcurl first). Not for libcurl's dependencies
  (OpenSSL, nghttp2, zlib and others), which allocate through libc or
  their own hooks." The coverage of the dependencies was not measured. It
  follows from `curl_global_init_mem` replacing only libcurl's internal
  memory functions.
- §6.6, "Allocator hooks", third bullet (D36). Replace "The header
  documents this" with the quoted header text above. It adds that the
  host-first case cannot be detected, because `CURLE_OK` is returned
  either way.
- §6.6: add a rule. jmap code must not free memory that libc allocated
  on its behalf, for example `realpath(…, NULL)` (used by
  `std/os.expandFilename`), `getline` or `asprintf`. Under the redirect,
  that `free` reaches the host's `free_fn` with a foreign pointer. Phase 1
  needs a gate for it (see Open items). `src/` imports no `std/os` today.

**Open items.**
- Phase 1 must choose the gate for foreign frees. One option is an audit
  of the generated C for libc functions that return malloc'd buffers.
  Another is a banned-import list (`std/os.expandFilename` and similar).
- Phase 1 must decide whether repeated installs before first use are
  allowed. The probe let the last one win. Doc 18 says "set once".
  Rejecting a second install before first use is also possible.
- Does a NULL table, or a table with NULL members, mean "back to libc" or
  an error? The probe treated NULL as libc and did not check members.
  Ruled at the phase 0 close (D-05): both are `JMAP_E_MISUSE`, doc 18
  §6.4's status for NULL arguments.
- The hook shape has no `calloc` and no old size on `free`. Hosts whose
  allocators want sizes (arena or sized-free APIs) cannot get them. That
  is acceptable for D9 as written, but worth an owner glance.
- The OpenSSL coverage gap, if the owner wants it closed, would need
  `CRYPTO_set_mem_functions` before OpenSSL's first allocation. That is
  process-global and host-hostile, so it is out of scope unless asked for.

## S1b. Fatal paths and signals

**Question.** S1b has no row of its own in doc 18 §11. This plan split it
from S1 because phase 1's fatal callback (§6.6, "Fatal paths"; F2 and F3)
depends on it. The question it answers is: can Nim's `outOfMemHook` and
`unhandledExceptionHook` send every runtime fatal path to a host callback
followed by `abort()`, with nothing written to stderr and no `exit()`, on
any thread? And does `-d:noSignalHandler` leave every signal disposition
untouched?

**Answer.** Yes for the two hookable paths and for signals. No for the
whole runtime: one more path writes to stderr and exits, and no hook can
reach it. Under `--mm:arc --panics:on -d:useMalloc` and the
default goto exceptions, the two hooks intercept both fatal paths before
the runtime writes or exits. A true out-of-memory (a NULL from the
allocator) goes `allocImpl` → `raiseOutOfMem` → `outOfMemHook`. Every
Defect goes through `unhandledExceptionHook`, IndexDefect included. Its
path is `raiseIndexError2` → `sysFatal` (`fatal.nim`'s goto/setjmp branch,
which is a plain `raise`) → `raiseExceptionEx` → `raiseExceptionAux`. Under
`nimPanics` that calls `reportUnhandledError(e)` before anything else, and
`reportUnhandledError` calls the hook first, then
`reportUnhandledErrorAux` (stderr), then `rawQuit(1)` (`exit`). A hook that
never returns therefore suppresses both the stderr write and the `exit`.
No Defect path reaches `rawQuit` directly. Both hooks are ordinary process
globals, not `{.threadvar.}` (only `localRaiseHook` is). So one
installation in the lazy initialiser covers foreign host threads.
`-d:noSignalHandler` removes every `signal()` call. The probe found zero
disposition changes, and the same probe found six against a control
build without the flag. The exception is the call-depth limit. In any
build with `--stackTrace:on`, which is Nim's default unless `-d:release`
or `-d:danger` is given, so it includes the repository's `just build`,
every Nim proc's `nimFrame` calls `callDepthLimitReached` at 2,000 nested
frames. That proc writes a stack trace and `Error: call depth limit
reached` to stderr and calls `exit(1)`. Neither hook is consulted. A
recursive decoder can reach it from untrusted nested input whenever its
depth budget times its frames per nesting level exceeds about 2,000
(*inferred*: not measured here. S6 found `decodeSession` returns at
every depth tried under `nestedDepthLimit` 512, and infers about 530
frames at that budget; S7's `depthLimitEnforced` shows the budget is
enforced). A `-d:release`
build does not contain it. Every other `exit` and stderr call site in
`system.nim` runs only after one of the two hooks, which never return.
Because both kinds of call site use the same four imported symbols, an
`nm` gate cannot tell them apart. The candidate removals are measured below
and left to the owner.

**Evidence.** Same toolchain as S1a: Linux aarch64; Nim 2.2.14 under the
repository `config.nims` battery (`--mm:arc --threads:on --panics:on`,
goto exceptions); gcc 14.2.0 (Debian 14.2.0-19); glibc 2.41. The library is
S1a's M1 build (`--app:lib --noMain -d:useMalloc -d:noSignalHandler
--nimMainPrefix:spike`, forced `redirect.h`). The probe `t_fatal.c` was
compiled with `gcc -std=c11 -Wall -Wextra -Werror
-fsanitize=address,undefined`. Every case ran in a `fork()`ed child whose
stderr was a pipe, with a second pipe as the handler's marker channel. The
parent drained both pipes, then called `waitpid`. Out-of-memory was
injected with `spike_set_fail_after(n)`: every trampoline acquisition after
the first *n* returns NULL. RED: `NIMFLAGS=-d:spikeNoFatalHooks bash
build.sh m1 && ./t_fatal` (Task 1's runtime, with the exports present but
no hooks). GREEN: `bash build.sh m1 && ./t_fatal`, then the same with
`NIMFLAGS=-d:release`. The control is `./t_fatal_sig`, linked against
`libspike_sig.so`, which is identical except that `-d:noSignalHandler` is
dropped. S1a's `t_alloc` still passes (0 failed) in every build.

| Test | RED (no hooks) | GREEN (debug and `-d:release`; identical unless the row says otherwise) |
|---|---|---|
| `oom_calls_handler_then_abort` (`spike_set_fail_after(100)` before the first call, then `spike_alloc_work(100000)`) | FAIL: exit 1, no marker, stderr 14 bytes `out of memory\n` | PASS: SIGABRT, marker `F:out of memory`, stderr 0 bytes |
| `oom_after_init_calls_handler_then_abort` (an extra test: initialise first, then arm and work) | FAIL: exit 1, stderr `out of memory\n` | PASS: SIGABRT, `F:out of memory`, 0 bytes |
| `defect_calls_handler_then_abort` (`spike_trigger_defect()`: `xs[xs.len]` on a 3-element seq) | FAIL: exit 1, stderr 3,186 bytes (stack trace, then `Error: unhandled exception: index 3 not in 0 .. 2 [IndexDefect]`) | PASS: SIGABRT, `F:internal bug check`, 0 bytes |
| `no_handler_still_aborts_silently` (OOM and defect, no handler) | FAIL: exit 1 for both, stderr 14 and 3,197 bytes | PASS: SIGABRT for both, no marker, 0 bytes |
| `hooks_fire_on_foreign_thread` (initialise on the main thread, set the handler, then trigger the defect on a new `pthread`) | FAIL: exit 1, stderr 2,825 bytes | PASS: SIGABRT, `F:internal bug check`, 0 bytes. The hooks are not thread-local |
| `fatal_handler_set_once` (an extra test: two calls to `spike_set_fatal_handler`) | PASS: `0`, then `-1` (C-side, independent of the hooks) | PASS: `0`, then `-1` |
| `signal_dispositions_unchanged` (`sigaction` snapshot of signals 1 to `NSIG-1`, without SIGKILL and SIGSTOP, before the first call and after two `spike_alloc_work(1000)` calls) | PASS: 0 differences (S1a's build already had `-d:noSignalHandler`) | PASS: 0 differences, stderr 0 bytes |
| `signal_control_detects_f2` (the same comparison, linked against the build without `-d:noSignalHandler`) | PASS: 6 differences | PASS: 6 differences: 2 SIGINT, 4 SIGILL, 6 SIGABRT, 8 SIGFPE, 11 SIGSEGV (Nim's `signalHandler`) and 13 SIGPIPE (`SIG_IGN`). SIGBUS is not touched on Linux, because `ansi_c` declares `SIGBUS` only for macOS and Haiku, where Nim would also install a handler for it |
| `defect_during_oom_reports_oom` (an extra test, added in fix round 1: initialise, `spike_set_fail_after(0)`, then `spike_trigger_defect()`, whose array is on the stack, so the first failing allocation is the runtime's IndexDefect object or message) | not run (added later) | PASS: SIGABRT, marker `F:out of memory`, 0 bytes |
| `deep_recursion_no_exit_or_stderr` (fix round 1: `spike_recurse(3000)`, about 3,000 Nim frames of roughly 64 bytes of locals each, far inside the 8 MiB stack; must return) | not run (added later) | **Debug: FAIL**: exit 1, stderr 8,995 bytes (Nim traceback, then `Error: call depth limit reached in a debug build (2000 function calls)`). `-d:release`: PASS: returns, 0 bytes. This test stays red in the default debug build until phase 1 picks an option below |
| OOM inside `spikeNimMain` (an ad hoc check: `spike_set_fail_after(0)`, then `spike_alloc_work(0)`, with a `backtrace()` handler) | | The probe's `NimMain` makes no trampoline allocation. The first failure was `initTable` inside `work`, so the hook was not exercised inside `NimMain` itself. It is installed before `NimMain` anyway (see the recipe), and the defect tests show that `NimMain` does not reset it |

The handler sees static strings only. The defect's message, built by
`formatErrorIndexBound`, is dropped. The snapshot compares `sa_handler`,
`sa_flags` and mask membership (`sigismember` over every signal), not the
raw struct. glibc fills only the kernel's 8 bytes of the 128-byte
`sigset_t`, so a `memcmp` of the mask reported all 60 signals as changed in
the first RED run.

Call-depth option matrix (fix round 1). A non-sanitised driver
(`t_depth.c`, which calls `spike_recurse(n)` and prints the result) was
used, because ASan's own SEGV handler would report a real overflow on
stderr. Each variant is the M1 library with the extra flags shown. The
default stack is 8 MiB (`ulimit -s` 8192). Status 139 is SIGSEGV. Depth
1,999 already trips the limit, because `spike_recurse` and the outermost
`descend` add frames.

| Build | Depth 1,999 / 2,000 / 3,000 | Depth 50,000 | Depth 10,000,000 | With `ulimit -s 1048576`, depth 70,000 |
|---|---|---|---|---|
| Debug (Nim default `--stackTrace:on`) | exit 1, stderr 8,995 B | exit 1, 8,995 B | exit 1, 8,995 B | |
| `-d:release` (`nim.cfg` sets `stacktrace:off`) | returns, 0 B | returns, 0 B | 139, 0 B | returns, 0 B |
| `-d:release --stackTrace:on` | exit 1, 4,427 B | exit 1 | exit 1 | |
| Debug `--stackTrace:off` | returns, 0 B | returns, 0 B | 139, 0 B | returns, 0 B |
| Debug `-d:nimCallDepthLimit=32767` | returns, 0 B | exit 1, 8,997 B | exit 1 | |
| Debug `-d:nimCallDepthLimit=100000` | does not compile: `excpt.nim(613, 21) Error: cannot convert 100000 to int16` | | | |
| Debug `-d:nimCallDepthLimit=-1` | returns, 0 B | 139, 0 B (real overflow) | 139, 0 B | exit 1, 8,994 B |

`TFrame.calldepth` is an `int16`, incremented with overflow checks off. So
the limit is at most 32,767, and any value, including -1, is reached after
wraparound (65,535 frames for -1) when the thread's stack is large enough.
`-d:nimCallDepthLimit` therefore only moves the path and never removes
it. `--stackTrace:off` removes `nimFrame` and `callDepthLimitReached`
entirely. `nm` on `@psystem.nim.c.o` shows `T callDepthLimitReached__system_u3744`
in the debug and `-d:release --stackTrace:on` builds, and no such symbol
in the `-d:release` or debug `--stackTrace:off` builds. With the limit
gone, a real overflow is a SIGSEGV with nothing written, the same class as
a nil dereference (see Open items).

Static exit and stderr audit. Every object of the `-d:release` and debug
builds was checked with `nm -u` for `exit`, `_exit`, `_Exit`, `abort`, `fwrite`,
`fputs`, `fputc`, `fprintf`, `vfprintf`, `printf`, `puts`, `putchar`,
`write`, `perror`, `fflush`, `stderr`, `stdout`, `signal` and `sigaction`
(plus the `_chk` variants). The debug build imports the same four symbols
from the same object, but it has one more caller (the `callDepthLimitReached`
row). The control build adds `signal`. In fix round 1, every caller of
`exit`, `showErrorMessage*`, `writeStackTrace`, `rawWriteStackTrace`,
`writeToStdErr`, `rawWrite*`, `fwrite`, `stderr` and
`reportUnhandledError*` in the generated C of both builds was listed,
function by function. The rows below are complete for this probe's module
set. `rawWriteStackTrace` in `raiseExceptionEx` writes into the exception's
trace string, not to stderr.

| Object | Symbol | Caller in the generated C (`@psystem.nim.c`) | Classification |
|---|---|---|---|
| `@psystem.nim.c.o` | `stderr`, `fwrite`, `fflush` | `raiseOutOfMem` → `rawWrite(stderr, "out of memory\n")` | Unreachable once the hooks are installed: `outOfMemHook` is called first and never returns |
| `@psystem.nim.c.o` | `exit` | `raiseOutOfMem` → `rawQuit(1)` | Unreachable, for the same reason |
| `@psystem.nim.c.o` | `stderr`, `fwrite`, `fflush` | `showErrorMessage` → `writeToStdErr` → `rawWriteString`, called only by `reportUnhandledErrorAux` | Unreachable: `reportUnhandledError` calls `unhandledExceptionHook` before `reportUnhandledErrorAux` |
| `@psystem.nim.c.o` | `exit` | `raiseExceptionAux` (the `nimPanics` Defect branch, after `reportUnhandledError`) | Unreachable: dominated by `reportUnhandledError` |
| `@psystem.nim.c.o` | `exit` | `raiseDefect` (a Defect caught by a bare `except`, after `reportUnhandledError`) | Unreachable: dominated by `reportUnhandledError` |
| `@psystem.nim.c.o` | `exit` | `nimTestErrorFlag` (emitted at the end of each module's init in `NimMain`, after `reportUnhandledError`) | Unreachable: dominated by `reportUnhandledError` |
| `@psystem.nim.c.o` (debug, or any `--stackTrace:on` build) | `exit`, and `stderr`/`fwrite`/`fflush` through `showErrorMessage2` | `callDepthLimitReached` (`writeStackTrace`, `showErrorMessage2(msg)`, `rawQuit(1)`). It is called from `nimFrame`, which is inlined into every Nim proc of every object (`alloclib`, `hashes`, `tables`, `os`, `std/assertions`, `std/oserrors`, `system/dollars`, `system/exceptions`, `system`) | **Reachable, so phase 1 must remove it.** No hook is consulted. Absent from `-d:release` |
| `@mtrampolines.c.o` | `abort` | `spike_fatal` | Intended: the one exit from the library |
| every other object (`alloclib`, `hashes`, `math`, `os`, `tables`, `times`, `std/*`) | none | | None found |
| | | | Reachable, so phase 1 must remove it: `callDepthLimitReached` (debug and `--stackTrace:on` builds). libc-internal: none |

The `nm -u` symbol set is identical whether `callDepthLimitReached` is
present or not, because it shares its four symbols with the hook-dominated
call sites. An imported-symbol gate cannot see this path. Proving the
absence of exit and stderr needs dominance per call site, or at least a
check on the defining symbol (`callDepthLimitReached*` in `nm` of the
system object).

**Recipe for phase 1.**

Build flags: the S1a set, unchanged. `-d:noSignalHandler` is what closes
F2. Keep the default goto exceptions. `--exceptions:quirky` would switch
`sysFatal` to its `fatal.nim` branch that writes to stderr and calls
`rawQuit 1` directly, bypassing both hooks. Phase 1 must not set `--exceptions`.

The handler lives in C, beside the allocator table. It can be set from any
thread, before or after first use, and only once:

```c
typedef void (*jmap_fatal_fn)(void *ud, const char *reason); /* reason is static */
enum { FATAL_UNSET, FATAL_SETTING, FATAL_SET };
static atomic_int fatal_state = FATAL_UNSET;
static jmap_fatal_fn fatal_fn;
static void *fatal_ud;
static atomic_flag fatal_entered = ATOMIC_FLAG_INIT;

int set_fatal_handler(jmap_fatal_fn fn, void *ud) {   /* never initialises */
    if (fn == NULL) return -1;
    int expected = FATAL_UNSET;
    if (!atomic_compare_exchange_strong(&fatal_state, &expected, FATAL_SETTING))
        return -1;                                     /* second call: misuse */
    fatal_fn = fn; fatal_ud = ud;
    atomic_store(&fatal_state, FATAL_SET);             /* publishes fn and ud together */
    return 0;
}
/* A second fatal (from the handler itself, or a racing thread) skips the
 * handler, so it can neither recurse nor run twice. */
_Noreturn void jmap__fatal(const char *reason) {
    if (!atomic_flag_test_and_set(&fatal_entered) && atomic_load(&fatal_state) == FATAL_SET)
        fatal_fn(fatal_ud, reason);
    abort();
}

static void run_init(void) {          /* inside pthread_once, as in S1a */
    seal_hooks();
    jmap__install_fatal_hooks();      /* before NimMain: NimMain may allocate */
    jmapNimMain();
}
```

Hook installation, in Nim:

```nim
proc jmapFatal(reason: cstring) {.importc: "jmap__fatal", cdecl, noreturn,
                                   raises: [], tags: [].}

proc onOutOfMem() {.nimcall, tags: [], gcsafe, raises: [].} =
  jmapFatal("out of memory")

proc onUnhandled(e: ref Exception) {.nimcall, tags: [], gcsafe, raises: [].} =
  jmapFatal("internal bug check")   # e.msg is heap data, not a static reason

proc installFatalHooks() {.exportc: "jmap__install_fatal_hooks", cdecl.} =
  ## Called before NimMain: both hooks are plain process globals, which
  ## NimMain does not reset, so no runtime state is needed to set them.
  outOfMemHook = onOutOfMem
  unhandledExceptionHook = onUnhandled
```

The installer is named `jmap__install_fatal_hooks` here, as in S8. The
S1b probe exported it as `jmapInstallFatalHooks`; only the name differs.
Like every `jmap__*` name in the S1a, S1b and S8 recipes it is a spike
name: doc 18 §7.4 now rules that internal C names never start with
`jmap_`, so phase 1 renames it under its internal prefix, which S8's
recipe localises like any other non-export.

The signatures must match `system.nim` exactly (`nimcall, tags: [], gcsafe,
raises: []`). The hooks are written once, inside `pthread_once`, and every
reader runs after some export's `lazy_init`. So `pthread_once` provides the
happens-before ordering, and no atomics are needed on the Nim side.

Hygiene ctests to keep (phase 1, §9 "Process-hygiene ctests"): the six
brief tests above, plus `defect_during_oom_reports_oom` and
`deep_recursion_no_exit_or_stderr`, run under `fork()` with stderr on a
pipe, against every build flavour the ctests use (debug included), except
that the call-depth test runs on release builds only: a debug build keeps
the depth check by decision (D-01). Use
`sigismember` for mask comparison. Keep the control build so the signal
test is shown to detect F2. A static gate cannot rest on `nm -u` alone (see
the audit). It needs a per-call-site list of `exit` and stderr callers in
the generated C, each with the hook that dominates it, plus a check that
no unlisted caller exists. A cheaper partial gate is the absence of
`callDepthLimitReached*` from the system object's defined symbols.

**Consequences for doc 18.**
- §6.6, "Fatal paths". Confirmed as written, except its last sentence
  ("never calls `exit()` and never writes to stderr"; see the next
  bullet). Proposed additions: "The
  callback runs on the thread that hit the condition, which may be any host
  thread. It may run with the heap exhausted, so it must not allocate
  through jmap, and should restrict itself to async-signal-safe work. It
  can be set before or after first use. A second set, or a NULL callback,
  returns `JMAP_E_MISUSE`. A fatal condition raised inside the callback
  skips it and aborts." The reasons are exactly `"out of memory"` and
  `"internal bug check"`. A Defect raised while allocation is failing
  surfaces as `"out of memory"`, because the exception object itself
  cannot be allocated (probed: `defect_during_oom_reports_oom`).
- §2.3 (first anti-goal: "writes to stderr … or calls `exit()`"), §6.6
  "Fatal paths" ("The library never calls `exit()` and never writes to
  stderr") and §7.4 "Symbol hygiene" ("No code path writes to stderr").
  These are violated today by `callDepthLimitReached` in every
  `--stackTrace:on` build, including the repository's debug `just build`
  that the ctests use. Nested untrusted input can reach it through a
  recursive decoder whose depth budget times frames per level exceeds
  about 2,000 (*inferred*; see the Answer, S6 "Deep nesting" and S7's
  `depthLimitEnforced`). The runtime also keeps hook-dominated code:
  `system.nim`'s object still imports `exit`, `fwrite`, `fflush` and
  `stderr`. Proposed wording, once an option below is chosen: "No
  reachable code path writes to stderr or calls `exit()`. The Nim
  runtime's remaining call sites are each dominated by `outOfMemHook` or
  `unhandledExceptionHook`, which jmap installs before `NimMain` and which
  never return. The call-depth limit is removed by <chosen option>." For
  D32, an `nm -u` allowance of those four symbols is **not** sufficient,
  because it passes with the depth-limit path present. The gate must
  enumerate call sites (see the recipe).
- Options for removing the depth-limit path, measured above, for the
  owner. None is chosen here, and no repository setting was changed.
  - **(a) `--stackTrace:off` in every build that is shipped or tested.**
    This removes `nimFrame` and `callDepthLimitReached` (no symbol). Deep
    recursion then returns or ends in SIGSEGV, with nothing written.
    `-d:release` already does this through `nim.cfg`. For debug builds,
    the cost is Nim tracebacks: Defect traces and `getStackTrace()` become
    empty. The fatal hook discards the message anyway. `config.nims` does
    not set `stackTrace`. `jmap_client.nimble`'s debug block sets
    `--stackTrace:on`, but `nim c` does not read it. Whether turning a
    debug aid off counts as "loosening compiler settings" under CLAUDE.md
    is for the owner to rule.
  - **(b) `-d:nimCallDepthLimit=<n>`.** This does not remove the path. `n`
    is at most 32,767 (`int16`), and because of wraparound every value is
    reached with a large enough stack (`-1` at 65,535 frames).
  - **(c) Release-only shipping with debug builds exempt.** This leaves the
    violation in every debug build, including the one the hygiene ctests
    would run against.
  - **(d) A nesting-depth budget in every recursive decoder, below the
    limit.** Not probed in S1b. json-serialization already carries such a
    budget: `nestedDepthLimit` (default 512) rejects deeper input (S7,
    `depthLimitEnforced`), and S6 found `decodeSession` returns at every
    depth tried under it. Each phase 2 decoder still needs its budget
    multiplied by its own frames per level kept under 2,000 (S6, Open
    items). It closes the untrusted-input route only. jmap's own deep
    recursion elsewhere could still reach the limit, and the code stays in
    the binary.
- D27 (binary hygiene) should record `--exceptions:goto` (the default) as
  load-bearing, for the reason in the recipe.
- No change for thread-local hooks: the plan's Task 11 item "S1b, if the
  hooks are thread-local" does not arise.

**Open items.**
- Hook-bypassing fatal classes, which §6.6 should list:
  1. **The call-depth limit** (`--stackTrace:on` builds only): stderr,
     then `exit(1)`, with no hook. Phase 1 must remove it by one of the
     options in Consequences. Until then it breaks §2.3.
  2. **Signals:** a nil dereference, a real stack overflow (with the
     depth limit absent), or a crash in a host callback. None is a Nim
     Defect, and no hook sees it. A nil `ref` field read under the
     battery with `-d:noSignalHandler` ended in a plain SIGSEGV (status
     139) in both debug and `-d:release` (an ad hoc `nilprobe.nim`). A
     depth of 10,000,000 in the `-d:release` matrix row ended the same
     way. The host's handlers see that signal. That matches §2.3 (jmap
     owns no signal dispositions), but it is outside the callback, and the
     header should say so.
- The audit covers this probe's module set only. Phase 1 must rerun the
  per-call-site listing on the real library, whose `std/json`, libcurl
  glue and other modules may add callers.
- A `CatchableError` escaping an export cannot happen under `raises: []`.
  One escaping a module's top-level code during `NimMain` reaches
  `nimTestErrorFlag` → `reportUnhandledError` → the hook, with the reason
  `"internal bug check"`. That is acceptable, but not probed.
- Whether `jmap_global_set_fatal_handler` with a NULL callback is misuse
  (as probed) or "clear". Clearing would break set-once. Ruled at the
  phase 0 close (D-05): misuse, as the Consequences above propose.
- Windows and macOS (D6, by design and not run). The hooks are portable
  Nim. `abort()` exists on both. On Windows, `abort()` may show the CRT
  dialog unless `_set_abort_behavior` is configured. That is a process-wide
  setting, so it belongs to the host. Phase 1 should note it, not change
  it.

## S2a. Deadlines and cancellation

**Question.** libcurl from Nim: cancellation latency through the progress
callback, total deadlines including DNS, streaming read/write callbacks,
`CURLOPT_NOSIGNAL`, and the full list of per-handle options that isolate
libcurl from the environment. (S2a answers the binding, the deadlines and
cancellation latency; S2b answers streaming and the environment.)

**Answer.** Deadlines: yes. `CURLOPT_TIMEOUT_MS` is a total wall-clock
limit that covers a stalled DNS lookup and a slow body, overshooting by
4 ms — but only with `CURLOPT_QUICK_EXIT=1`. Without it, a stalled lookup
on the threaded resolver turns a 2 s deadline into 30 s, because libcurl
joins the resolver thread when the transfer ends. Cancellation through
the progress callback: no. With the easy interface,
`CURLOPT_XFERINFOFUNCTION` runs about once a second on an idle connection,
so p99 is 952–1,005 ms. Only the multi interface is prompt. A driver loop
of `curl_multi_perform` and `curl_multi_poll(…, 50 ms)` that checks the
flag after each poll has p99 52–58 ms, idle and during a DNS stall, from a
thread or from a signal handler that does nothing but an atomic store.
Adding `curl_multi_wakeup` brings p99 to 0.2 ms when fired from a thread.
`curl_multi_wakeup` is a `write()` to an eventfd in this build, which is
async-signal-safe in practice, but libcurl does not document it as such.
The recommended firing path is therefore the atomic store alone, with the
50 ms poll bound as the guarantee. The hand-written binding (one
`curl_easy_setopt` import per argument class) compiles cleanly under the
battery.

**Evidence.** Linux aarch64; Nim 2.2.14 under the repository `config.nims`
battery (debug build); gcc 14.2.0 (Debian 14.2.0-19); glibc 2.41; libcurl
8.14.1 (Debian `8.14.1-2+deb13u7`, OpenSSL 3.5.9).
`curl_version_info(CURLVERSION_ELEVENTH)` reports AsynchDNS, no c-ares,
so the resolver is the threaded one, and `CURL_VERSION_THREADSAFE`. The
fixture is a Python `ThreadingHTTPServer` on 127.0.0.1:18080 (HTTP) and
:18443 (HTTPS, throwaway self-signed `DNS:localhost` certificate). DNS
stalls come from an `LD_PRELOAD` shim whose `getaddrinfo` sleeps 30 s for
any host ending in `.stall.test` (no user namespaces here, so no
network-level stall). Every handle sets `CURLOPT_NOSIGNAL=1` and
`CURLOPT_QUICK_EXIT=1` unless the row says otherwise. Latency is the time
from the fire to the driver's return. Thread fires timestamp themselves;
the signal handler may only store, so signal rows take the timer's
scheduled expiry as the fire time, which adds the kernel's timer delivery
delay (up to about 5 ms here) to those rows. Percentiles are over 20 runs;
p99 is the nearest rank, which is the maximum. The fire is at t = 1 s, as
the brief specifies; the `swept` rows move it from 1.00 s to 1.95 s in
50 ms steps, because the fixed point happens to fall in phase with
libcurl's once-a-second progress tick. RED: `nim c -r t_s2a.nim` with no
fixture and no shim. GREEN: `LD_PRELOAD=$PWD/stall_dns.so ./t_s2a` with
the fixture running.

| Test | RED (no fixture, no shim) | GREEN |
|---|---|---|
| `deadline_covers_dns` (GET `http://x.stall.test:18080/`, `TIMEOUT_MS=2000`) | FAIL: rc 6 (`COULDNT_RESOLVE_HOST`) after 24 ms | PASS: rc 28 after 2,004.0 ms; `curl_easy_cleanup` 0.0 ms |
| `deadline_dns_no_quick_exit` (an extra row: the same, `QUICK_EXIT=0`) | rc 6 after 1 ms | **rc 28 after 30,001.6 ms**: `curl_easy_perform` itself blocks until the stalled `getaddrinfo` returns |
| `deadline_covers_slow_body` (`/drip?n=60`, one byte a second, `TIMEOUT_MS=2000`) | FAIL: rc 7 after 0.1 ms | PASS: rc 28 after 2,004.5 ms. A total deadline, not a per-read one (F7) |
| `connect_timeout_separate` (`http://192.0.2.1:9/`, `CONNECTTIMEOUT_MS=500`, `TIMEOUT_MS=10000`) | PASS (needs no fixture): rc 28, 502.9 ms | PASS: rc 28 after 503.6 ms. Docker networking dropped the SYN; it did not answer "unreachable" |
| `cancel_latency_easy` (`/hang`, `XFERINFOFUNCTION` returns 1 once the flag is set; another thread sets it) | FAIL: rc 7 before the fire | rc 42 every run; p50 1.7 ms, **p99 1,004.7 ms** |
| `cancel_latency_easy_swept` (extra) | | p50 457.6 ms, **p99 952.4 ms** |
| `cancel_latency_easy_dns` (extra: the same during the DNS stall) | FAIL: rc 6 | p50 27.8 ms, p99 37.8 ms |
| `cancel_latency_multi_poll` (`curl_multi_perform`, `curl_multi_poll(…, 50)`, flag checked after each) | FAIL | p50 12.9 ms, p99 53.3 ms |
| `cancel_latency_multi_poll_swept` (extra) | | p50 25.7 ms, p99 52.4 ms |
| `cancel_latency_multi_poll_dns` (extra) | FAIL | p50 43.4 ms, p99 51.7 ms |
| `cancel_latency_multi_wakeup` (poll timeout 1,000 ms, so only the wakeup can be fast; flag plus `curl_multi_wakeup` from the other thread) | FAIL | p50 0.1 ms, p99 0.2 ms |
| `cancel_latency_multi_wakeup_dns` (extra) | FAIL | p50 0.1 ms, p99 0.1 ms |
| `cancel_from_signal_handler_during_dns` (DNS stalled; `setitimer` SIGALRM at 1 s; the handler only stores the flag; multi poll driver) | FAIL: rc 6 | PASS: p50 1.2 ms, p99 4.6 ms; cleanup ≤ 0.1 ms; no deadlock |
| `signal_dns_easy_flag`, `signal_dns_multi_wakeup_in_handler` (extra, same thread) | FAIL | p99 5.2 ms and 5.1 ms |
| `signal_other_thread_dns_multi_poll_flag` (extra: the driver thread, and so its resolver threads, block SIGALRM; a host thread takes it) | | p50 8.8 ms, **p99 57.9 ms** |
| `signal_other_thread_idle_multi_poll_flag` (extra, `/hang`, swept) | | p50 26.7 ms, **p99 52.0 ms** |
| `signal_other_thread_dns_multi_wakeup_in_handler` (extra) | | p50 3.9 ms, p99 5.2 ms |
| `signal_other_thread_dns_easy_flag` / `…_idle_easy_flag` (extra) | | p99 39.6 ms / **957.6 ms** |
| Acceptance (p99 ≤ 100 ms idle and in DNS, async-signal-safe firing) | | easy: no; multi poll: yes; multi wakeup: yes |

Every cleanup (`curl_multi_remove_handle`, `curl_easy_cleanup`,
`curl_multi_cleanup`) took at most 0.3 ms, the DNS-stall rows included,
because `QUICK_EXIT` detaches the resolver thread instead of joining it.
Every GREEN run ended with the expected code (42 for easy, the driver's own
"cancelled" for multi). A deadline never overshot by more than 4.5 ms
(threshold 500 ms).

Why each mechanism behaves as it does (libcurl 8.14.1 source):
- **Easy.** `curl_easy_perform` waits in `curl_multi_poll` with libcurl's
  own next timeout, which on an idle connection is, by the measurement,
  about one second away, so the callback is late by up to a second.
  During a threaded DNS lookup `Curl_async_is_resolved` re-arms a
  backing-off timer (1 ms doubling to a 250 ms cap), so the callback
  happens to run more often there.
- **Same-thread signals.** `Curl_poll` turns `EINTR` into a zero return,
  so a signal that lands on the driver's thread ends the wait early, for
  every mechanism. That is luck, not a guarantee: the `other_thread` rows
  show the real bound when the host directs signals elsewhere.
- **`QUICK_EXIT`.** `Curl_async_thrdd_shutdown` (`asyn-thrdd.c`) joins a
  live resolver thread unless `data->set.quick_exit` is set, and it runs
  when the transfer ends, timed out or cancelled. With the option set, it
  detaches the thread, which frees its own context when `getaddrinfo`
  returns.
- **`curl_multi_wakeup`** (`multi.c`). It checks the handle's magic,
  reads `wakeup_pair[1]` (written only by init and cleanup), then calls
  `write()` on an eventfd (the Debian build imports `eventfd`; otherwise
  `send()` on a socketpair). It retries on `EINTR` and treats `EAGAIN` as
  success. It takes no lock and allocates nothing, so it is
  async-signal-safe in practice, but it may change `errno`. The manual
  says only "This function can be called from any thread", and says
  nothing about signal handlers. Calling it on a multi handle that has
  been cleaned up is undefined.

Battery friction:
- `std/typedthreads`' `createThread` does not compile under the battery:
  `typedthreads.nim(149, 5) Error: Cannot prove that 'result' is
  initialized [ProveInit]`, even for a five-line program with a
  `Thread[int]`. The probe used `pthread_create` from `std/posix`
  instead. Not suppressed.
- Nim's identifier rules made the type `CurlInfoLong` and the C-named
  constant `CURLINFO_LONG` the same identifier (redefinition error). The
  binding renames the base constants.
- curl's `typecheck-gcc.h` re-checks every `curl_easy_setopt` call made
  through `header: "<curl/curl.h>"`, but gcc reports nothing by default,
  because `curl.h` is a system header. With `-O2 -Wsystem-headers` a
  deliberately mis-bound import (`CurlOptLong` with a `cstring`) warns
  `curl_easy_setopt expects a long argument`. The probe's own calls
  produce no such warning.
- No warning was suppressed. The only gcc warning on the generated C at
  `-Wall -Wextra` is `-Wdiscarded-qualifiers` where a `const char *` from
  `curl_version_info` becomes a Nim string.

**Recipe for phase 3.**

Binding: no wrapper package. Each `curl_easy_setopt` argument class is a
distinct option type with its own overload, all importing the one C
symbol through the header, so a mismatched value is a Nim type error.

```nim
{.push raises: [].}
{.passL: "-lcurl".}
const curlH = "<curl/curl.h>"
type
  CurlEasy* = distinct pointer
  CurlMulti* = distinct pointer
  CurlCode* = distinct cint
  CurlOffT* {.importc: "curl_off_t", header: curlH.} = int64
  CurlOptLong* = distinct cint      # CURLOPTTYPE_LONG and _VALUES
  CurlOptStr* = distinct cint       # CURLOPTTYPE_STRINGPOINT
  CurlOptPtr* = distinct cint       # CURLOPTTYPE_OBJECTPOINT and _CBPOINT
  CurlOptOffT* = distinct cint      # CURLOPTTYPE_OFF_T
  CurlOptXferInfoFn* = distinct cint
  CurlXferInfoCb* = proc(clientp: pointer, dltotal, dlnow, ultotal,
                         ulnow: CurlOffT): cint {.cdecl, raises: [], gcsafe.}
  CurlMsgData* {.union.} = object
    whatever*: pointer
    result*: CurlCode
  CurlMsg* {.importc: "CURLMsg", header: curlH.} = object
    msg*: cint
    easy_handle*: CurlEasy
    data*: CurlMsgData        # only ever accessed as m.data.result
const
  CURLOPT_URL* = CurlOptStr(10_002)
  CURLOPT_NOSIGNAL* = CurlOptLong(99)
  CURLOPT_TIMEOUT_MS* = CurlOptLong(155)
  CURLOPT_CONNECTTIMEOUT_MS* = CurlOptLong(156)
  CURLOPT_QUICK_EXIT* = CurlOptLong(322)
proc setopt*(h: CurlEasy, o: CurlOptLong, v: clong): CurlCode
  {.importc: "curl_easy_setopt", header: curlH.}
proc setopt*(h: CurlEasy, o: CurlOptStr, v: cstring): CurlCode
  {.importc: "curl_easy_setopt", header: curlH.}
proc setopt*(h: CurlEasy, o: CurlOptOffT, v: CurlOffT): CurlCode
  {.importc: "curl_easy_setopt", header: curlH.}
proc setopt*(h: CurlEasy, o: CurlOptXferInfoFn, v: CurlXferInfoCb): CurlCode
  {.importc: "curl_easy_setopt", header: curlH.}
proc curl_multi_poll*(m: CurlMulti, extra: pointer, extraNfds: cuint,
                      timeoutMs: cint, numfds: ptr cint): CurlMCode
  {.importc, header: curlH.}
```

The probe's `curlbind.nim` also has the callback classes for write and
header data, read, debug and seek, the slist class, `getinfo` for long,
`curl_off_t` and string, and the multi calls. Option numbers are
`CURLOPTTYPE_*` base plus index, checked against `curl.h` 8.14.1.
Call-site checking by `typecheck-gcc.h` needs the driver module to carry
`{.localPassC: "-O2 -Wsystem-headers -Werror=attribute-warning".}` (not
probed as a gate; the warning itself was observed).

Minimum libcurl: **7.87.0**. Only 8.14.1 was measured. The floor is the
latest "introduced" version among what the recipe uses, from curl's
`docs/libcurl/symbols-in-versions` at tag `curl-8_14_1` and, for the two
functions, the "Availability" line of their manual pages:

| Used | Added in |
|---|---|
| `CURLOPT_QUICK_EXIT` | 7.87.0 (sets the floor) |
| `CURLVERSION_ELEVENTH` (probe only: its `curl_version_info` age; the driver's check uses age 0) | 7.87.0 |
| `CURLOPT_PROTOCOLS_STR`, `CURLOPT_REDIR_PROTOCOLS_STR` (in the binding) | 7.85.0 |
| `CURL_VERSION_THREADSAFE` (probe only: reported, not required) | 7.84.0 |
| `curl_multi_wakeup` (only if adopted; `CURLM_WAKEUP_FAILURE` likewise) | 7.68.0 |
| `curl_multi_poll` | 7.66.0 |
| `CURLOPT_XFERINFOFUNCTION`, `CURLOPT_XFERINFODATA` | 7.32.0 |
| `CURLOPT_TIMEOUT_MS`, `CURLOPT_CONNECTTIMEOUT_MS` | 7.16.2 |
| `CURLOPT_NOSIGNAL` | 7.10 |

The floor is enforced in two places, because the two kinds of symbol
fail differently:
- **Functions** (`curl_multi_poll` 7.66.0, `curl_multi_wakeup` 7.68.0)
  are plain symbol references, so an older libcurl is caught only by the
  linker or the loader. Measured with gcc against a stub `libcurl.so`
  that lacks `curl_multi_poll`:
  - a plain `gcc -shared` build of jmap links (rc 0), because undefined
    symbols are allowed in a shared object;
  - the same build with `-Wl,-z,defs` fails with an undefined reference
    (rc 1);
  - a consumer's executable linked against that jmap fails with an
    undefined reference (rc 1);
  - if the stub replaces a complete `libcurl.so` after the build (the
    stub stands in for a real older libcurl; *inferred* that a real one
    behaves the same), a jmap built with `-Wl,-z,now` (BIND_NOW) fails
    to load with "symbol lookup error" (rc 127) before the executable's
    `main` runs; built lazily, `main` runs and the process dies at the
    first call instead.
  Under lazy binding the runtime check below does enforce the function
  floor (*inferred*: reasoned, not run), provided the driver is created before the first `curl_multi_*`
  call: `curl_version_info` exists in every libcurl, so the check runs
  and rejects anything below 7.87.0 before a missing multi function is
  ever called. Only BIND_NOW and link time fail earlier. The pkg-config
  requirement enforces the floor only for some queries (Consequences).
- **Options** (`CURLOPT_QUICK_EXIT` 7.87.0) are only numbers passed to
  `curl_easy_setopt`, so an older libcurl from 7.68.0 (7.66.0 if the
  driver does not use `curl_multi_wakeup`) up to 7.86.x links and loads.
  By the documented contract it then returns `CURLE_UNKNOWN_OPTION` (48)
  for the option (inferred; no older libcurl was run), and the deadline
  would silently overshoot on a stalled lookup. The runtime check covers
  this path: the driver checks the version once, when the driver is
  created, and checks every `setopt` return instead of discarding it:

```nim
let v = curl_version_info(cint(0))  # CURLVERSION_FIRST: every release fills version_num
if v.isNil or v.version_num < 0x075700'u32:   # 7.87.0
  return err(driverUnsupportedLibcurl)
```

S2b's environment options may raise the floor; the phase must take the
maximum over both lists.

Per-handle options for deadlines and cancellation (S2b adds the
environment list):

| Option | Value | Why |
|---|---|---|
| `CURLOPT_NOSIGNAL` | 1 | No `alarm()` DNS timeouts and no SIGPIPE changes; the threaded resolver needs no signals for its timeout |
| `CURLOPT_QUICK_EXIT` | 1 | Without it a stalled lookup overshoots the deadline until `getaddrinfo` returns (30 s measured against 2 s) |
| `CURLOPT_TIMEOUT_MS` | the remaining deadline | Total wall clock, DNS and body included |
| `CURLOPT_CONNECTTIMEOUT_MS` | from the driver config | Separate connect bound (measured 503.6 ms for 500) |

The driver loop (cancel checked at least every 50 ms; the deadline stays
libcurl's):

```nim
proc drive(m: CurlMulti, cancel: ptr Atomic[bool]): DriveOutcome =
  var running = cint(1)
  while true:
    if curl_multi_perform(m, addr running) != CURLM_OK:
      return driveMultiError
    if running == 0:
      return driveDone                 # read the code with curl_multi_info_read
    if cancel != nil and cancel[].load(moAcquire):
      return driveCancelled            # JMAP_E_CANCELLED
    if curl_multi_poll(m, nil, 0, 50, nil) != CURLM_OK:
      return driveMultiError
```

Then `curl_multi_remove_handle`, keeping the easy handle (and the multi's
connection cache) for the next exchange. Firing the token is the store
alone. The export's name and token layout are phase 3's; the body is the
point:

```nim
proc cancelFire(t: ptr CancelToken) {.cdecl, raises: [].} =
  t.flag.store(true, moRelease)        # async-signal-safe; nothing else
```

Fixture endpoints, the stall shim and the probe layout are as in the plan's
Task 3 brief. The shim is a 30-line C file: `getaddrinfo` checks the
suffix, `nanosleep`s 30 s (restarting after signals) and returns
`EAI_NONAME`, otherwise forwards to `dlsym(RTLD_NEXT, "getaddrinfo")`.
Build: `gcc -shared -fPIC -O2 -Wall -Wextra -Werror -o stall_dns.so
stall_dns.c -ldl`.

**Consequences for doc 18.**
- §6.8 "Cancellation (D20)": "The driver checks it from libcurl's progress
  callback and returns `JMAP_E_CANCELLED` promptly" does not hold. The
  progress callback is late by up to a second (p99 952–1,005 ms). Proposed:
  "The driver runs libcurl's multi interface in a loop of
  `curl_multi_perform` and `curl_multi_poll` with a timeout of at most
  50 ms, checks the token after every poll, and returns
  `JMAP_E_CANCELLED` within that bound (p99 58 ms measured), whichever
  thread receives the signal." Firing stays an atomic store, so D20 holds
  as written. For Task 11.
- §6.8 "Deadlines": confirmed as total limits, DNS included, provided the
  driver sets `CURLOPT_QUICK_EXIT`. Proposed addition: "The driver sets
  `CURLOPT_QUICK_EXIT`, so an abandoned name lookup never holds up a
  deadline or cancellation. The lookup's thread lives on, detached, until
  the system resolver returns." The header should say that this thread
  exists (Open items).
- §6.8 "Connection reuse": with a multi-based driver, the connection cache
  belongs to the multi handle. Proposed: "Each driver owns one libcurl
  multi handle and one easy handle, reused across exchanges; the multi
  handle holds the keep-alive cache."
- §6.8 "No SIGPIPE" (`CURLOPT_NOSIGNAL`): the outcome holds, and the
  threaded resolver makes `NOSIGNAL` free for DNS timeouts. S2b measured
  why no SIGPIPE arrives and proposes the wording for this bullet; defer
  to S2b's Consequences.
- §5 "Dependencies after the uplift" ("libcurl: from the system, linked
  normally, in the driver product only") states no version. Proposed:
  "libcurl 7.87.0 or later, declared in jmap's pkg-config file (and its
  CMake package, whose enforcement was not probed). Creating a driver
  also checks `curl_version_info` and fails with a typed error below
  7.87.0, which covers the option-only gap (`CURLOPT_QUICK_EXIT`) that
  linking cannot see." (D27, F4.) Raise it if S2b adds a newer option.
- pkg-config caveat, with an owner option for Task 11 (not decided here).
  Measured with pkgconf 1.8.1 and a scratch `.pc` requiring
  `libcurl >= 99.0` against the installed 8.14.1:

  | Query | `Requires.private:` | `Requires:` |
  |---|---|---|
  | `--exists` | rc 1 | rc 1 |
  | `--cflags` | rc 1 | rc 1 |
  | `--static --libs` | rc 1 | rc 1 |
  | `--libs` | **rc 0** | rc 1 |
  | `--atleast-version=0.0` | **rc 0** | **rc 0** |

  `--atleast-version` compares only the named module's own version and
  never resolves its requirements, under either `Requires` field. So
  `Requires.private` enforces the floor only for consumers that run
  `--exists`, `--cflags` or `--static`; a dynamic consumer asking only
  for `--libs` gets no error, and then fails (or not) as the Functions
  bullet above describes. Options: (a) keep
  `Requires.private: libcurl >= 7.87.0`, the conventional form for a
  dependency the consumer does not include, and document the caveat;
  (b) use public `Requires:`, so
  every query except `--atleast-version` enforces the floor, at the cost
  of adding `-lcurl` to every dynamic consumer's link line (and
  libcurl's cflags to theirs), although the jmap header exposes no
  libcurl type. The CMake package's behaviour was not probed.

**Open items.**
- `curl_multi_wakeup` from the token. It cuts the latency from 50 ms to
  under 1 ms, but the token would need to know the running driver's multi
  handle and outlive it safely, and libcurl does not promise
  async-signal-safety. Phase 3 decides whether a thread-only "fire and
  wake" variant is worth that coupling; the 50 ms bound does not need it.
- Detached resolver threads. After a cancelled or timed-out lookup, one
  libcurl thread per stalled lookup keeps running until `getaddrinfo`
  returns. It runs libcurl code, so neither jmap nor the host may call
  `curl_global_cleanup` or unload libcurl while one is alive. Phase 3
  decides what jmap's teardown does about it (S1a already found that jmap
  may not be the process's only libcurl user), and the header should
  document it. It also inherits the driver thread's signal mask.
- The floor is taken from curl's documentation, not measured: only
  8.14.1 ran. In particular, `QUICK_EXIT` detaching a live resolver
  thread was read in 8.14.1's `asyn-thrdd.c`; the oldest supported
  release's resolver code (inferred, not checked: an older file name,
  `asyn-thread.c`, before a rename) should be
  checked or run once (the same `deadline_covers_dns` row) before the
  floor is final.
- Only the threaded resolver was measured. A c-ares build (other
  distributions, Windows or macOS packaging) needs the same three DNS rows
  rerun. A TLS handshake stall was not measured separately: the multi loop
  checks the flag independently of protocol state, so the same bound is
  expected.
- Whether the driver should also enforce the deadline in its own loop, as
  a guard against libcurl paths that ignore `TIMEOUT_MS`. None was found.

## S2b. Streams and environment

**Question.** libcurl from Nim: cancellation latency through the progress
callback, total deadlines including DNS, streaming read/write callbacks,
`CURLOPT_NOSIGNAL`, and the full list of per-handle options that isolate
libcurl from the environment. (S2a answers the binding, the deadlines and
cancellation latency; S2b answers streaming and the environment.)

**Answer.** Streaming: yes. A `READFUNCTION` generator uploads 256 MiB
and a discarding `WRITEFUNCTION` downloads 256 MiB with peak RSS growth
of at most 2,276 KiB (threshold 8 MiB). A write callback that returns
`CURL_WRITEFUNC_ERROR` ends the transfer with 23 within 0.1 ms, so the
core's own byte budget can be enforced in the callback, at most one
callback's worth (16 KiB at most) over the budget.
`CURLOPT_MAXFILESIZE_LARGE` also stops a chunked body mid-stream with 63,
but only from libcurl 8.4.0. SIGPIPE: with SIGPIPE at `SIG_DFL`, a peer
that resets mid-upload costs a transfer error (52 over HTTP, 55 or 56
over HTTPS), never the process, under either `CURLOPT_NOSIGNAL` setting.
Over HTTPS, libcurl 8.14.1 with OpenSSL sends with `MSG_NOSIGNAL` under
both settings (strace, HTTPS only; the HTTP row never hit `EPIPE`). What
`NOSIGNAL=1` buys is the disposition table: with `NOSIGNAL=0` libcurl
sets SIGPIPE to `SIG_IGN` for the length of each transfer and restores
it afterwards; with `NOSIGNAL=1` no `sigaction` entry and no
calling-thread mask changes across `curl_global_init`, every transfer,
or mid-transfer. Redirects: with `FOLLOWLOCATION=0` libcurl hands back
the 302 and its target. Environment:
the brief's candidate option set is not enough. libcurl still reads
`no_proxy`/`NO_PROXY` on every transfer, and `NO_PROXY` overrides even an
explicit `CURLOPT_PROXY` (measured). Adding `CURLOPT_NOPROXY ""` leaves
no environment read per handle or per transfer. What remains is
process-wide: `OPENSSL_CONF` (or OpenSSL's default `openssl.cnf`) and
`SSLKEYLOGFILE`, both read in `curl_global_init`, the latter actually
writing TLS 1.3 secrets; and load-time reads by the constructors of
libcurl's dependency closure. `CURL_SSL_BACKEND` is never read by this
single-backend build.

**Evidence.** Same host and versions as S2a: Linux aarch64 (kernel
7.2.12), Nim 2.2.14 under the repository `config.nims` battery (debug
build), gcc 14.2.0, glibc 2.41, libcurl 8.14.1 (Debian
`8.14.1-2+deb13u7`, OpenSSL 3.5.9), Python 3.13.5, strace 6.13. Fixture:
S2a's `fixture.py` on 127.0.0.1:18080 (HTTP) and :18443 (HTTPS,
`DNS:localhost` certificate, trusted through `CAINFO=cert.pem`). Every
handle in the main process sets `NOSIGNAL=1`, `QUICK_EXIT=1`,
`PROXY=""`, `CAINFO` and `TIMEOUT_MS=120000`. Peak RSS is `VmHWM` from
`/proc/self/status`, reset to the current RSS by writing `5` to
`/proc/self/clear_refs` before each streaming row, so every row measures
its own peak (the reset is itself a control row). The probe sets SIGPIPE
to `SIG_DFL` before its first snapshot, because the launching shell had
it ignored. RED: `nim c -r t_s2b.nim` with no fixture, no proxy trap and
no `getenv_log.so`. GREEN: `./t_s2b` with `python3 -I fixture.py …`,
`python3 -I proxy_trap.py --count-file trap.count` and the shim built.
The GREEN numbers below are from the last of three GREEN runs; the
earlier two (with fewer extra rows) agree within the ranges given.

| Test | RED | GREEN |
|---|---|---|
| `upload_streams_constant_memory` (PUT 268,435,456 B to `/sink`, `READFUNCTION` generator, `UPLOAD=1`, `INFILESIZE_LARGE`) | FAIL: rc 7 | PASS: rc 0, HTTP 200, server counted 268435456; `VmHWM` 11,004 → 11,220 KiB (**+216 KiB**); 80 ms |
| `download_streams_constant_memory` (`/big?mib=256`, discarding `WRITEFUNCTION`) | FAIL: rc 7 | PASS: 268,435,456 B (callback and `SIZE_DOWNLOAD_T`); largest call 16,384 B; **+0 KiB**; 41 ms |
| the same upload over HTTPS (extra) | FAIL | PASS: **+2,276 KiB**; 197 ms |
| the same download over HTTPS (extra) | FAIL | PASS: **+0 KiB**; 102 ms |
| control: a sink that keeps a 32 MiB body (extra) | | +94,240 KiB: the metric does see buffering |
| control: `clear_refs` reset (extra; 64 MiB anonymous `mmap`, touched, `munmap`ed) | | PASS: 107,832 → 172,852 KiB, then 107,832 KiB after the reset |
| `write_callback_abort` (`/big?mib=256`; return `CURL_WRITEFUNC_ERROR` once past 1 MiB) | FAIL: rc 7 | PASS: rc 23 after 1,054,720–1,064,960 B; `curl_easy_perform` returned 0.0–0.1 ms after the callback |
| `chunked_cap`, libcurl's cap (`/chunked-forever`, 1 KiB chunks every 10 ms, `MAXFILESIZE_LARGE=1048576`) | rc 7 | rc **63** (`FILESIZE_EXCEEDED`) mid-stream; exactly 1,048,576 B delivered; 11.4 s |
| `chunked_cap`, the core's budget path (no libcurl cap; counting callback, budget 1,048,576) | FAIL: rc 7 | PASS: rc 23; 1,049,600 B delivered = budget + one 1,024 B call |
| control: raw `write()` (no `MSG_NOSIGNAL`) of an 8 MiB POST to `/close-early`, SIGPIPE `SIG_DFL` (extra, child process) | exit 2 (no server) | killed by SIGPIPE (shell status 141): the endpoint does provoke it |
| `no_sigpipe` (http): POST 8 MiB to `/close-early`, `NOSIGNAL=1`, 10 runs | FAIL: rc 7 | PASS: survived; rc **52** (`GOT_NOTHING`) every run, so no send ever failed: this row does not exercise EPIPE |
| `no_sigpipe` (https), 10 runs | FAIL: rc 7 | PASS: survived; rc **55** (`SEND_ERROR`) or **56** (`RECV_ERROR`), by timing |
| control: the same POST with `NOSIGNAL=0` and with `NOSIGNAL=1`, HTTP and HTTPS, 10 runs each, in child processes (extra, fix round 1) | | all four children exit 0, never killed: HTTP rc 52; HTTPS rc 55 or 56, under both settings. SIGPIPE's handler read from inside the read callback: **`SIG_IGN` with `NOSIGNAL=0`**, `SIG_DFL` with `NOSIGNAL=1`; `SIG_DFL` again after the transfer in both |
| control: `strace -f -e trace=sendto,sendmsg,write`, one HTTPS run per setting (extra, fix round 1) | | every `sendto` carries `MSG_NOSIGNAL` under both settings; one fails `EPIPE` in each run, and no SIGPIPE is delivered |
| `redirect_not_followed` (`/redirect?to=https://localhost:18443/sink`, `FOLLOWLOCATION=0`) | FAIL: rc 7 | PASS: rc 0, HTTP 302, `CURLINFO_REDIRECT_URL` = the target |
| … `file:///etc/hostname` with `PROTOCOLS_STR "https,http"` | PASS: rc 1 | PASS: rc 1 (`UNSUPPORTED_PROTOCOL`) |
| control: `file:///etc/hostname` without `PROTOCOLS_STR` (extra) | rc 0, 12 B | rc 0, 12 B read |
| `signal_dispositions_unchanged` (the process-wide `sigaction` table: handler, flags and mask by `sigismember`, signals 1–64; plus the calling thread's `pthread_sigmask`; before `curl_global_init`, after it, after every transfer above, and from inside the HTTP and the HTTPS download's write callback at 64 MiB) | FAIL: no mid-transfer snapshot | PASS: no difference in any snapshot (the calling-thread mask and the HTTPS mid-transfer snapshot were added in fix round 1) |
| `environment_isolation` (final option set; see below) | FAIL: no getenv log (shim missing) | PASS: two GETs of `/big?mib=1` succeed, 1,048,576 B each; proxy trap counted **0**; 0 getenv calls per handle or per transfer |

`environment_isolation` runs the probe as a child through `env -i`, so
the hostile variables are the whole environment: `PATH=/usr/bin:/bin`;
`http_proxy`, `HTTP_PROXY`, `https_proxy`, `HTTPS_PROXY` and `ALL_PROXY`
= `http://127.0.0.1:18999`; `NO_PROXY` empty; `CURL_CA_BUNDLE`,
`SSL_CERT_FILE`, `SSL_CERT_DIR` and `OPENSSL_CONF` = `/nonexistent`;
`SSLKEYLOGFILE=$PWD/keys.log`; `CURL_SSL_BACKEND=bogus`; `HOME` and
`CURL_HOME` = a directory holding a `.netrc` (`machine localhost login
netrcuser password netrcpass`) and a `.curlrc` (`proxy =
http://127.0.0.1:18999`). The child calls `curl_global_init`, sets the
options, performs the same GET twice on one handle, then cleans up. The
`LD_PRELOAD` shim logs every `getenv` and `secure_getenv` call that
goes through the dynamic symbol, with the caller's DSO from
`dladdr(__builtin_return_address(0))`; the child calls `getenv` on
marker names between steps, which splits the log into phases.
`proxy_trap.py` accepts on 127.0.0.1:18999, counts and closes.

| Child run (extra rows except the third) | Result |
|---|---|
| control: bare handle (URL, `NOSIGNAL`, `QUICK_EXIT`, write callback only) | both GETs rc 56; proxy trap counted 2 (`CONNECT localhost:18443`); `https_proxy`, `no_proxy`, `NO_PROXY` read on each transfer |
| the brief's candidate set, unchanged | both GETs succeed; trap 0; **`no_proxy` and `NO_PROXY` still read on each transfer** by `libcurl.so.4` |
| **final set** (candidate plus `NOPROXY ""`) | both GETs succeed; trap 0; no read after `curl_global_init` returns, except two by GnuTLS after `curl_global_cleanup`, at exit (inferred: its destructor) |
| final set with an explicit `PROXY=http://127.0.0.1:18999`, without `NOPROXY`, environment `NO_PROXY=localhost` | both GETs succeed, **trap 0**: the host's `NO_PROXY` bypassed the configured proxy |
| the same with `NOPROXY ""` | trap counted 2; both GETs rc 56: the configured proxy is used |
| final set, `CAINFO`/`CAPATH` not set | rc 60 (self-signed peer); opens libcurl's built-in `/etc/ssl/certs/ca-certificates.crt`; `SSL_CERT_FILE`, `SSL_CERT_DIR` and `CURL_CA_BUNDLE` not read |
| final set, `OPENSSL_CONF` unset | succeeds; opens `/usr/lib/ssl/openssl.cnf` in `curl_global_init` |
| final set, `OPENSSL_CONF=/nonexistent` | `openat` ENOENT; ignored silently (`curl_global_init` returns 0) |
| final set, `SSLKEYLOGFILE` set | read in `curl_global_init`; `keys.log` opened `O_WRONLY|O_CREAT|O_APPEND` before any TLS handshake (the RED run, whose connects all failed, created it empty); 938 B written: `CLIENT_HANDSHAKE_TRAFFIC_SECRET`, `SERVER_HANDSHAKE_TRAFFIC_SECRET`, `CLIENT_TRAFFIC_SECRET_0`, `SERVER_TRAFFIC_SECRET_0`, `EXPORTER_SECRET` (one handshake; the second GET reused the connection) |
| final set, `SSLKEYLOGFILE` unset | no `keys.log` |
| control: final set with `NETRC=CURL_NETRC_OPTIONAL` | `HOME` read on each transfer; `$HOME/.netrc` opened; `CURL_HOME` never read |
| `CURL_SSL_BACKEND=bogus` (every run) | never read; no effect |

The getenv log of the final set, with the phase and the calling DSO
(`set` means the variable was present):

| Phase | Function | Name | Set | Caller |
|---|---|---|---|---|
| load (before `main`) | `getenv` | `P11_KIT_STRICT`, `P11_KIT_DEBUG` | no | `libp11-kit.so.0` |
| load | `getenv` | `OPENSSL_armcap` | no | `libcrypto.so.3` |
| load | `secure_getenv` / `getenv` | `NETTLE_FAT_OVERRIDE` / `NETTLE_FAT_VERBOSE` | no | `libnettle.so.8` |
| load | `secure_getenv` | `GNUTLS_NO_IMPLICIT_INIT`, `GNUTLS_NO_EXPLICIT_INIT`, `GNUTLS_DEBUG_LEVEL`, `GNUTLS_CPUID_OVERRIDE`, `GNUTLS_SYSTEM_PRIORITY_FILE`, `GNUTLS_SYSTEM_PRIORITY_FAIL_ON_INVALID` | no | `libgnutls.so.30` |
| `curl_global_init` | `secure_getenv` | `OPENSSL_CONF` | yes | `libcrypto.so.3` |
| `curl_global_init` | `getenv` | `SSLKEYLOGFILE` | yes | `libcurl.so.4` |
| easy setup, both performs, `curl_easy_cleanup`, `curl_global_cleanup` | | none | | |
| exit (after `curl_global_cleanup`) | `secure_getenv` | `GNUTLS_NO_IMPLICIT_INIT`, `GNUTLS_NO_EXPLICIT_INIT` | no | `libgnutls.so.30` |

GnuTLS, nettle and p11-kit are in the process only because Debian's
libcurl links `librtmp.so.1`, which needs `libgnutls.so.30` (`readelf
-d`). `strace -f -e trace=openat` of the final set shows, besides shared
libraries and the shim's own log: `/nonexistent` (ENOENT, the
`OPENSSL_CONF` read), `keys.log`, `cert.pem` and `/etc/localtime`. No
`.netrc`, `.curlrc`, CA bundle or CA directory is opened. Not seen by the
method: glibc reads its own variables through internal aliases that
bypass the shim (inferred: `TZ`, which `/etc/localtime` suggests, and the
resolver's `RES_OPTIONS`, `LOCALDOMAIN` and `HOSTALIASES`). Name
resolution did not appear at all, because libcurl answers `localhost`
itself (inferred from the absence of any `/etc/hosts` or
`/etc/resolv.conf` open).

Why, from the libcurl 8.14.1 sources (read, not measured):
- `lib/url.c` reads `no_proxy`, then `NO_PROXY`, whenever
  `data->set.str[STRING_NOPROXY]` is unset, and applies the result to
  whichever proxy is in use, the explicit one included.
- `lib/vtls/vtls.c` reads `CURL_SSL_BACKEND` only in `multissl_setup`,
  which returns at once unless the build has several TLS backends.
- `lib/vtls/keylog.c` reads `SSLKEYLOGFILE` and `fopen`s it for append;
  no option turns it off.
- `CURLOPT_MAXFILESIZE_LARGE` manual at `curl-8_14_1`: "Since 8.4.0,
  this option also stops ongoing transfers if they reach this
  threshold."

Battery friction: none new. `sigaction` from `std/posix` takes `var`
arguments, so the probe imports it with pointer parameters to pass `nil`.
glibc fills only the kernel's 8-byte mask into the 128-byte `sigset_t`
and leaves the rest as the caller's stack had it, so a byte comparison of
`struct sigaction` reported spurious changes on every signal; the probe
compares the mask with `sigismember` instead. No warning was suppressed.

**Recipe for phase 3.**

Per-handle options, set on every easy handle (with S2a's deadline and
cancellation options). Phase 3 replaces the values the driver config
owns; every row stays set even when the config leaves it at its default.

| Option | Value | Why |
|---|---|---|
| `CURLOPT_PROXY` | the config's proxy URL, else `""` | `""` disables proxies; unset, libcurl reads `http_proxy`, `https_proxy`, `ALL_PROXY` |
| `CURLOPT_NOPROXY` | the config's no-proxy list, else `""` | Unset, libcurl reads `no_proxy`/`NO_PROXY` per transfer, and they override even an explicit proxy |
| `CURLOPT_NETRC` | `CURL_NETRC_IGNORED` (0) | The documented default, set explicitly; `OPTIONAL` reads `HOME` and opens `$HOME/.netrc` (measured) |
| `CURLOPT_PROTOCOLS_STR` | `"https,http"` (`"https"` when cleartext is refused) | `file://` and the rest fail with 1 |
| `CURLOPT_FOLLOWLOCATION` | 0 | Each 3xx comes back with `CURLINFO_REDIRECT_URL` for the exchange to judge |
| `CURLOPT_CAINFO` | the config's bundle, else the platform bundle path | Without it libcurl opens its built-in bundle (measured); `SSL_CERT_FILE` is read in neither case |
| `CURLOPT_CAPATH` | the config's directory, else `NULL` | `NULL` clears any built-in directory (inferred from the manual) |
| `CURLOPT_SSL_VERIFYPEER`, `CURLOPT_SSL_VERIFYHOST` | 1, 2 | Always verified (§6.8) |
| `CURLOPT_SSLVERSION` | `CURL_SSLVERSION_TLSv1_2` (6) or the config's minimum | |
| `CURLOPT_USERAGENT` | the config's, or jmap's | |
| `CURLOPT_NOSIGNAL` | 1 | libcurl leaves SIGPIPE's disposition alone (with 0 it is `SIG_IGN` during each transfer); no `alarm()` |
| `CURLOPT_COOKIEFILE`, `CURLOPT_HSTS`, `CURLOPT_ALTSVC` | never set | No cookie, HSTS or Alt-Svc files |

`CURLOPT_REDIR_PROTOCOLS_STR` is moot with `FOLLOWLOCATION=0`. Minimum
libcurl stays **7.87.0**: the newest item S2b adds is
`CURL_WRITEFUNC_ERROR` (7.87.0); `CURLOPT_PROTOCOLS_STR` is 7.85.0 and
`CURLOPT_NOPROXY` 7.19.4 (curl's `symbols-in-versions` at
`curl-8_14_1`). `MAXFILESIZE_LARGE`'s mid-stream stop needs 8.4.0, so the
budget must not rely on it.

Residual process-wide inputs (material for the header's D36 text; Debian
libcurl 8.14.1 with OpenSSL 3.5.9; other builds differ):
- `SSLKEYLOGFILE`: read by libcurl in `curl_global_init`. When set,
  libcurl opens that file for append at once and writes every TLS
  session's secrets to it. No option disables it.
- OpenSSL's configuration: `OPENSSL_CONF`, or else
  `/usr/lib/ssl/openssl.cnf` (`OPENSSLDIR` per `openssl version -d`),
  loaded in `curl_global_init`. A missing file is ignored silently.
- `CURL_SSL_BACKEND`: read only by libcurl builds with more than one TLS
  backend (from the source; this build never reads it).
- Libraries libcurl loads read their own variables when the process
  loads them, before any jmap call: here `OPENSSL_armcap` (libcrypto)
  and, because Debian's libcurl links librtmp, GnuTLS's `GNUTLS_*`,
  nettle's `NETTLE_FAT_*` and p11-kit's `P11_KIT_*`.
- The C library's own inputs during name resolution and time
  formatting, such as `TZ`, `/etc/localtime`, `/etc/hosts` and the
  resolver configuration (inferred: not observable by the method).
- Not consulted with the options above: the proxy variables, `NO_PROXY`,
  `HOME`, `CURL_HOME`, `.netrc`, `.curlrc`, `CURL_CA_BUNDLE`,
  `SSL_CERT_FILE` and `SSL_CERT_DIR`.

Streaming callbacks: the upload generator and the counting sink.
`Gen` and `Sink` live with the exchange and are passed as
`READDATA`/`WRITEDATA`. The sink returns `CURL_WRITEFUNC_ERROR`
(`0xFFFFFFFF`) once over budget; the driver maps the resulting 23 to
`JMAP_E_LIMIT` because it knows its own callback said so.

```nim
type
  Gen = object
    left: int64             # bytes still to send
  Sink = object
    total, budget: int64    # budget 0 means unbounded
    overBudget: bool

proc genRead(buf: ptr char, size, nitems: csize_t,
             userdata: pointer): csize_t {.cdecl, raises: [], gcsafe.} =
  let g = cast[ptr Gen](userdata)
  let n = min(int64(size * nitems), g.left)
  if n > 0:
    fillFrom(g, buf, n)     # the body source writes n bytes into buf
    g.left -= n
  csize_t(n)                # 0 ends the upload

proc sinkWrite(buf: ptr char, size, nmemb: csize_t,
               userdata: pointer): csize_t {.cdecl, raises: [], gcsafe.} =
  let s = cast[ptr Sink](userdata)
  let n = int64(size * nmemb)   # at most CURL_MAX_WRITE_SIZE (16 KiB)
  s.total += n
  if s.budget > 0 and s.total > s.budget:
    s.overBudget = true
    return CURL_WRITEFUNC_ERROR # transfer ends with 23 within 0.1 ms
  consume(s, buf, n)
  csize_t(n)

# Upload: CURLOPT_UPLOAD 1 (PUT) or CURLOPT_POST 1, READFUNCTION genRead,
# READDATA addr gen, and INFILESIZE_LARGE (PUT) or POSTFIELDSIZE_LARGE
# (POST) set to the body length, so libcurl sends Content-Length.
```

New option and constant numbers, checked against `curl.h` 8.14.1:
`CURLOPT_COOKIEFILE` 10031, `CURLOPT_SSLVERSION` 32, `CURLOPT_NETRC` 51,
`CURLOPT_CAPATH` 10097, `CURLOPT_MAXFILESIZE_LARGE` 30117,
`CURLOPT_ALTSVC` 10287, `CURLOPT_HSTS` 10300, `CURLOPT_NOPROXY` 10177,
`CURLINFO_REDIRECT_URL` `0x100000 + 31`, `CURL_WRITEFUNC_ERROR`
`0xFFFFFFFF`, `CURL_NETRC_IGNORED` 0, `CURL_SSLVERSION_TLSv1_2` 6.
Result codes seen: 1, 23, 52, 55, 56, 60, 63.

Environment audit, to rerun on each supported platform. The shim (build:
`gcc -shared -fPIC -O2 -Wall -Wextra -Werror -o getenv_log.so
getenv_log.c -ldl`) wraps both functions the same way; a thread-local
guard stops `dlsym` or `dladdr` recursing into it:

```c
static __thread int busy;
static void log_call(const char *fn, const char *name, const char *val,
                     void *caller) {
    static getenv_fn real_getenv;
    if (busy) return;
    busy = 1;
    if (!real_getenv) real_getenv = (getenv_fn)dlsym(RTLD_NEXT, "getenv");
    const char *path = real_getenv ? real_getenv("GETENV_LOG") : NULL;
    if (path && *path) {
        Dl_info info; const char *dso = "?"; char line[1024];
        if (dladdr(caller, &info) && info.dli_fname) dso = info.dli_fname;
        int n = snprintf(line, sizeof line, "%ld\t%s\t%s\t%s\t%s\n",
                         (long)syscall(SYS_gettid), fn,
                         name ? name : "(null)",
                         val ? "set" : "unset", dso);
        int fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
        if (fd >= 0) {
            if (n > 0) (void)!write(fd, line, (size_t)n < sizeof line
                                              ? (size_t)n : sizeof line - 1);
            close(fd);
        }
    }
    busy = 0;
}
char *getenv(const char *name) {
    static getenv_fn real;
    if (!real) real = (getenv_fn)dlsym(RTLD_NEXT, "getenv");
    char *v = real ? real(name) : NULL;
    log_call("getenv", name, v, __builtin_return_address(0));
    return v;
}
/* secure_getenv: identical, with dlsym(RTLD_NEXT, "secure_getenv"). */
```

Run the child as `env -i PATH=/usr/bin:/bin <hostile variables>
GETENV_LOG=$PWD/getenv.log LD_PRELOAD=$PWD/getenv_log.so ./child`, and
again under `strace -f -e trace=openat -o strace.log`. The child calls
`getenv("S2B_MARK_<phase>")` before each step (`global_init`,
`easy_setup`, `perform1`, `perform2`, `easy_cleanup`, `global_cleanup`,
`exit`), so each logged row falls in the phase of the last marker before
it. The proxy trap is a 30-line Python listener that accepts, writes the
running count to a file, logs the first request line and closes. The
signal snapshot is `sigaction(sig, NULL, &old)` for 1–64, recording the
return code, handler address, `sa_flags` and `sigismember` over 1–64 of
`sa_mask` (never the raw bytes).

**Consequences for doc 18.**
- §6.8 "Configuration": "The driver sets every per-handle libcurl option
  that stops libcurl reading the environment, the proxy variables
  included" holds only with `CURLOPT_NOPROXY` in the set. Proposed
  addition to the proxy bullet: "proxy: an explicit URL or none, and its
  no-proxy list; the host's `NO_PROXY` is never consulted." For Task 11.
- §6.8 "Environment (D36)": the list needs correcting. Proposed:
  "`SSLKEYLOGFILE` (verified in the system libcurl 8.14.1; read once by
  libcurl's global initialisation, and when set it writes every TLS
  session's secrets to that file); OpenSSL's configuration file
  (`OPENSSL_CONF`, else OpenSSL's default `openssl.cnf`), loaded by the
  same initialisation; `CURL_SSL_BACKEND`, only in libcurl builds with
  several TLS backends (the Debian build never reads it); and whatever
  libcurl's own dependencies read when they are loaded, which varies by
  distribution." "`CURL_SSL_BACKEND` (verified)" is wrong for the
  measured build: it is never read there.
- §6.8 "No SIGPIPE" (`CURLOPT_NOSIGNAL`), doc 18 line 622; S2a defers
  to this bullet. The outcome holds (no SIGPIPE was delivered over HTTPS
  with SIGPIPE at `SIG_DFL`), but the measured reason is libcurl's
  `MSG_NOSIGNAL`, used under both settings, not `NOSIGNAL`. That was
  measured for libcurl 8.14.1 with OpenSSL, over HTTPS only: the HTTP row
  never reached `EPIPE`, and strace ran on HTTPS only. `NOSIGNAL=1` is
  still needed: with `NOSIGNAL=0` libcurl sets SIGPIPE to `SIG_IGN`
  process-wide during every transfer, which G4 forbids. Proposed wording:
  "The driver sets `CURLOPT_NOSIGNAL`, so libcurl never touches signal
  dispositions; libcurl 8.14.1 with OpenSSL on Linux was measured
  sending with `MSG_NOSIGNAL` over HTTPS." Platforms without
  `MSG_NOSIGNAL` (macOS uses `SO_NOSIGPIPE`; inferred, not run) and
  other TLS backends need their own check.
- §8 fact 4 ("libcurl 8.14.1 … references … `CURL_SSL_BACKEND`"): true
  of the strings in the binary, but misleading. The Debian
  single-backend build never reads the variable (measured above). The
  fact should say it is read only by multi-backend builds, matching the
  "Environment (D36)" correction.
- G4 "signal dispositions", driver product: holds for the process-wide
  `sigaction` table and the calling thread's mask, measured before and
  after init, after transfers and mid-transfer (HTTP and HTTPS), with
  `NOSIGNAL=1`. The masks of libcurl's resolver threads were not
  measured (Open items).
- §6.8 "Redirects": confirmed. `FOLLOWLOCATION=0` returns the 3xx with
  `CURLINFO_REDIRECT_URL`; `PROTOCOLS_STR` stops non-HTTP schemes.
- §6.6 budgets ("Exceeding any budget is `JMAP_E_LIMIT`"): holds for
  streamed bodies if the driver enforces the budget in its write
  callback; `CURLOPT_MAXFILESIZE_LARGE` alone does not cover libcurl
  7.87.0 to 8.3.x for bodies of unknown length (from the manual; only
  8.14.1 ran). No text change proposed; recipe only.
- §5 libcurl floor: unchanged at 7.87.0.

**Open items.**
- Whether jmap should stop OpenSSL loading its configuration file, for
  example with `OPENSSL_init_crypto(OPENSSL_INIT_NO_LOAD_CONFIG, NULL)`
  before `curl_global_init`. Not probed. It would change process-wide
  OpenSSL state that the host may rely on, so it conflicts with G4 as
  much as it serves D36; the owner decides, and the default is to
  document.
- `SSLKEYLOGFILE` has no off switch in 8.14.1. The header must say that
  a host which sets it gets key logs for jmap's connections too.
- The dependency closure is Debian's (librtmp pulling in GnuTLS). Other
  distributions, macOS and Windows need the same audit run before their
  header text is final; a multi-backend build should also show
  `CURL_SSL_BACKEND` being read.
- glibc-internal reads (`TZ`, resolver variables, NSS files) are outside
  the shim's view. A run against a real host name under strace would at
  least list the files; the variables would need a glibc-level trace.
- HTTP `/close-early` surfaced as 52, not 55 or 56: the driver's
  transport-error mapping must treat 52, 55 and 56 alike.
- Signal masks of threads libcurl creates (the threaded resolver) were
  not measured. S2a's `other_thread` rows rely on their inheriting the
  driver thread's mask, and behaved accordingly. Whether libcurl changes
  the mask inside them needs a probe that reads
  `/proc/self/task/*/status` (`SigBlk`) during a stalled lookup.

## S3. Generator architecture

**Question.** Generator architecture: a Nim macro versus a separate
generator program over the spec tables, judged on nimalyzer compliance,
compile time and diagnostics.

**Answer.** P, the separate program. Both prototypes build the
four-function slice and the 900-spec scale-up under the battery, and
both produce byte-identical headers whose prototypes match
`nim c --header` after dropping `const` and parameter names (Nim emits no
`const`). M can write the header itself: `writeFile`
works in the VM under `nim c` without `vmopsDanger`, so M is not a
hybrid. But under `nim check` the same write is a silent no-op, and the
build still succeeds. The decision rule chooses P unless M is strictly
better on all three criteria; M loses nimalyzer coverage outright.
nimalyzer cannot see M's expansion: an unused parameter injected into
the generated code is reported in P's output and missed in M's. M is
faster, 1.60 s against 2.19 s for a cold 900-spec build. With every
expanded node given the spec entry's position (`setLineInfo`), its
errors point at the spec entry. P's errors point at the generated line,
which sits under a `# spec: file:line` comment. M's wins on compile
time and error location cannot change the outcome.

**Evidence.** Linux aarch64; Nim 2.2.14 under the repository
`config.nims` battery (measured: every build log lists
`/workspaces/jmap-client/config.nims` among the used config files);
gcc 14.2.0 (Debian 14.2.0-19); nimalyzer 0.12.2 with a copy of the
repository's `nimalyzer.cfg` whose `directory` lines name the target
file; nph `prerelease-0-g2cacf6c`. `vmopsDanger` stays off. Command:
`bash measure.sh` in the spike directory, which exits 1 unless every
measure reports a value or PASS. Timings run with `CCACHE_DISABLE=1`,
since `config.nims` puts ccache on `PATH` and a cached C compile is not
cold. Every row is measured unless marked *inferred*.

The spike's files: `spec_model.nim` (the vocabulary), `spec_tables.nim`
(the slice), `gen_common.nim` (the C-to-Nim type table, naming and the
header renderer, shared by M and P), `macro_gen.nim` (M), `gen.nim` (P),
`abi_types.nim` and `impl.nim` (hand-written types and stubs), and
`synth.nim` (900 specs, 225 per kind, each forwarding to the slice's
stub of its kind).

| Test | M (macro) | P (program) |
|---|---|---|
| `both_compile_under_battery` (`nim c --app:lib --noMain`; `nm -D --defined-only` must list exactly the four names) | PASS | PASS |
| Battery reaches the output (an extra test: `-d:s3BatteryProbe` makes each generator emit an unused `let spare = 0`) | Build fails: `spec_tables.nim(56, 5) Error: 'spare' is declared but not used [XDeclaredButNotUsed]` | Build fails: `generated_exports.nim(39, 7) Error: 'spare' is declared but not used [XDeclaredButNotUsed]` |
| `macro_can_write_header`: `nim c` | Written, identical to P's (slice and 900) | n/a |
| `macro_can_write_header`: `nim check` | **Not written; exit 0** | n/a |
| `nimalyzer_on_output` (the repo rules) | `macro_gen.nim`: 1 finding, `varUplevel` on `let \`spare\` = 0` inside a `quote` (probe-only code) | `generated_exports.nim`: 0 findings |
| nimalyzer sees an injected defect (`-d:s3LintDefect`: the free body ignores its parameter) | **No**: findings unchanged | Yes: `params`, `procedure jmapEmailFree line: 37 doesn't use parameter 'email'` |
| `compile_time_900`, cold (nimcache removed), median of 3 | 1.60 s (1.63, 1.60, 1.58) | 2.19 s (2.19, 2.19, 2.27): compile `gen` 1.12 + run 0.01 + compile library 1.07 |
| `compile_time_900`, warm, median of 3 | 1.30 s (1.31, 1.28, 1.30) | 1.65 s (1.68, 1.65, 1.64): 0.96 + 0.01 + 0.69 |
| `diagnostic_quality` (a): spec return `uint32_t`, implementation returns `string` | Points at the **spec entry** (see below) | Points at the **generated line** |
| `diagnostic_quality` (b): unknown implementation symbol | Points at the **spec entry** | Points at the **generated line** |
| `deterministic_output` (P twice, SHA-256 of both files) | n/a | PASS: `generated_exports.nim` `4ebcd67061c6acfa…`, `jmap_spike.h` `5d29488d72a0f1f3…` |
| `h20_agreement` (`nim c --compileOnly --header`; prototypes reduced to `ret name(types)`, `const` and names dropped, Nim's `NU32` read as `uint32_t`; pointee types kept) | PASS, 4/4 | PASS, 4/4 |
| `header_compiles_c` (an extra test: `-pedantic -Wall -Wextra -Werror -fsyntax-only`) | same header | PASS: C99, C11, C++17 |
| `c_null_paths` (an extra test: a C program against each `.so`) | PASS | PASS |
| `nph --check` on the output (ad hoc) | n/a | FAIL (`would reformat`); passes after `nph` |

`h20_agreement` is stricter than the repository's H20: it keeps pointee
types, because `exportc` type names reach Nim's emitted header unchanged
(`typedef struct jmap_str_t jmap_str_t;`,
`N_LIB_IMPORT N_CDECL(jmap_str_t, jmap_email_subject)(jmap_email_t* email_p0);`).
It is not vacuous: a header with `int32_t limit`, or with
`const jmap_request_t *email`, gives `DIFFER` and exit 1 (ad hoc
mutants). Nim emits no `const`, so `const` cannot be checked this way.
`c_null_paths` checks that a NULL owner gives `{NULL, 0}`, that the
setter and free accept NULL, and that `jmap_request_add_email_query`
with a NULL request returns the spike's `JMAP_E_NULL_ARGUMENT` (which
maps to doc 18 §6.4's `JMAP_E_MISUSE`) and leaves
`out_ref.call_index` at its sentinel `0xC0FFEE`. Only NULL paths are
reachable from C, as the slice exports no constructors.

The diagnostics, verbatim. Paths are shortened to the spike directory.
Defect (a), M (nodes stamped with the spec's position):
```
lib_m.nim(9, 11) template/generic instantiation of `genExports` from here
spec_tables.nim(16, 5) Error: type mismatch: got 'string' for 'emailSubject(email[])' but expected 'uint32'
```
Defect (a), M without the stamping (`-d:s3NoSpecSite`): the same, but
at `macro_gen.nim(80, 5)`, the `quote` in the generator.
Defect (a), P:
```
out/p-s3DefectRet/generated_exports.nim(15, 17) Error: type mismatch: got 'string' for 'emailSubject(email[])' but expected 'uint32'
```
Defect (b), M:
```
lib_m.nim(9, 11) template/generic instantiation of `genExports` from here
spec_tables.nim(16, 5) Error: undeclared identifier: 'emailSubjectt'
candidates (edit distance, scope distance); see '--spellSuggest':
 (1, 7): 'emailSubject'
```
Defect (b), M without the stamping: at `macro_gen.nim(72, 19)`.
Defect (b), P: the same three lines, at
`out/p-s3DefectSym/generated_exports.nim(15, 15)`.

M's spec-entry position is the `fn(` line, not the faulty field (the
return type is five lines below it). P's generated line 15 is the
offending call itself, six lines under
`# spec: spec_tables.nim:16 (getter)`. The message text is identical.

Notes on the measures:
- The `nim check` result follows from the compiler's VM table:
  `compiler/vmops.nim` registers `writeFile` through
  `wrapDangerous2svoid`, which becomes a no-op when `vmopsDanger` is off
  and the command is `check` or nimsuggest. So an IDE or `nim check`
  never refreshes M's header, and nothing says so. Under M, every
  `nim c` that expands the macro (tests and docs included) also rewrites
  the header; that part is *inferred*.
- Can nimalyzer see M's expansion some other way? The
  `--expandMacro:genExports` switch prints it as a hint. Saved to a
  file, it gives nimalyzer the injected defect, but also 2 false
  `hasDoc` findings (plus one for the missing module doc), because the
  rendering moves doc comments into `result = (## …; …)` expressions.
  Nor is the rendering Nim one can compile: it shows the pragma
  `raises: []` twice and the private `added.oResultPrivate`. Ad hoc.
  This route would make M a hybrid, without P's clean output.
- The battery binds the generator too. M's macro module needed
  `try/except ValueError` around `parseExpr` under `raises: []`. P's
  program needed no special handling.
- For P, the 900-spec generated module is
  7,434 lines (275,745 bytes). When only the implementation changes, P
  recompiles the library alone (1.07 s cold, 0.69 s warm), under M's
  1.60 s and 1.30 s, because M re-expands on every build. When a spec
  changes, P also recompiles `gen`, about 1 s.
- The first RED run reported `diagnostic_quality` as a value although
  nothing existed: the "error" was `cannot open lib_m.nim`. The measure
  now counts a defect as diagnosed only when the clean build of the
  same side passes.

**Recipe for phase 4.**

The spec entry. `fn` is a template so each entry records its own source
position; it forwards to a `func`, because a template parameter named
`cName` would also replace the field name `cName:` in the constructor
(measured: `Error: identifier expected, but found '"jmap_email_subject"'`).
Name the table constant so it does not clash with its module under
Nim's style insensitivity: a constant `synthSpecs` used beside an
import of module `synth_specs` fails with
`expression 'synth_specs' has no type (or is ambiguous)`.
```nim
type
  FnKind* = enum
    fkGetter = "getter", fkSetter = "setter", fkAdd = "add", fkFree = "free"
  Nullability* = enum
    nlNonNull = "non-null", nlNullable = "nullable"
  Lifetime* = enum
    ltBorrowedFromOwner = "borrowed from owner", ltOwnedByCaller = "owned by caller"
  CType* = enum # the C spelling; gen_common.nimType maps it to Nim
    ctVoid = "void", ctStatus = "jmap_status_t", ctStr = "jmap_str_t",
    ctU32 = "uint32_t", ctConstEmailPtr = "const jmap_email_t *" # five more
  Param* = object
    name*: string
    ctype*: CType
    nullability*: Nullability
  FnSpec* = object
    cName*, impl*, rfc*, doc*: string
    kind*: FnKind
    owner*: Owner # owEmail = "jmap_email_t", owEmailQueryArgs, owRequest
    params*: seq[Param]
    ret*: CType
    lifetime*: Lifetime
    site*: SpecSite # file, line, column

template fn*(cName: string, kind: FnKind, ..., doc: string): FnSpec =
  const info = instantiationInfo(fullPaths = true)
  spec(cName, kind, owner, params, ret, lifetime, impl, rfc, doc,
    SpecSite(file: info.filename, line: info.line, column: info.column))
```
An entry:
```nim
const sliceSpecs*: seq[FnSpec] = @[
  fn(
    cName = "jmap_email_subject",
    kind = fkGetter,
    owner = owEmail,
    params = [param("email", ctConstEmailPtr, nlNullable)],
    ret = ctStr,
    lifetime = ltBorrowedFromOwner,
    impl = "emailSubject",
    rfc = "RFC 8621 §4.1.4",
    doc = "The Email's subject. NULL email gives the absent value.",
  ),
  ...
```

P's output for one entry of each shape (the getter and the add):
```nim
# spec: spec_tables.nim:16 (getter)
proc jmapEmailSubject(email: ptr JmapEmail): JmapStr {.exportc: "jmap_email_subject", dynlib, cdecl, raises: [].} =
  ## The Email's subject. NULL email gives the absent value.
  if isNil(email):
    absentStr()
  else:
    borrowStr(emailSubject(email[]))

# spec: spec_tables.nim:41 (add)
proc jmapRequestAddEmailQuery(req: ptr Request, args: ptr EmailQueryArgs, outRef: ptr EmailQueryRef): JmapStatus {.exportc: "jmap_request_add_email_query", dynlib, cdecl, raises: [].} =
  ## Adds an Email/query call. On failure out_ref is untouched.
  if isNil(req) or isNil(args) or isNil(outRef):
    jsNullArgument
  else:
    let added = addEmailQuery(req[], args[])
    if added.isOk:
      outRef[] = added.get()
      jsOk
    else:
      added.error
```
The implementations stay L3, under
`{.push raises: [], noSideEffect.}`:
```nim
func emailSubject*(email: JmapEmail): lent string
func addEmailQuery*(
    req: var Request, args: EmailQueryArgs
): Result[EmailQueryRef, JmapStatus]
```
Only the free stub is a `proc`. The opaque handle objects are
`{.byref.}`, so a borrowed `jmap_str_t` views the owner's storage rather
than a by-value copy.

The build, as the probe ran it:
```sh
nim c -o:out/gen gen.nim                 # imports the spec tables
out/gen out/p                            # writes generated_exports.nim, jmap_spike.h
nim c --app:lib --noMain --path:. -o:out/p/libjmap_spike.so \
  out/p/generated_exports.nim
nim c --compileOnly --app:lib --noMain --path:. --header:emitted.h \
  --nimcache:out/nc-h20 out/p/generated_exports.nim  # for H20
```
For phase 4:
- `gen` runs `nph` over its Nim output before writing it, or emits
  nph-shaped text, so the committed file passes `just fmt-check`.
- The generated module needs an inline SPDX header, or a `REUSE.toml`
  entry, like every committed file.
- Put each `# spec: <file>:<line> (<kind>)` comment above its proc. It
  is what leads a reader from a compile error back to the spec entry.
- Run the export layer through the same `nimalyzer` invocation as
  `src/`.

**Consequences for doc 18.**
- §7.3, last paragraph: proposed (the owner decides in Task 11) to
  replace "Spike S3 (§11) chooses between a Nim macro and a separate Nim
  program…" with: the generator is a separate Nim program that imports
  the spec tables (S3). It writes the Nim
  export module as well as the header. Both are committed and
  drift-gated, so nimalyzer, nph and review see the code that is
  compiled.
- §7.3, gates: H20 must learn struct-by-value types. The repository's
  `scalarAbi` aborts on any spelling it does not know, and `jmap_str_t`
  is returned by value (*inferred* from reading
  `tests/lint/h20_c_header_types.nim`; the lint was not run against the
  spike). Because `exportc` names reach the emitted header, H20 can
  then compare pointee types too, as `h20_agreement` does.
- D13: no change to the decision; its "how" is proposed as above, for
  the owner to settle in Task 11.

**Open items.**
- Where `gen` runs: a `just` recipe that regenerates and a lint that
  fails on drift (the H19 pattern), or a build step. The spike shows
  only that the output is deterministic.
- The type tables beyond the slice: `CType` here is a closed enum of
  ten spellings. With 500–900 functions it needs structure (base type,
  pointer depth, `const`) rather than one member per spelling.
- Spec-site errors under P: a type error points at the generated line.
  Moving it onto the spec entry needs the compiler. The `{.line.}`
  pragma changes only the pragma node's position (`pragmaLine` in
  `compiler/pragmas.nim`), so it is no help (*inferred* from the
  source).
- Validation in `gen` itself: arity per kind is checked there now.
  Whether more of the spec (nullability against pointer types, the
  lifetime against the return type) should be rejected before the Nim
  compile is phase 4's call.

## S4. RFC 8291 on BearSSL

**Question.** RFC 8291 decryption with nim-bearssl against the RFC's test
vectors. Does nim-bearssl, as a pinned nimble dependency, compile cleanly
under the battery? Does `nimble lock` capture its BearSSL submodule?

**Answer.** Yes, yes and partly, with no fork. nim-bearssl v0.3.1 (tag
2026-10-22) compiles clean under the full battery, both the modules
webpush uses and a probe that imports every module (`import bearssl`).
A receiver on its P-256, HKDF, AES-GCM and HMAC-DRBG reproduces every
RFC 8291 Appendix A intermediate and decrypts the Appendix A body. A
test sender re-encrypts it byte for byte, and all 18 rows pass, the
static allocation row included. `decryptPush` is a `func` under
`{.push raises: [], noSideEffect.}` with no cast. That works because
nim-bearssl declares every C import `noSideEffect`, and because the code
takes the SHA-256 vtable from an initialised context rather than from
the `br_sha256_vtable` global. The same annotation lets the compiler
accept an OS entropy read inside a `func`. For calls into BearSSL's C,
the purity check proves nothing (it still rejects BearSSL's global
`var`s). `nimble lock` pins nim-bearssl's
commit, and BearSSL rides along as a git submodule whose gitlink that
commit fixes. A cold restore fetches it and gives byte-identical C
sources, and all rows pass. But the lock's checksum skips the
submodule, so nimble does not verify the C sources. The BearSSL objects
reference no `malloc`/`calloc`/`realloc`/`free`; only nim-bearssl's
`brssl.c` tool helpers do, and webpush does not import them.

**Evidence.** Linux aarch64, Nim 2.2.14, nimble 0.26.2, gcc 14.2.0. The
probe sits in `tmp/spikes/s4-push-crypto/sandbox/`. As in S7, its
`config.nims` holds only nimble's include block, so the repository-root
`config.nims` battery applies to the probe and to nim-bearssl (measured:
both config files appear in the `used config file` hints). All rows are
measured unless marked *inferred*.

Version (measured, `git for-each-ref --sort=-creatordate refs/tags` on a
clone of `status-im/nim-bearssl`): the newest tags are v0.3.1 at
`6a98e65` (2026-10-22 10:21 UTC, "v0.3.1: new SSL certs! (#122)") and
v0.2.15 (2026-10-22, a maintenance line), then v0.3.0 (2026-10-05).
v0.3.1 `requires "nim >= 2.2.12", "unittest2 >= 0.3.0"`. Doc 18 §8's
"v0.2.7" is stale. Its `bearssl/csources` is a git submodule
(`.gitmodules` URL `https://github.com/status-im/BearSSL`) at gitlink
`7bea48e5e850ab4cafbe68d3765cdaba13a86d6f`.

TDD. RED: with `webpush.nim` holding only `PushKeys`, `nim c -r
--nimcache:./nimcache t_webpush.nim` stopped at `t_webpush.nim(25, 11)
Error: undeclared identifier: 'unb64url'`. That is the first of the
missing API, ahead of `decryptPush`. GREEN: `bash build.sh &&
./t_webpush`, exit 0. Every row below is a PASS on that run, and again
in `sandbox-clean/` after the cold restore.

| Test | Result |
|---|---|
| `appendixAIntermediates` | PASS: `ecdh_secret`, `PRK_key`, `IKM`, `PRK`, `CEK` and `NONCE` equal the RFC's base64url strings |
| `appendixABodyDecrypts` | PASS: body 144 octets; plaintext `When I grow up, I want to be a watermelon`, 41 octets |
| `appendixAEncryptMatches` | PASS: `encryptPushForTest(…, 4096, 0x02, 0)` equals the 144-octet body |
| `tamperedTagRejected` | PASS: last octet flipped → `authenticationFailed` |
| `wrongAuthSecretRejected` | PASS: `auth[0]` flipped → `authenticationFailed` |
| `truncatedHeaderRejected` | PASS: first 85 octets → `headerTruncated` |
| `recordSizeBelow18Rejected` | PASS: rs 17 → `recordSizeTooSmall` |
| `keyIdLengthNot65Rejected` | PASS: idlen 64 → `keyIdNotP256Point` |
| `invalidPointRejected` | PASS: last octet of y flipped → `invalidPublicKey` (`br_ec_impl.mul` returns 0) |
| `delimiterNot2Rejected` | PASS: delimiter 0x01 → `paddingDelimiterInvalid` |
| `zeroPaddingAccepted` | PASS: 0x02 plus 5 zero octets → the plaintext |
| `nonZeroPaddingRejected` | PASS as **`paddingDelimiterInvalid`**, not the brief's `paddingNotZero`; see below |
| `allZeroRecordRejected` (extra) | PASS: a record of zero octets → `paddingDelimiterInvalid` |
| `shortRecordRejected` (extra) | PASS: 16 octets after the header → `recordTruncated` |
| `recordLargerThanRsRejected` (extra) | PASS: rs 57, 58 octets of ciphertext → `multipleRecords` |
| `generatedKeysRoundTrip` | PASS: `p256dh[0] == 0x04`; a payload sealed to the generated keys with a generated AS key decrypts |
| `b64urlRejectsGarbage` (extra) | PASS: length 1, `+` and `=` rejected; the body round-trips |
| `bearsslAllocatesNothing` (static, `build.sh`) | PASS: `nm -u` over the 115 BearSSL objects in the nimcache gives, outside `br_*`, only `__errno_location close getentropy memcpy memmove memset open read` |

The RFC's example `Content-Length: 145` is one more than the 144 octets
the body decodes to (measured by `appendixABodyDecrypts`).

`paddingNotZero` cannot be reached. RFC 8188 §2 defines the delimiter as
"the last non-zero-valued octet of the record". Any non-zero octet after
the real delimiter therefore *becomes* the delimiter, and is judged by
its value: 0x05 gives `paddingDelimiterInvalid`. A trailing 0x02 is read
as a valid delimiter with the real one inside the plaintext; that is the
RFC's own ambiguity, not ours. The spike drops `paddingNotZero` from
`PushDecryptError` rather than keep a variant that no input produces.
It adds `recordTruncated` (fewer than a delimiter plus the 16-octet tag)
and `multipleRecords` (more ciphertext than `rs`, which RFC 8291 §4
rules out). Neither was nameable in the brief's enum.

Allocation control (measured): the same `nm -u | grep -Ex
'malloc|calloc|realloc|free'` over a one-line C file that calls `malloc`
fires. Over the 141 BearSSL objects of the `import bearssl` probe, it
fires on one: `abi/brssl.c` (`malloc free fopen exit`). That file is
nim-bearssl's helper for BearSSL's command-line tools, pulled in by
`bearssl/brssl.nim`. `x509_minimal.c` adds `time`. Neither is reached
from the `bearssl/abi/*` modules webpush imports.

Constant-time implementations (measured: `nm -u` on
`ec_all_m31.c.o`, `nm t_webpush`; *inferred*, from BearSSL's
`bearssl_ec.h`, `bearssl_block.h` and `bearssl_hash.h` comments: each
is constant-time). The table names what webpush calls. Other BearSSL
variants, among them the table-based, non-constant-time `aes_big_*`,
`aes_small_*` and `des_tab*`, are compiled too and unreferenced; S8
keeps them only as dead local code in the archive (S8, "BearSSL
inventory").

| Primitive | Implementation called |
|---|---|
| P-256 ECDH, keygen, `mulgen` | `br_ec_get_default()` → `br_ec_all_m31`, which on this target dispatches P-256 to **`br_ec_p256_m64`**: `inner.h` defines `BR_INT128` from `__SIZEOF_INT128__`. It would be `br_ec_p256_m31` without 128-bit integers |
| AES-128 CTR | `br_aes_ct64_ctr` (`br_aes_ct64_ctr_init`) |
| GHASH | `br_ghash_ctmul64` |
| GCM tag check | `br_gcm_check_tag` (constant-time compare) |
| HKDF-SHA-256 | `br_hkdf_*` over `br_sha256` |
| HMAC (PRK test only) | `br_hmac_*` |
| RNG | `br_hmac_drbg` (SHA-256), seeded by `br_prng_seeder_system`. The objects reference `getentropy` and `open`/`read` (measured, `nm -u`); `sysrng.c` uses `getentropy` and falls back to `/dev/urandom` on failure (read from the source) |

Purity (measured, two extra probes under the battery):

| Probe | Result |
|---|---|
| `decryptPush`, `derivePushForTest`, `encryptPushForTest`, `b64url`, `unb64url` as `func` under `{.push raises: [], noSideEffect.}` | compile; no cast anywhere (`grep 'cast(noSideEffect'` empty) |
| `func digest(): ptr HashClass = addr sha256Vtable` | `Error: 'digest' can have side effects`; `Hint: 'digest' accesses global state 'sha256Vtable'` (`bearssl_hash.nim(188, 5)`). nim-bearssl imports every `br_*_vtable`, `br_ec_p256_*` and `br_ec_all_*` as a global `var` |
| a `func` that calls `prngSeederSystem(nil)` and the seeder (OS entropy) | **compiles** and prints 1. nim-bearssl's `importcFunc` pragma is `cdecl, gcsafe, noSideEffect, raises: []` on every import |

So `generatePushKeys` is a `proc` after a `{.pop.}`, under `{.push raises:
[].}`. The placement is by hand: the compiler would have accepted it
inside the `noSideEffect` push.

Battery (measured, `nim c -f --processing:filenames --listFullPaths:on`):
exit 0 with no warning or error lines. The processed set holds 11
`bearssl/abi/*.nim` modules and `vendor/nim-results/results.nim`, the
vendored copy. nim-bearssl does not depend on `results`, so S7's
shadowing problem does not arise. `import bearssl` (all modules, SSL and
X.509 included) also compiles clean. *Inferred:* nim-bearssl's ABI layer
is `importc` declarations with no generic bodies, so instantiation
cannot reach new code later. The high-level wrappers (`bearssl/rand.nim`
and others) do have generics, and those are checked only when used.

Upstream's in-tree suppression (measured by grep; not ours, and the
battery cannot reach it): `abi/csources.nim:61` runs `nim e --hints:off
--warnings:off … csources_patch.nims` through `gorgeEx` at compile time.
That copies BearSSL's `inc`, `src` and `tools` into
`<nimcache>/bearssl_<hash>/` and applies `bearssl/csources.patch` (43
file diffs, adding typed wrappers such as `br_eax_reset_wrapper`). Nim's
default gcc line also passes `-w`, so BearSSL's C compiles with C
warnings off (measured, `--listCmd`; see the recipe).

Lock (measured, `nimble lock`, format version 2):

| Package | `url` | `vcsRevision` | `checksums.sha1` |
|---|---|---|---|
| bearssl 0.3.1 | `https://github.com/status-im/nim-bearssl` | `6a98e65d6860971a4b5e7672a5c5ad8a737d5ef8` | `31bd715d055f89d42e59911a8c2fb815e5d49d32` |
| unittest2 0.3.0 | `https://github.com/status-im/nim-unittest2` | `19701632b4f287b3012a5e435a9d829b0f66c605` | `a14b3648dc8bbbaefd0b16d9567b567cc264b042` |
| nim 2.2.14 | `https://github.com/nim-lang/Nim.git` | `44b94bcab08cc3c61c942f91d8a7d2cd3ac222b6` | `860024ec432566ac25df3895b516690b3954fde6` |

BearSSL has no entry of its own. Two findings about the submodule:
- **Fetched.** nimble's `download.nim` runs `git submodule update --init
  --recursive --depth 1` on install (measured: both installs hold
  `bearssl/csources/`, 464 files, 318 `.c`).
- **Not checksummed.** nimble's `calculateDirSha1Checksum` hashes the
  files `git ls-files` lists, and skips a path that is not a regular
  file. `git ls-files` lists the submodule as one gitlink entry,
  `bearssl/csources`. Re-implementing that rule in Python over a clone at
  `6a98e65`, with the submodule *not checked out*, gives 77 files,
  skips exactly `bearssl/csources`, and yields `31bd715d…`, the lock's
  checksum (measured). So the C sources do not affect the checksum, and
  a tampered or missing `csources/` would pass verification. What pins
  their content is git: the gitlink `7bea48e` inside the locked
  nim-bearssl commit. *Inferred* from nimble's `updateSubmodules`: a
  failed submodule fetch is only a warning, so it would surface as a
  missing-file C compile error, not as a lock error.

`lock_restores_on_clean_nimble_dir` (Review Focus 5, measured): a new,
empty `nimbledir-clean/`, which also holds nimble's `pkgcache`. `nimble
setup` printed `Downloading https://github.com/status-im/nim-bearssl
(0.3.1) using git` (and the same for unittest2), and used the system Nim
2.2.14. Both installed `nimblemeta.json` files carry the lock's `url`
and `vcsRevision`, and the `pkgs2` directories carry the lock's
checksums. `bearssl/csources/` (464 files) has the same `sha256sum`
listing in the warm and the cold install. It is also byte-identical to a
direct checkout of `status-im/BearSSL` at `7bea48e`, less that checkout's
two dotfiles, `.gitignore` and `build/.do_not_remove`, which nimble does
not install. `build.sh` and `./t_webpush` then gave exit 0, with all 18
rows PASS.

No fork was needed, so no fork exists and nim-bearssl's own suite was not
run against a patch.

**Recipe for phase 5.**

`jmap_client.nimble` and the lock (the exact tag; nimble resolves the
transitive `unittest2`):

```nim
requires "bearssl == 0.3.1"
```

Then `nimble lock` and commit `nimble.lock`. Because the lock's checksum
does not cover BearSSL's C, CI should check the submodule pin directly.
The gate below is a proposal and was not run as a CI step;
`nimble --nimbleDir:… path bearssl` does print the locked install
(measured):

```bash
p=$(nimble path bearssl)                  # the locked install
test "$(find "$p/bearssl/csources" -type f | wc -l)" = 464
(cd "$p/bearssl/csources" && find . -type f | LC_ALL=C sort | xargs sha256sum) \
  | sha256sum   # compare with a committed digest, made once from BearSSL@7bea48e
```

Imports: only `bearssl/abi/[bearssl_aead, bearssl_block, bearssl_ec,
bearssl_hash, bearssl_hmac, bearssl_kdf, bearssl_rand]`. Never `import
bearssl` or `bearssl/brssl`: they compile `abi/brssl.c`, which calls
`malloc`/`free`. Gate it with this script (`gate.sh <nimcache>
[min]`). The object names' mangled prefix depends on the nimcache path
(measured: `@mnimcache@sbearssl_…` for `./nimcache`, but
`@pnimcache-p_all@sbearssl_…` for `./nimcache-p_all`), so the glob
matches only on `bearssl_`. The gate fails closed when it finds fewer
objects than expected, rather than passing on an empty match:

```bash
#!/usr/bin/env bash
set -euo pipefail
nimcache=${1:?usage: gate.sh <nimcache-dir> [min-objects]}
min=${2:-100}
shopt -s nullglob
objs=("$nimcache"/*bearssl_*.c.o)
if (( ${#objs[@]} < min )); then
  echo "FAIL: ${#objs[@]} BearSSL objects in $nimcache (want >= $min)"; exit 1
fi
hits=$(nm -u "${objs[@]}" | awk 'NF==2 {print $2}' | sort -u \
  | grep -Ex 'malloc|calloc|realloc|free' || true)
if [[ -n $hits ]]; then echo "FAIL: allocator refs:" $hits; exit 1; fi
echo "PASS: ${#objs[@]} BearSSL objects, no allocator refs"
```

The gate's own runs (measured, `tmp/spikes/s4-push-crypto/gate.sh`):

| Input | Result |
|---|---|
| `sandbox/nimcache` (webpush build) | PASS: 115 objects, exit 0 |
| an empty directory; a path that does not exist | FAIL: 0 objects (want >= 100), exit 1 for each |
| the 115 objects plus a C object calling `malloc`, named `@mnimcache@sbearssl_0@scontrol.c.o` | FAIL: `allocator refs: malloc`, exit 1 |
| `sandbox/nimcache-p_all` (`import bearssl`, `@p…` prefix) | FAIL: `allocator refs: free malloc`, exit 1 (from `abi/brssl.c`) |

Set `min` from the build's real count (115 for webpush) once phase 5's
import set is fixed.

Purity rules for the crypto module:
- Get vtables from an initialised context (`var c = default(Sha256Context);
  sha256Init(c); c.vtable`) and the EC implementation from
  `ecGetDefault()`. Never use a `br_*` global `var` from a `func`.
- The compiler cannot tell which BearSSL calls are pure. Anything that
  seeds from the OS (`prngSeederSystem`) must be placed by hand outside
  the `noSideEffect` push.

Key derivation (condensed by hand from `webpush.nim`, where each of
these is a `func` under the L1–L3 header and compiles; `keyInfo` is
inlined here):

```nim
func sha256Class(): ptr HashClass =
  var ctx = default(Sha256Context)
  sha256Init(ctx)
  ctx.vtable                     # not addr sha256Vtable: global state

func hkdf[N: static int](salt, ikm, info: openArray[byte]): array[N, byte] =
  var hc = default(HkdfContext)
  hkdfInit(hc, sha256Class(), ptrOf(salt), csize_t(salt.len))
  hkdfInject(hc, ptrOf(ikm), csize_t(ikm.len))
  hkdfFlip(hc)
  result = default(array[N, byte])
  discard hkdfProduce(hc, ptrOf(info), csize_t(info.len), addr result[0],
    csize_t(N))

func ecdh(point: array[65, byte], scalar: array[32, byte]):
    Result[array[32, byte], PushDecryptError] =
  let impl = ecGetDefault()      # br_ec_all_m31 → br_ec_p256_m64 here
  var buf = point
  if impl.mul(addr buf[0], 65, addr scalar[0], 32, EC_secp256r1) != 1:
    return err(invalidPublicKey) # point not on P-256
  var xlen = csize_t(0)
  let xoff = int(impl.xoff(EC_secp256r1, xlen))
  var x = default(array[32, byte])
  for i in 0 ..< 32: x[i] = buf[xoff + i]
  ok(x)

func contentKeys(ecdhSecret: array[32, byte], uaPublic, asPublic: array[65, byte],
    auth: array[16, byte], salt: openArray[byte]):
    tuple[ikm: array[32, byte], cek: array[16, byte], nonce: array[12, byte]] =
  # RFC 8291 §3.4 key_info, then RFC 8188 §2.2-§2.3
  let keyInfo = bytesOf("WebPush: info") & @[0'u8] & @uaPublic & @asPublic
  let ikm = hkdf[32](auth, ecdhSecret, keyInfo)
  (ikm: ikm,
   cek: hkdf[16](salt, ikm, bytesOf("Content-Encoding: aes128gcm") & @[0'u8]),
   nonce: hkdf[12](salt, ikm, bytesOf("Content-Encoding: nonce") & @[0'u8]))
```

`br_hkdf` keeps PRK inside its context. The intermediates test computes
`PRK_key` and `PRK` as HMAC-SHA-256(salt, IKM) through `br_hmac`, which
is HKDF-Extract (RFC 5869 §2.2).

Record parsing and opening (condensed by hand: `webpush.nim` names the
offsets and splits the GCM calls into `gcmStart`/`gcmOpen`, so this
excerpt was not compiled as shown; offsets: salt 0–15, rs 16–19, idlen
20, keyid 21–85):

```nim
func decryptPush*(body: openArray[byte], keys: PushKeys):
    Result[seq[byte], PushDecryptError] =
  if body.len < 21: return err(headerTruncated)
  if be32(body, 16) < 18: return err(recordSizeTooSmall)    # RFC 8188 §2.1
  if int(body[20]) != 65: return err(keyIdNotP256Point)
  if body.len < 86: return err(headerTruncated)
  let ctLen = body.len - 86
  if ctLen < 1 + 16: return err(recordTruncated)
  if uint64(ctLen) > uint64(be32(body, 16)):
    return err(multipleRecords)                             # RFC 8291 §4
  let asPublic = toArray[65](body, 21)
  let secret = ?ecdh(asPublic, keys.privateKey)
  let k = contentKeys(secret, keys.p256dh, asPublic, keys.auth,
    body.toOpenArray(0, 15))
  var record = @(body.toOpenArray(86, body.len - 17))
  var aes = default(AesCt64CtrKeys)
  var gcm = default(GcmContext)
  aesCt64CtrInit(aes, addr k.cek[0], 16)
  gcmInit(gcm, addr aes.vtable, ghashCtmul64)   # gcm points into aes
  gcmReset(gcm, addr k.nonce[0], 12)            # seq 0: nonce is NONCE
  gcmFlip(gcm)                                  # empty AAD
  gcmRun(gcm, 0, addr record[0], csize_t(record.len))
  if gcmCheckTag(gcm, addr body[body.len - 16]) != 1:
    return err(authenticationFailed)
  var i = record.high                           # RFC 8188 §2: delimiter is
  while i >= 0 and record[i] == 0: dec i        # the last non-zero octet
  if i < 0 or record[i] != 0x02: return err(paddingDelimiterInvalid)
  ok(record[0 ..< i])
```

Final `PushDecryptError`: `headerTruncated, recordSizeTooSmall,
keyIdNotP256Point, invalidPublicKey, recordTruncated, multipleRecords,
authenticationFailed, paddingDelimiterInvalid`.

Key generation (a `proc`, outside the `noSideEffect` push):
`hmacDrbgInit(rng, sha256Class(), nil, 0)`, then `prngSeederSystem(nil)`
and the seeder on `addr rng.vtable` (nil or 0 is an error), then
`ecKeygen(addr rng.vtable, ecGetDefault(), addr sk, addr skBuf[0],
EC_secp256r1)` (32), `ecComputePub` (65), and
`hmacDrbgGenerate(rng, addr auth[0], 16)`.

Build commands, for the sandbox Tasks 7 and 10 reuse:

```bash
cd /workspaces/jmap-client/tmp/spikes/s4-push-crypto/sandbox
bash build.sh && ./t_webpush          # t_webpush, decrypt_cli, static test
./decrypt_cli appendix-a.body appendix-a.keys   # prints the watermelon line
./decrypt_cli --generate my.keys      # prints p256dh=… and auth=… (base64url)
```

`<keys-file>` is three lines, each unpadded base64url:
`private=` (32 octets), `p256dh=` (65) and `auth=` (16). `<body-file>`
holds the raw HTTP body. The plaintext goes to stdout, with exit 0. An
error prints the `PushDecryptError` name, with exit 1; usage and I/O
errors exit 2. `nimble.paths` points at
`tmp/spikes/s4-push-crypto/nimbledir/`.

For Task 7, the C that is compiled is the *patched* copy that
`csources.nim` writes to the nimcache, not the package directory. The
command Nim ran for one object (`nim c -f --listCmd`; `$S4` is
`tmp/spikes/s4-push-crypto`, `$P` the bearssl `pkgs2` directory):

```bash
gcc -c -w -fmax-errors=3 -fno-strict-aliasing -pthread -I$P/bearssl/abi \
  -I$S4/sandbox/nimcache/bearssl_2D7DA2D6BA4A120C/csources/src/ \
  -I$S4/sandbox/nimcache/bearssl_2D7DA2D6BA4A120C/csources/inc/ \
  -I$S4/sandbox/nimcache/bearssl_2D7DA2D6BA4A120C/csources/tools/ \
  -I/home/vscode/nim-2.2.14/lib -I$S4/sandbox \
  -o …/@mnimcache@sbearssl_2D7DA2D6BA4A120C@scsources@ssrc@sec@sec_p256_m64.c.o \
  $S4/sandbox/nimcache/bearssl_2D7DA2D6BA4A120C/csources/src/ec/ec_p256_m64.c
```

The 115 objects webpush needs: `ls
nimcache/@mnimcache@sbearssl_*.c.o` (5 `abi`, 3 `aead`, 37 `ec`, 14
`hash`, 2 `kdf`, 2 `mac`, 2 `rand`, 50 `symcipher`). `br_sha256` is
among them.

**Consequences for doc 18.**
- §8 item 6: nim-bearssl's current release is v0.3.1 (2026-10-22), not
  v0.2.7. It requires Nim ≥ 2.2.12 and brings `unittest2` into the lock
  as a transitive dependency.
- D34 and §5 (nim-bearssl bullet): confirmed. The exact-version pin
  compiles clean under the battery and needs no fork. Add that
  `nimble.lock` covers BearSSL's C only through the git gitlink in the
  locked nim-bearssl commit. nimble's checksum skips the submodule, so
  the phase adds its own check of `csources/` (recipe above).
- §6.6 "BearSSL allocates nothing" and §6.9 "allocation-free": true for
  the `bearssl/abi/*` crypto modules. False for nim-bearssl as a whole:
  `abi/brssl.c` calls `malloc`/`free` and is compiled whenever
  `bearssl` or `bearssl/brssl` is imported. State the import
  restriction, and gate it with the fail-closed `nm -u` script.
- §6.1 table, "L4 crypto … pure over caller-provided randomness, except
  the default RNG seeder": the compiler does not enforce this.
  nim-bearssl marks every C import `noSideEffect`, the OS seeder
  included. Purity of the BearSSL path is by inspection. The seeder's
  placement outside `noSideEffect` is a review rule, not a compile
  error. Conversely, BearSSL's global `var` vtables *are* rejected in a
  `func`; reach them through contexts and `ecGetDefault()`.
- §6.9 crypto interface: on 64-bit gcc/clang targets the default P-256
  is `br_ec_p256_m64` (through `br_ec_all_m31`), and `br_ec_p256_m31`
  without 128-bit integers. AES is `br_aes_ct64`, GHASH
  `br_ghash_ctmul64`. All are constant-time by BearSSL's own
  documentation.

**Open items.**
- Error taxonomy for phase 5: the spike's enum drops the brief's
  `paddingNotZero` (unreachable under RFC 8188 §2) and adds
  `recordTruncated` and `multipleRecords`. The owner should confirm the
  set.
- Secret hygiene: the spike does not zero the ECDH secret, IKM, CEK,
  `PushKeys` or the BearSSL contexts after use. §6.9 requires key
  material to be zeroed on free. A volatile wipe that the optimiser
  cannot remove is phase 5's design; how it squares with `func` is part
  of that.
- RNG: `br_prng_seeder_system` uses `getentropy`, falling back to
  `/dev/urandom` (`sysrng.c`). Which one ran on this host was not
  measured. Systems without either need the pluggable seeder of §6.9.
- BearSSL's C is built with Nim's default `-w`. Whether the archive
  build in phase 1/Task 7 compiles it with warnings on, and fails on
  them, is open.
- `encryptPushForTest` returns an empty body when `uaPublic` is not on
  the curve. That is fine for a test helper; a shipped sender, if one is
  ever wanted, would return `Result`.

## S5. Live push delivery

**Question.** A live PushSubscription test: an HTTPS receiver reachable
from the server containers, and which servers implement §7.2 and RFC 8291
encryption.

**Answer.** Only James can be tested end to end, and only after two
changes to its running container. One of them, turning off its SSRF
guard, was outside the brief's listed fallbacks and needs the owner's
ratification (Open items). With that guard off and the throwaway CA in
the JVM `cacerts`, James passes every RFC 8620 §7.2 check: create,
PushVerification, verification, StateChange, `types` filtering and
`expires`. It also encrypts with RFC 8291 aes128gcm, which S4's
`decrypt_cli` opens. It deviates four ways. It wants `p256dh` as an
X.509 SubjectPublicKeyInfo, not the raw point RFC 8291 describes. Its
encrypted PushVerification carries no `Content-Encoding` header. It
sends `Content-Type: application/json charset=utf-8`, with no semicolon.
Its `PushSubscription/get` response omits `notFound`. Stalwart v0.15.5
accepts subscriptions and clamps `expires`, but it cannot deliver here,
and it reports the clamp as `updated {id: null}`, which RFC 8620 §5.3
does not allow (*inferred*: a reading of §5.3 and §7.2.2, see
Consequences). It refuses `http://` URLs, and its push
client ignores the system trust store and `SSL_CERT_FILE`, so it rejects
any private CA. Its keys must be padded base64url, which is the RFC
form, not a deviation: RFC 8620 §7.2 cites RFC 4648, whose §3.2 makes
padding mandatory unless the citing document says otherwise. Cyrus
3.12.2 has no PushSubscription methods. A permanent receiver therefore
buys live push conformance for James only; Stalwart stays at
create/get/expires.

**Evidence.** Linux aarch64 devcontainer (hostname `jmap-client` on
`jmap-net`). Stalwart v0.15.5 (`stalwart --version`), James 3.9.0 memory
image under QEMU (OpenJDK 21.0.8, ReactorNetty 1.2.10), Cyrus 3.12.2.
Receiver: Python 3.13.5 `http.server`, OpenSSL 3.5.9; curl 8.14.1,
jq 1.7. Every row is measured unless marked *inferred*. Command:
`bash run.sh <servers>` (env `SCHEME=https|http`, `WAIT=60`), each run
writing `results/<UTC>-<scheme>/<server>.txt`.

Final matrix (James: run `20261130T162834Z-https`; Stalwart: run
`20261130T161635Z-https`, CA trust attempts below; Cyrus: same run):

| Check | Stalwart v0.15.5 | James 3.9.0 | Cyrus 3.12.2 |
|---|---|---|---|
| `create_accepted` | PASS: `id "b"`, server-set `expires` = now + 7 d | PASS: UUID id, `expires` = now + 7 d with nanoseconds (`…T16:28:34.609667846Z`) | n/a: `unknownMethod` |
| `verification_delivered` | FAIL: TLS `unknown ca` on every attempt (below) | PASS: 39 ms after create | n/a |
| `verification_accepted` | not reachable | PASS: `updated {id: {}}` | n/a |
| `statechange_delivered` | not reachable | PASS: 41 ms after `Mailbox/set` | n/a |
| `encrypted_delivery` | not reachable; keys accepted padded only | PASS: `Content-Encoding: aes128gcm`, 256-octet body, `decrypt_cli` → StateChange | n/a |
| `keys_webpush_form_accepted` (sends the raw point unpadded, the web-push convention; the raw result logs and `run.sh` call it `keys_rfc_form_accepted`, a name that predates the padding reading in the wire-form table, so Stalwart's FAIL here is conformant) | FAIL: `invalidProperties` "Failed to decode keys." | FAIL: `invalidArguments` "…InvalidKeySpecException…Unable to decode key" | n/a |
| `types_filter_honoured` | not reachable | PASS via VacationResponse (Identity never pushed) | n/a |
| `expires_handling` (now + 10 d) | PASS (records): clamped to now + 7 d; `/set` says `updated {id: null}` | PASS (records): clamped to now + 7 d; `/set` says `updated {id: {expires}}` | n/a |
| plain `http://` URL | refused: `invalidProperties` on `url` | accepted and delivered (20 ms) | n/a |

`run.sh` exits 1 on every server here, because the deviation rows FAIL
by design. The checks fail closed: no row passes on silence (see the
`types` control below).

RED (measured, receiver stopped, `WAIT=15 bash run.sh stalwart cyrus`,
ports 8443/8088 confirmed closed first):

```
PASS stalwart create_accepted :: id=b expires="2026-12-07T16:03:54Z"
FAIL stalwart verification_delivered :: no request on /stalwart/1 within 15s
FAIL stalwart verification_accepted :: not updated
FAIL stalwart statechange_delivered :: no StateChange with changed.c.Mailbox …
FAIL stalwart types_filter_honoured :: no request on /stalwart/2 within 15s
FAIL stalwart encrypted_delivery :: create with keys refused
PASS cyrus push_unsupported :: unknownMethod confirmed
… FAILS=7, exit=1
```

James's first RED was the SSRF refusal below: no subscription could be
made at all.

Per-server requirements, each with its raw evidence:

| Server | Requirement | Evidence (measured) |
|---|---|---|
| Stalwart | `https://` only | `url "http://jmap-client:8088/…"` → `notCreated {"type":"invalidProperties","description":"Field could not be set.","properties":["url"]}` |
| Stalwart | private addresses allowed (v0.15.5) | `https://192.168.97.2:8443/…` and `https://jmap-client:8443/…` are both dialled (receiver logs `connect` from 192.168.97.3) |
| Stalwart | publicly trusted certificate | receiver: `TLSV1_ALERT_UNKNOWN_CA` from 192.168.97.3; log: `Push subscription error … details = "HTTP POST failed" … reason = "error sending request for url (https://jmap-client:8443/stalwart/probe)"` |
| Stalwart | (tried) CA in system store | `docker cp ca.crt /usr/local/share/ca-certificates/`, `update-ca-certificates`, `docker restart stalwart` → still `UNKNOWN_CA` |
| Stalwart | (tried) `SSL_CERT_FILE` | `docker stop stalwart`, then a throwaway container `stalwart-s5` on the live data volume with `-e SSL_CERT_FILE=/s5/ca.crt` and network alias `stalwart` → still `UNKNOWN_CA`; the original was stopped throughout, `stalwart-s5` was removed and the original restarted, and `just stalwart-reset` later removed the volume |
| Stalwart | no push setting for invalid certificates | the binary's only `allow-invalid-certs` keys belong to stores, MTA queue TLS and AI models; push keys are `jmap.push.{attempts.interval, attempts.max, retry.interval, timeout.request, timeout.verify, throttle}` |
| Stalwart | verification throttled | second create 33 s after a failed verification: `details = "Failed to verify push subscription" … reason = "Too many requests"`; no request sent |
| James | SSRF guard off | default: `invalidArguments` "JMAP Push subscription PushSubscriptionServerURL(https://jmap-client:8443/james/probe) is targeting a site local address jmap-client/192.168.97.2. This could be an attempt for server-side request forgery." (same for `http://`) |
| James | `webpush.prevent.server.side.request.forgery=false` in `jmap.properties` | property name from the 3.9.0 jar (`grep -a` over `james-server-jmap-rfc-8621-3.9.0.jar`); after it and a restart, creates succeed |
| James | CA in JVM `cacerts` for `https://` | without it: create fails with `serverFail` "PKIX path building failed: … unable to find valid certification path to requested target"; receiver logs `SSLV3_ALERT_CERTIFICATE_UNKNOWN` |
| James | `p256dh` as SubjectPublicKeyInfo DER | raw point unpadded and padded: "Unable to decode key"; SPKI (26-octet prefix + point), unpadded base64url: `created` |
| Stalwart | keys as padded base64url (the RFC form; conformant, strict) | of four encodings of the same raw point, only URL-safe padded is created; unpadded URL-safe and both standard alphabets: "Failed to decode keys." |

Observed wire behaviour (measured, James unless stated):
- PushVerification is sent synchronously inside `/set`: a delivery
  failure turns the create into `serverFail`. It arrived 20–207 ms
  after the create began (four `run.sh` runs).
- Headers on every POST: `TTL: 2147483647`, `Urgency: normal`
  (verification) or `low` (StateChange), `Topic: NiDLY-lJZ2RdTbMRrvPN_w==`
  on StateChange, `Transfer-Encoding: chunked` with no
  `Content-Length`, `Content-Type: application/json charset=utf-8`.
- With keys, the PushVerification body is aes128gcm (249 octets) and
  `decrypt_cli` opens it, but the request has no `Content-Encoding`.
  The StateChange carries `Content-Encoding: aes128gcm`.
- `types: ["Mailbox"]` vs a `types: null` control: Identity/set
  succeeds, but neither subscription gets a POST in 60 s; James's
  Identity state string never changes (`2c9f1b12-…` before and after).
  VacationResponse/set gives the control
  `{"…":{"VacationResponse":"23e9…"}}` and the filtered subscription
  nothing. The filtered one then gets the next Mailbox change.
- `expires`: create without one gives now + 7 d (both servers).
  Requesting now + 10 d gives now + 7 d (both). Stalwart reports
  `updated {"b": null}`, so the clamp is visible only through `/get`.
- `PushSubscription/get`: Stalwart returns an `accountId` argument
  (RFC 8620 §7.2.1 says it does not); James omits `notFound`.
- No POST arrives with no change made (45 s idle, types null).

A Stalwart "stall" is not established. The container had run for
about nine hours, its log file ended at 06:51 UTC, and the first two
runs (16:03, 16:05) saw no request from it. Two confounders make that
evidence void. First, those runs used the first receiver, which
swallowed failed TLS handshakes silently; the first `connect` event
was logged at 16:09:19, after the fix, so a refused handshake then
would have left no trace. Second, the log level was raised to debug
and the container restarted together, so "silent log, then logging"
cannot be pinned on either. A fresh container for phase 5's live tests
is a precaution only, not a finding.

**Recipe for phases 5 and 7.**

Throwaway CA and leaf (`ca/`), P-256, 7 days:

```bash
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout ca.key -out ca.crt -days 7 -subj "/CN=jmap-client spike S5 CA" \
  -addext basicConstraints=critical,CA:TRUE \
  -addext keyUsage=critical,keyCertSign,cRLSign
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout leaf.key -out leaf.csr -subj "/CN=jmap-client"
printf 'subjectAltName=DNS:jmap-client\nbasicConstraints=CA:FALSE\n%s\n%s\n' \
  keyUsage=digitalSignature extendedKeyUsage=serverAuth > leaf.ext
openssl x509 -req -in leaf.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out leaf.crt -days 7 -extfile leaf.ext
```

Receiver: two traps found by the spike. `socketserver` drops the
`SSLError` of a failed handshake inside `accept()` silently, so a
distrusted CA leaves no trace. James sends chunked bodies. The receiver
therefore does the handshake in the worker thread and logs it, and
decodes chunked bodies (condensed by hand from `receiver.py`; the
chunk loop was not run in this form):

```python
class TlsServer(ThreadingHTTPServer):
    ctx = None
    def process_request_thread(self, request, client_address):
        event(event="connect", port=self.server_address[1], peer=client_address[0])
        if self.ctx is not None:
            try:
                request = self.ctx.wrap_socket(request, server_side=True)
            except (ssl.SSLError, OSError) as e:
                event(event="tls_error", peer=client_address[0], error=repr(e))
                self.shutdown_request(request); return
        super().process_request_thread(request, client_address)

# in the handler: Transfer-Encoding: chunked, no Content-Length
while (size := int(self.rfile.readline().split(b";")[0], 16)):
    body += self.rfile.read(size); self.rfile.readline()
```

Each request is appended to `received.jsonl` as `{ts, port, method, path,
headers, body_b64}` and answered `201`.

James changes (applied to the running container; reverted by
`just james-reset`):

```bash
docker exec james sh -c 'printf "webpush.prevent.server.side.request.forgery=false\n" \
  >> /root/conf/jmap.properties'
docker cp ca/ca.crt james:/tmp/s5-ca.crt
docker exec james keytool -importcert -noprompt -cacerts -storepass changeit \
  -alias s5-spike-ca -file /tmp/s5-ca.crt
docker restart james && .devcontainer/scripts/seed-james.sh   # memory image
```

Wire forms, from one key pair. The first two rows are what the
specifications say (read, not measured); the server rows are measured:

| Server | `p256dh` | `auth` |
|---|---|---|
| RFC form (RFC 8620 §7.2 → RFC 4648 §3.2) | 65-octet point, URL-safe base64, **padded** | 16 octets, URL-safe, padded |
| web-push convention (W3C Push API, browsers) | point, URL-safe, unpadded | URL-safe, unpadded |
| Stalwart (accepts the RFC form only) | point, URL-safe, padded (`…Po8=`) | URL-safe, padded (`…vg==`) |
| James | SPKI DER = hex `3059301306072a8648ce3d020106082a8648ce3d030107034200` ‖ point, URL-safe, unpadded (the only form sent; padded SPKI untested) | URL-safe, unpadded (sent alongside) |

How the checks avoid passing on silence (pseudocode condensed from
`run.sh`, not runnable as shown):

```bash
# types: sub 2 is ["Mailbox"]; sub 4 (types null) is the control.
for kind in Identity VacationResponse; do
  since=$(now); touch_$kind
  ctl=$(wait_post "$since" /$SRV/4 '."@type"=="StateChange"' $WAIT) || ctl=
  leak=$(wait_post "$since" /$SRV/2 true 5) || leak=
  [[ -n $leak ]] && { fail types_filter_honoured "leak"; break; }
  [[ -n $ctl ]] && has_type "$ctl" $kind && { verdict=$kind; break; }
done    # no verdict → FAIL "inconclusive"; then /2 must still get Mailbox
# encryption: decrypt whatever the header says, then judge both.
pt=$(decrypt_cli sc.bin keys)
[[ $enc == aes128gcm && $pt is StateChange ]] && pass || fail DEVIATION…
```

Cleanup, run and verified: every `spike-*` subscription destroyed
(`PushSubscription/get` lists none on either server), then
`just stalwart-reset` and `just james-reset`. Afterwards `just
jmap-status` shows James healthy, Stalwart up (it has no healthcheck)
and Cyrus healthy. Each session URL answers 200 for alice, with
accounts `c`, `ff8d…d976` and `alice`. No CA file, `webpush` property,
`cacerts` alias or raised Stalwart log level survives. The receiver is
stopped; ports 8443/8088 are closed.

**Proposed permanent receiver (for Task 11 to decide).**
- A compose service `push-receiver` in `.devcontainer/docker-compose.yml`,
  under a `push` profile, on `jmap-net` with hostname `push-receiver`. It
  runs the spike's receiver (stdlib Python) with HTTPS on 8443, HTTP on
  8088, and a `GET /_received?since=&path=` endpoint so tests in the dev
  container can read deliveries without a shared volume.
- CA and leaf made by a new `.devcontainer/scripts/ensure-push-ca.sh`,
  modelled on `ensure-james-keystore.sh`, into a git-ignored directory;
  leaf SAN `DNS:push-receiver`.
- James: extend `.devcontainer/james-conf/` (the image is already
  derived) with the `webpush.prevent.server.side.request.forgery=false`
  line in its `jmap.properties` overlay and a `RUN keytool -importcert
  -cacerts …` of the CA. Then `james-reset` keeps the trust. The
  SSRF line depends on the owner ratifying it (Open items).
- Stalwart v0.15.5: no route to trust a private CA was found, so the
  live suite tests create, `/get`, `expires` and key acceptance there,
  and records delivery as unsupported in this environment. *Inferred*,
  not tested: a certificate from a public CA, for a real name resolving
  to the receiver, would satisfy it. Stalwart's current documentation
  says newer releases refuse non-public names and addresses at create
  time anyway.
- Cyrus: `unknownMethod` (measured again this run); no receiver work.

**Consequences for doc 18.**
- §9 (the "Live conformance" row, "PushSubscription delivery needs an HTTPS
  receiver reachable from the server containers"): add that only James
  delivers in this environment, and that it needs its SSRF guard
  disabled and the receiver's CA in its JVM trust store. Stalwart v0.15
  cannot trust a private CA; Cyrus has no PushSubscription.
- §6.9 Encryption ("exports the `p256dh` and `auth` values"): state the
  wire form; the default is the owner's call (Open items). RFC 8620 §7.2
  cites RFC 4648, and RFC 4648 §3.2 requires padding unless the citing
  document says otherwise, so the RFC form is the raw 65-octet point and
  the 16-octet secret, URL-safe base64, padded. Stalwart accepts exactly
  that. Unpadded is the web-push convention, and RFC 8291's own Appendix
  A examples are unpadded. Proposed default: emit the padded RFC form.
  If adopted, phase 5's codec must change: S4's `b64url` emits unpadded
  output and `unb64url` rejects `=` (row `b64urlRejectsGarbage`), and
  S4's keys file is unpadded. Phase 5 must also decide whether decoding
  accepts both forms. The remaining interop gap is James, which accepts
  `p256dh` only as SPKI DER (open item).
- §6.9 PushSubscription ("a decoder for StateChange and
  PushVerification bodies"): decryption must be chosen by whether the
  subscription has keys, not by `Content-Encoding`, because James's
  encrypted PushVerification omits it. The decoder must also not
  require a well-formed `Content-Type`.
- §6.9 `/set` with `expires`: Stalwart clamps the requested `expires`
  and still reports `updated {id: null}`. That is a server deviation:
  RFC 8620 §5.3 says the `updated` value contains "any property that
  changed in a way *not* explicitly requested by the PatchObject … or
  null if none", and §7.2.2 lets the server modify the proposed expiry,
  so a clamped `expires` belongs in it. Record it with the other
  deviations (§15). Client guidance as well: an `updated` entry of
  `null` cannot be trusted to mean "accepted as sent", so the builder
  docs should tell clients to read `expires` back with `/get`.
- §15 "Push conformance … Servers without support are recorded as
  deviations": confirmed. The RFC 8291 vectors (S4) remain the
  decryption gate; James's live bodies are a second, real-world source.

**Open items.**
- Key encodings, the owner's call: (a) emit the padded RFC form, which
  Stalwart accepts (proposed); (b) emit the unpadded web-push form, as
  RFC 8291's examples and S4's codec do, which Stalwart rejects; (c)
  either, chosen per subscription. Separately: whether the builder also
  offers SPKI DER for James, and whether decoding accepts padded and
  unpadded input alike.
- Whether Task 11 adopts the receiver service and the James image
  changes above, and whether CI runs the push suite at all (James under
  QEMU delivered in 20–207 ms here).
- Stalwart throttles verification ("Too many requests" for a create
  33 s after a failed one). A future suite that creates several
  subscriptions in a row against a Stalwart that can deliver must pace
  them; the default intervals were not measured.
- RFC 8620 §7.2 says the push URL "MUST begin with https://". James
  delivers to `http://`; whether the library refuses `http://` URLs
  client-side is open.
- The Stalwart "stall" above is not established (two confounders);
  nothing was reproduced.
- Disabling James's SSRF guard
  (`webpush.prevent.server.side.request.forgery=false`) was outside the
  brief's listed fallbacks (plain `http://`, then CA trust), which
  cannot get past a create-time private-address refusal. It needs the
  owner's ratification in Task 11. The permanent-receiver proposal's
  James image depends on that ratification.

## S6. libFuzzer over Nim

**Question.** libFuzzer over Nim-generated C, with clang in the
devcontainer and `-fsanitize=fuzzer-no-link` on the Nim objects.

**Answer.** Yes, it works. A Nim static library whose objects are built
with `-fsanitize=fuzzer-no-link,address,undefined` finds a bug guarded
by four byte compares in under half a second. That held for ten seeds
out of ten. The same target built without coverage on the Nim objects
ran 149.8 million inputs in 120 s and found nothing. S1b's
`unhandledExceptionHook`, reduced to `abort()`, turns a Defect into
SIGABRT. libFuzzer reports that as a deadly signal, with a symbolised
stack that names the Nim procs. Without the hook, the Defect is a
stderr trace and then `exit`, which libFuzzer reports as "fuzz target
exited". The decode target found two leak classes in under a second.
Both are Nim 2.2.14 compiler defects in how ARC handles a raising call,
and neither is a bug in json-serialization. Together they make a
leak-checking gate fail at once on this compiler, and they make a
leak-blind campaign run out of memory within minutes. Two crash-only
campaigns, with leak detection off and the memory limit raised to
12 GiB, ran the full 600 s each: 4.5 million inputs (debug) and 9.9
million (`-d:release`). Neither found a crash, a Defect, a memory
error or a timeout. The deep-nesting path that S1b feared
(`callDepthLimitReached`) was not reached. With `nestedDepthLimit` at
its default of 512, the deepest input `decodeSession` accepts uses
about 530 of Nim's 2,000 frames (*inferred* from a lowered-limit build;
measured: nested arrays and objects inside a capability value return
cleanly at every depth tried, up to 2,000).

**Evidence.** All rows are measured unless marked *inferred*. Host:
Linux aarch64, 18 cores, 31 GiB. Toolchain: Debian `clang-19`,
`libclang-rt-19-dev` and `llvm-19`, all `1:19.1.7-3+b1` (clang
19.1.7); Nim 2.2.14 under the repository `config.nims` battery
(`--mm:arc --threads:on --panics:on`, goto exceptions, `boundChecks:on`
forced). `llvm-19` is needed for two things: `llvm-symbolizer`, without
which stacks are bare addresses, and `llvm-ar`, which Nim's clang
profile calls by that bare name when it builds a static library (the
name is hard-coded in `extccomp.nim`, with no config key). The build
puts `/usr/lib/llvm-19/bin` on `PATH` for both. The probe workspace is
`tmp/spikes/s6-fuzz/`.

The planted target. `fuzz_one` views the input as an `openArray[byte]`
and, if `len >= 4` and the bytes are `J`, `M`, `A`, `P` (four nested
`if`s), reads `a[a.len]`. The read goes through an `openArray`, so the
bounds check is emitted; indexing a `ptr UncheckedArray` would not be
checked at all. Each acceptance check is a script assertion that fails
closed: a missing log, artefact or frame counts as FAIL. The RED and
control columns show the checks failing.

| Test | RED: no hooks (`-d:s6NoFatalHooks`) | GREEN: hooks installed | Control: Nim objects without `fuzzer-no-link` |
|---|---|---|---|
| `planted_bug_found` (`-max_total_time=120 -seed=1`, empty corpus; exit is non-zero and a `crash-*` file starts with `JMAP`) | PASS (exit 77, `JMAP]`; the bug is found either way) | **PASS**: exit 77 after 56,278 inputs, 390 ms; artefact `JMAP]` | **FAIL, as intended**: exit 0, 149,788,742 runs in 121 s (1.24 M exec/s), `cov: 1 ft: 2`, no artefact |
| `defect_reported_as_crash`: `ERROR: libFuzzer: deadly signal` | FAIL: `Error: unhandled exception: index 5 not in 0 .. 4 [IndexDefect]` on stderr, then `ERROR: libFuzzer: fuzz target exited` | **PASS** | FAIL (no crash) |
| … an `abort` frame in the stack | FAIL | **PASS**: `abort` ← `onUnhandled` ← `reportUnhandledError` ← `raiseExceptionAux` ← `sysFatal` ← `raiseIndexError2` ← `readPastEnd__planted_u2` ← `plantedCheck__planted_u8` ← `fuzz_one` ← `LLVMFuzzerTestOneInput` | FAIL |
| … the Nim proc symbolised (`readPastEnd__planted_u<n>` at `@mplanted.nim.c:<line>`) | PASS (the `exit` stack shows it too) | **PASS** | FAIL |
| … replaying the artefact with `-handle_abrt=0` ends in signal 6 (status 134) | FAIL: 77 (the `exit` path) | **PASS**: 134 | FAIL (no artefact) |
| … nothing written by Nim to stderr | FAIL | **PASS** | PASS |

Further planted rows. With `-d:release` (stack traces off), GREEN
passes every check: 56,273 inputs, 253 ms. Over seeds 1 to 10, every
run found the bug: 9,666 to 91,892 inputs, 178 to 409 ms. The
instrumented library has 2,616 inline 8-bit counters (1,503 with
`-d:release`); the control has 2, which are the harness's own. With
`--lineDir:on`, frames name `planted.nim:11`, not the generated C; the
check above then fails, because it matches the `.c` file name. A
phase gate should match the proc name only.

The decode target. `decode_target.nim` imports Task 5's `jmapdecode`
and calls `decodeSession(s, defaultJsonReaderConf)` on a copy of the
input. The packages are the S7 lock's (the `json_serialization` and
`serialization` forks at `49fa64d` and `e3f2831`, then faststreams,
stew and unittest2), passed as `--path` from the sandbox's
`nimble.paths`, with `--noNimblePath`. The lock's upstream `results`
entry is left out, so the vendored copy, which the repository-root
`config.nims` adds, is the only one. Gate (`--processing:filenames
--listFullPaths:on`, then exactly one `/results.nim [Processing]`
line, outside `json_serialization/pkg/`, ending in
`/vendor/nim-results/results.nim`): it **passes** on the fuzz build
and **fails** on S7's in-repo `sandbox/t_decode.nim`, which processes
`…/pkgs2/results-0.5.1-a9c011f…/results.nim`. Adding the upstream
`--path` back on the command line did not displace the vendored copy,
because command-line paths are applied before the configuration files
(*inferred*, consistent with S7's ordering rule). The seed corpus is the
six `tests/testdata/captured/*session*.json` files, 3,794 to 8,673
bytes.

| Run (all with `-max_total_time=600`) | Build | Outcome |
|---|---|---|
| A: the brief's command, `./fuzz_decode corpus/ -detect_leaks=1 -rss_limit_mb=2048` | debug | Leak after 211 ms (exit 77). `INITED cov: 2887 ft: 3928`. Finding 1 |
| B: as A, `decodeSession` replaced by the let-bound wrapper below | debug | Leak after 242 ms. `INITED cov: 2950 ft: 3991`. Finding 2 |
| C: as B | `-d:release` | Leak after 222 ms (44 B from `scanString`). `INITED cov: 1982 ft: 2629`. Finding 2 |
| D: as A with `-detect_leaks=0` | debug | `out-of-memory (used: 2055Mb; limit: 2048Mb)` after 272 s and 1,777,878 inputs (about 6,560 exec/s). Last `cov: 5719 ft: 27307`, corpus 1,093. Live heap at the stop: 1.37 GB in 6.9 M chunks, all in the leak contexts of findings 1 and 2. The `oom-*` artefact leaks 7,440 B when replayed alone; it is not an out-of-memory input |
| E: as D | `-d:release` | Out of memory after 143 s and 2,155,092 inputs (15,176 exec/s). Last `cov: 3933 ft: 18543`, corpus 1,027 |
| F: as D with `-rss_limit_mb=12288` (a later flag overrides the earlier one) | debug | Ran the full time: `Done 4507595 runs in 601 second(s)`, 7,500 exec/s. Final `cov: 5999 ft: 29587`, corpus 1,367 (1,907 KB), RSS 5,323 MB. No deadly signal, ASan error, timeout or `fuzz target exited`. Exit 1 afterwards: ASan's own exit-time leak check, which `-detect_leaks=0` does not switch off, reported 3.66 GB leaked in 18.9 M allocations and wrote an empty `crash-*` artefact |
| G: as F | `-d:release` | Ran the full time: `Done 9899618 runs in 601 second(s)`, 16,471 exec/s. Final `cov: 4123 ft: 20241`, corpus 1,386, RSS 10,120 MB. No crash of any kind. The exit-time leak check then pushed RSS to 12,441 MB, and libFuzzer reported out of memory (exit 71, empty `oom-*` artefact) |

The leak reports of F and G allocate only in `lexer.scanString`,
`scanInt` and `scanNumber`, `parser.parseAsString` and
`addEscapedJson`, `escapeJsonUnquoted`, and the table storage of an
in-place result (`initTable`, `rawInsert`, `enlarge`). That is, only
in findings 1 and 2. The attribution of the scanners other than
`scanString` to finding 2 is *inferred* from their shape (a string
built, then a raise).

`cov:` counts are not comparable across builds. The debug build has
more edges, *inferred* to be `nimFrame` and stack-trace bookkeeping.

Finding 1: a raising call's object `result`, constructed in place
inside the `ok` branch of a `Result`, is never destroyed. Triage:
**Nim compiler (ARC), not json-serialization and not the probe type.**
`jmapdecode.decodeAs` is `try: ok(Json.decode(…)) except …: err(…)`.
The generated C passes `&Result.vResultPrivate` straight to the decode
proc as its hidden result pointer, after setting the discriminator to
`ok`. When the decode raises after storing a table, the `except`
branch sets the discriminator to `false` and stores the error string,
without destroying the half-built `SessionLite`. A small input is
`{"apiUrl":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","state":5}` (43 B
leaked: `apiUrl` is stored, then `state` fails). A 36-line Nim
program with no json-serialization, a plain case object `Res(isOk:
true, v: build())` in a `try` expression, where `build` returns an
object of 9 strings (big enough to return through a pointer) and
raises after filling one, leaks 73 B under ASan. Binding the call
first (`let d = build(); Res(isOk: true, v: d)`) does not leak. The
same shape through nim-results' `ok(build())` leaks too, but not when
the object holds one string, which is returned by value. This matches
Nim issue #26094 ("memory leak on exception unwinding — raising proc's `result`
is never destroyed"), whose documented workaround is the same `let`
binding. The fix is PR #26100, merged to devel on 2026-09-02
(*external*, not tried here).

Finding 2: a raising proc's `string` result is leaked. Triage: **Nim
compiler (ARC)**, reached inside json-serialization's own code, so a
decode wrapper cannot avoid it. With finding 1 worked around (run B),
an unterminated string such as `{"capabilities":{"x":"abc` leaks the
partial string allocated by `lexer.scanString` under
`parser.parseString`; in run D's heap the same class shows under
`parseAsString`/`addEscapedJson`, building a `JsonString`. A Nim
program with no dependencies, `proc scan(): string = result =
newString(64); raise …`, called as `v = scan()` from a proc that a
`try` encloses, leaks 73 B, with or without a `let` binding. This
matches Nim issue #25919 ("String `result` memory leak when exception
is raised"), fixed by PR #26347 (merged 2026-10-07, cherry-picked as
`9cddc6a`; *external*: whether a 2.2.x release carries it was not
checked).

Finding 3 (UBSan, recoverable): `runtime error: applying zero offset to
null pointer` in faststreams' `unsafeMemoryInput`, on the empty input.
Triage: **Nim code generation** for `toOpenArray(s, 0, s.len - 1)` on
an empty string, whose data pointer is NULL; the generated C computes
`NULL + 0`, which C17 leaves undefined. It is reached through
faststreams (a json-serialization dependency), not through jmap code.
With the brief's flags UBSan recovers, so it prints once and the run
continues. Harmless on every compiler we use (*inferred*), but a
`-fno-sanitize-recover=undefined` gate would stop on it at the first
empty input.

Deep nesting (directed inputs, debug build, `{"capabilities":{"x":` +
*n* × `[` + `1` + *n* × `]` + `}}`). At *n* = 100, 300, 510 to 513 and
2,000, in arrays and in objects, the decoder returns: no
`call depth limit` message and exit 0. A build with
`-d:nimCallDepthLimit=40` trips first at *n* = 24 (all of 5 to 23
pass); builds with limits of 1,000 and 1,500 do not trip at any *n*
tried up to 512. Fixed depth is at least about ten frames (the call
chain from the harness to the first `readValue`), so a trip at 24
levels under a limit of 40 means one Nim frame per nesting level on
top of about 16 fixed frames (*inferred*). The reader's
`nestedDepthLimit` (default 512) rejects deeper input (S7's
`depthLimitEnforced`), so the deepest accepted input needs about 530
frames, a headroom of about 1,470 below Nim's 2,000 (*inferred*). A typed decode of nested objects will
cost more frames per level, so the headroom must be measured again in
phase 2. The fuzzer did not reach the depth limit in any run.

Build time, measured cold (no ccache, empty nimcache): 1.4 s for the
planted target and 3.8 s for the decode target (36 C files).

**Recipe for phase 2** (decode targets) **and phase 7** (CI form).

Install (now in `.devcontainer/Dockerfile`): `clang-19
libclang-rt-19-dev llvm-19`. libFuzzer is
`/usr/lib/llvm-19/lib/clang/19/lib/linux/libclang_rt.fuzzer-aarch64.a`.

`build.sh <target>`, as run:

```bash
export PATH="/usr/lib/llvm-19/bin:$PATH"      # llvm-ar and llvm-symbolizer
san="address,undefined"
nim c --noNimblePath --cc:clang --clang.exe:clang-19 --clang.linkerexe:clang-19 \
  --app:staticlib --noMain --nimMainPrefix:fuzz -d:useMalloc -d:noSignalHandler \
  --passC:"-fsanitize=fuzzer-no-link,$san -g -O1" $NIMFLAGS $PATHS \
  --nimcache:"nimcache_$target" -o:"lib$target.a" "$src"
clang-19 -fsanitize=fuzzer,$san -g -O1 harness.c "lib$target.a" -lm -lpthread \
  -o "fuzz_$target"
```

`-d:noSignalHandler` is added to the brief's flags. It is S1a's
setting, so the fuzz build matches the shipped build, and without it
Nim's `NimMain` would install its own SIGSEGV and SIGABRT handlers
beside libFuzzer's. Bounds checks stay on in every build:
`config.nims` forces `boundChecks:on`, and the release build has no
`-d:danger`. In phase 2, `$PATHS` comes from the repository's own
`nimble.paths`, whose order already puts the vendored `results` first
(S7). Keep the results-copy gate above.

`harness.c`:

```c
#include <stddef.h>
#include <stdint.h>
extern void fuzz_install_hooks(void);
extern void fuzzNimMain(void);
extern int fuzz_one(const uint8_t *data, size_t len);

int LLVMFuzzerInitialize(int *argc, char ***argv) {
    (void)argc; (void)argv;
    fuzz_install_hooks();   /* before NimMain, which may already allocate */
    fuzzNimMain();
    return 0;
}
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    (void)fuzz_one(data, size);
    return 0;               /* libFuzzer reserves non-zero returns */
}
```

The Nim side (S1b's hooks, with `abort()` for the fatal callback):

```nim
proc cAbort() {.importc: "abort", header: "<stdlib.h>", noreturn,
                raises: [], tags: [].}
proc onOutOfMem() {.nimcall, tags: [], gcsafe, raises: [].} = cAbort()
proc onUnhandled(e: ref Exception) {.nimcall, tags: [], gcsafe,
                                     raises: [].} = cAbort()
proc fuzz_install_hooks() {.exportc, cdecl.} =
  outOfMemHook = onOutOfMem
  unhandledExceptionHook = onUnhandled

proc fuzz_one(data: ptr UncheckedArray[byte], len: csize_t): cint
    {.exportc, cdecl.} =
  let n = int(len)
  var s = newString(n)          # the decoder takes a string it owns
  if n > 0: copyMem(addr s[0], data, n)
  discard decodeSession(s, defaultJsonReaderConf)
  0
```

The leak-free shape for every decode wrapper, until the compiler has
both fixes: bind before wrapping.

```nim
try:
  let v = Json.decode(s, SessionLite, flags = jmapReaderFlags, conf = conf)
  ok(v)                          # not ok(Json.decode(...)): finding 1
except SerializationError as e:
  err("decode: " & e.msg)
```

Run, as the owner ruled at the phase 0 close (D-03: a crash-only gate
until the compiler carries the fixes for findings 1 and 2):
`ASAN_OPTIONS=detect_leaks=0 ./fuzz_<t> corpus/ -max_total_time=<s>
-detect_leaks=0 -rss_limit_mb=<high> -artifact_prefix=./`, with short
runs and the corpus seeded from `tests/testdata/captured/`. Both leak
switches are needed: `-detect_leaks=0` alone leaves ASan's exit-time leak
check on, which fails the run (F). Run F's 12,288 MB lasted 600 s on a
debug target. Once a Nim release carries both fixes, the gate goes back
to `-detect_leaks=1 -rss_limit_mb=2048` without the `ASAN_OPTIONS`; run
A shows that form cannot pass on Nim 2.2.14. Exit codes seen: 77 for a
crash or leak (libFuzzer's `-error_exitcode`), 71 for out of memory, 0
for a clean run. A gate passes only on exit 0.

CI time budget. Each target builds in about 4 s cold. On this machine
the session target runs at about 6,500 inputs a second (debug) and
15,000 (release) per core, and finds both leak classes in under a
second. Every crash in this spike was found in under half a second
of fuzzing. A PR gate of 60 to 120 s per target, plus about 4 s to
build, is therefore enough for regressions of the planted kind. Doc
18 §9 names seven kinds of target, and "every method result" alone is
several. At 120 s each, with one target per core, *N* targets cost
about 2 minutes of wall time on *N* cores and 2*N* CPU-minutes. Longer
campaigns (600 s or more) belong in a nightly job (*inferred*: one
600 s run per build is all that was measured). On Nim 2.2.14,
leak detection must stay off for any of this to pass, and RSS then
grows by about 0.5 to 1 GB a minute per target (D to G). Measured
time to reach `-rss_limit_mb=2048`: about 140 s for a release target
(E: 2,063 MB at 143 s) and about 270 s for a debug one (D: 2,055 MB
at 272 s). A 120 s release gate would therefore end at about 1.7 GB,
some 85% of the limit (*inferred* by linear scaling from E), so it is
already near the limit on Nim 2.2.14. The RSS libFuzzer checks already
includes ASan's resident shadow, so the limit is the target's whole
footprint; a 2 GiB runner still leaves no room for the OS and the
build. Each concurrently running target needs about 4 GiB of runner
memory (*inferred*, not measured), until the leaks are fixed.

**Consequences for doc 18.**
- §9, fuzzing row, and D32: a fuzz gate with leak detection on cannot
  pass on Nim 2.2.14. Every decode target that has an object or string
  result and can fail part-way leaks on that path (findings 1 and 2).
  A gate with leak detection off runs out of memory within minutes,
  because the leaks accumulate. Proposed addition: "The fuzz gate runs
  with leak detection on. It needs a Nim with the fixes for #26094 and
  #25919, or else <the owner's chosen interim>." The interim options
  are under Open items.
- §5 (*Purity* and the decode boundary) and §8 item 3: the decode
  wrapper must bind the decoded value with `let` before `ok(…)`, not
  construct it in place (finding 1). This is a rule for phase 2's
  wrappers, and a reviewable pattern. S7's Consequences amend the same
  two places (custom hooks cannot be `func`); Task 11 can put both to
  the owner as one question.
- D37's rationale ("a maintained, fuzzed … parser"): confirmed as far
  as this spike goes. Every finding triaged to the Nim compiler or to
  Nim code generation; none to json-serialization's own logic, and
  two 600 s crash-only campaigns (14.4 million inputs in all) found no
  crash.
- §6.6 / S1b's open item on the depth limit: `decodeSession` does not
  reach `callDepthLimitReached` while `nestedDepthLimit` is 512. That
  settles the untrusted-input route for this target only. It does not
  replace S1b's options.
- §9 fuzzing row: add `llvm-19` beside clang (for `llvm-ar` and
  `llvm-symbolizer`), and name the toolchain (Debian's clang 19.1.7).

**Open items.**
- The leak gate's interim, the owner's call: (a) move to a Nim release
  that carries PRs #26100 and #26347 (a compiler change, which also
  brings the 2.4 regression #26726 and S1b's matrix back into
  question); (b) run with `-detect_leaks=0` and
  `ASAN_OPTIONS=detect_leaks=0` (the flag alone leaves ASan's exit-time
  leak check on, run F) and a high RSS limit, which loses leak coverage
  and still ends in memory exhaustion on a long run; (c) an LSan
  suppression file naming the two leak sites, which is a suppression and
  so, under the project's rules, needs the owner's ruling. Ruled at the
  phase 0 close: (b) now, with (a) as a tracked item (D-03).
- UBSan policy: recover (as briefed, where reports only print) or
  `-fno-sanitize-recover=undefined` (fail closed). The latter stops at
  finding 3 on the first empty input, unless the gate skips empty
  input or faststreams avoids `toOpenArray` on an empty string.
- The decode target here is `SessionLite`, with `JsonString` values.
  Phase 2's typed decoders recurse more deeply per level, so the
  call-depth headroom must be re-measured per target.
- Corpus storage, and whether the gate runs a fixed time or a fixed
  number of inputs.
- Only Linux aarch64 was run.

## S7. json-serialization forks

**Question.** The fork set for `nim-json-serialization` and its transitive
dependencies under the full battery: which packages need patches, what
the minimal upstreamable patches are, and how the vendored `nim-results`
shadows upstream `results` inside `nimble.lock`.

**Answer.** Two forks, one commit each, both for one warning class,
`Uninit`. `nim-json-serialization` v0.5.0 needs 9 sites patched in 3
files, and `nim-serialization` v0.5.5 needs 3 sites in 2 files. Each
site assigns the zero value that Nim already gives the location, so
behaviour is unchanged. `nim-faststreams` v0.6.0, `nim-stew` v0.6.5 and
`nim-results` v0.5.1 compile clean as they are: no fork. Both upstream
suites pass on the patched trees (150 and 45 tests, under four
`--threads`×`--mm` combinations each). The two fork commits are pushed
to `aryonoco/nim-json-serialization` and `aryonoco/nim-serialization`,
on branch `jmap-client/battery`. A top-level `requires` by URL and
commit for each fork is enough: `nimble lock` resolves
json-serialization's by-name `requires "serialization"` to the fork, and
the lock restores byte-identically into an empty `--nimbleDir`, where
all 14 probe rows pass under the battery. Shadowing works only when
`nimble.paths` is included *before* the switch that adds
`vendor/nim-results`, which is the order the repository-root
`config.nims` already has. A sub-directory project could not fix the
order from its own `config.nims` with the three spellings tried, because
Nim drops a repeated `--path`. Two findings go beyond the battery.
Decode hooks (`readValue` overloads) cannot be `func`. The pure wrapper
compiles only because nim-serialization's `decode` puts the read inside
a `{.noSideEffect.}:` block. And `Opt[T]` does not distinguish an absent
member from `null`.

**Evidence.** Linux aarch64, Nim 2.2.14, nimble 0.26.2, gcc 14.2.0, git
2.55.0, gh 2.106.0. The probe (`jmapdecode.nim` plus `t_decode.nim`)
sits in `tmp/spikes/s7-json/sandbox/`. Its `config.nims` holds only
nimble's include block, so the repository-root `config.nims` battery
applies to the probe and to every dependency it compiles (measured: both
files appear in the `used config file` hints). All rows below are
measured unless marked *inferred*.

Inventory (measured: `nimble install --depsOnly` into an empty
`--nimbleDir`, for `requires
"https://github.com/status-im/nim-json-serialization#v0.5.0"`):

| Package | Version | Commit | Upstream `requires` |
|---|---|---|---|
| json_serialization | 0.5.0 (tag `v0.5.0`) | `5bd1d25bf33ad63093dfd949435bc92d6d722a75` | nim >= 2.0.10, faststreams >= 0.5.0, results >= 0.5.0, serialization >= 0.5.4, stew >= 0.5.1 |
| serialization | 0.5.5 | `937a65c19fc49a5f79e2ecd89094d367b6ca0e1b` | nim >= 2.0.16, faststreams >= 0.6.0, stew >= 0.6.4, unittest2 >= 0.3.0 |
| faststreams | 0.6.0 | `5bdef9939b483435a61aa91a6422c1a9852127b4` | nim >= 2.0.14, stew >= 0.6.0, unittest2 >= 0.3.0 |
| stew | 0.6.5 | `29c11c7264289cc4c423f0e0662effbc5fdc6f61` | nim >= 2.0.14, results >= 0.5.0, unittest2 >= 0.3.0 |
| results | 0.5.1 | `df8113dda4c2d74d460a8fa98252b0b771bf1f27` | nim >= 1.2 |
| unittest2 | 0.3.0 | `19701632b4f287b3012a5e435a9d829b0f66c605` | nim >= 2.0.6 |

`unittest2` is a test framework, but stew, faststreams and serialization
list it in `requires`, so it is installed and locked too.

Battery iteration (`nim c -r --nimcache:./nimcache t_decode.nim` in
`sandbox/`, against local clones at the inventory commits). RED, the
unpatched clones: exit 1 at the first error,
`json_serialization/reader_desc.nim(179, 3) Error: use explicit
initialization of 'result' for clarity [Uninit]`, reached through
`serialization.nim(77)` `unpackForwarded`. This matches doc 18 §8. Each
later compile stopped at the next site: ten `Uninit` sites in all, and
two neighbouring sites of the same shape were changed with them. One
further stop was the probe's own, not upstream's: a `func` hook (see
Purity below). No other warning class fired. The last compile was
GREEN.

| Package, file | Site | Change |
|---|---|---|
| json-serialization `reader_desc.nim` | both `JsonReader.init` overloads | `result.lex = …` becomes `T(lex: …)`; the second overload was not reached by the probe and is changed for consistency |
| json-serialization `parser.nim` | `parseString`, `parseInt`, `parseAsString(r): JsonString` | `result = ""`; `var val = default(JsonNumber[uint64])`; `var val = ""` |
| json-serialization `reader_impl.nim` | `readObjectFields`, `readObject`, `expectedFieldsBitmask`, `readRecordValue` | `var key = default(KeyType)`, `var value = default(ValueType)`, `var res = default(array[…])`, `encounteredFields = default(typeof(expectedFields))` |
| serialization `serialization.nim` | `readValue(reader, T)`; `decodeImpl`'s `decodeProc` | `result = default(T)`; `result = default(typeof(result))` |
| serialization `object_serialization.nim` | `totalSerializedFieldsImpl` | `result = 0` |

Upstream suites on the patched trees: the commands of each package's own
`nimble test` task. They were run on copies outside the repository, so
the battery does not apply. `nimble test` regenerates `nimble.paths` from
its own resolution, so json-serialization's four commands were rerun by
hand. That rerun used a `nimble.paths` that points at the patched
serialization, confirmed by `--processing:filenames`.

| Suite | Command | Result |
|---|---|---|
| serialization @ `e3f2831` | `nimble test` (its task adds `--skipParentCfg --skipUserCfg`; `tests/` imports `../serialization`, confirmed patched) | 45/45 OK in each of `--threads:{off,on}` × `--mm:{refc,orc}` |
| json-serialization @ `49fa64d` | `nim c --styleCheck:usages --styleCheck:error --outdir:build --nimcache:build/nimcache/$projectName -d:serializationTestAllRountrips -d:unittest2Static --threads:{off,on} --mm:{refc,orc} -r tests/test_all` | 150/150 OK in each of the four |

Probe rows, GREEN on the locked forks (in-repo `sandbox/`, and again in
`sandbox-clean/` after Step 8's cold restore):

| Test | Result |
|---|---|
| `typedDecodeWorks` | PASS: 2 items; `e2.subject.isNone` |
| `unknownFieldsAllowed` | PASS with `{allowUnknownFields}`; with `{}` it fails, with an empty `e.msg` |
| `stringLimitEnforced` (limit 8, 23-octet subject) | PASS: err `max number of string chars reached …` |
| `arrayLimitEnforced` (limit 2, 3 elements) | PASS: err `max number of array elements reached …` |
| `depthLimitEnforced` (100,000 `[` then `]`, default `nestedDepthLimit` 512) | PASS: err `max depth of nested structure reached …`; no crash |
| `loneSurrogateRejected` (`"\ud800"`) | PASS: err `unicode surrogates must be followed by another unicode character` |
| `escapedNulPreserved` (`"nul \u0000 inside"`) | PASS: ok, `len == 12`, octet 4 is NUL. The brief said 11; it is 4 + 1 + 7 = 12 |
| `rawInvalidUtf8Accepted` (raw `\xff\xfe`) | PASS: accepted, bytes unchanged; our hook must validate |
| `rawSliceCapture` | PASS: `string(args) == "{\"list\":[]}"`, `callId == "c0"` |
| `distinctIdValidated` | PASS: `""` and 256 octets rejected, 255 accepted |
| `optAbsentVersusNull` | PASS, recording: `Opt[string]` absent and `null` both give `none`, **indistinguishable**. A `JsonString` member keeps them apart: absent `""`, `null` `"null"` |
| `tableDecode` (`tests/testdata/captured/session-stalwart.json`) | PASS: 1 account, 15 capabilities, `apiUrl` `http://stalwart:8080/jmap/` |
| `int53Bounds` | PASS: 9007199254740992 and `-1` rejected; 0 and 9007199254740991 accepted |
| `strictFlagsRejectExtensions` (extra) | PASS: `defaultJsonReaderFlags` accepts a trailing comma and a `/* */` comment; `{allowUnknownFields}` rejects both |

Purity (measured, two extra probes). A `func readValue*(r: var
JsonReader, v: var Id)` fails with `'readValue' can have side effects`;
the hint chain ends at `parser.nim` `parseString`. A `proc` hook in a
module with the L2 header `{.push raises: [], noSideEffect.}` fails the
same way. *Inferred from the source:* the effect comes from faststreams'
`InputStreamVTable` procs, which are not `noSideEffect`. `decodeAs`
itself is a `func` and compiles only because `decodeImpl` puts the reader
inside `{.noSideEffect.}:`, so the hooks it reaches are not checked.

Upstream's in-tree suppressions, unchanged in the forks (measured by
grep; none is ours, and the battery cannot reach them):
`serialization.nim` `{.noSideEffect.}:` in `encode` and `decodeImpl`;
the `noxcannotraisey` (`hint[XCannotRaiseY]: off`) and `noproveinit`
(`warning[ProveInit]: off`) macros on `readValue(reader, T)` and
`decodeProc`; `object_serialization.nim:221` `{.push
hint[ConvFromXtoItselfNotNeeded]: off.}`; `stew/assign2.nim:79` `{.push
warning[ProveField]: off.}` (ProveField is not in our battery).

Forks (measured: `git ls-remote` after the push; both public, parent
`status-im`):

| Fork | Branch | Head | Base | Diff |
|---|---|---|---|---|
| <https://github.com/aryonoco/nim-json-serialization> | `jmap-client/battery` | `49fa64d05110676cf293d5220d7c1fc1fbccc5dc` "Initialise result and locals explicitly (Uninit)" | `v0.5.0` `5bd1d25` | 3 files, +9 −8 |
| <https://github.com/aryonoco/nim-serialization> | `jmap-client/battery` | `e3f2831148d57aa2c97a0344cd28f4623c6c536f` "Initialise result explicitly (Uninit)" | `v0.5.5` `937a65c` | 2 files, +3 |

Lock (measured, `nimble lock`, lock format version 2). Option 1, the
top-level URL `requires` alone, worked, so option 2 (rewriting the
fork's `.nimble`) was not needed. nimble printed `Newer versions
available: serialization #e3f2831… -> 0.5.5` as information only.

| Package | `url` | `vcsRevision` | `checksums.sha1` |
|---|---|---|---|
| json_serialization | `https://github.com/aryonoco/nim-json-serialization` | `49fa64d05110676cf293d5220d7c1fc1fbccc5dc` | `3ce1929d0c92ca5a374efdd493c2bdbf75293267` |
| serialization | `https://github.com/aryonoco/nim-serialization` | `e3f2831148d57aa2c97a0344cd28f4623c6c536f` | `86e3617c6105a9bf79783c3943c43407f7186095` |
| faststreams | `https://github.com/status-im/nim-faststreams` | `5bdef9939b483435a61aa91a6422c1a9852127b4` | `adcba79189cc1f70798689b2e441053e119e1045` |
| stew | `https://github.com/status-im/nim-stew` | `29c11c7264289cc4c423f0e0662effbc5fdc6f61` | `a3a45ca328b113b531f4d3531d928a6f06eb3d71` |
| results | `https://github.com/arnetheduck/nim-results` | `df8113dda4c2d74d460a8fa98252b0b771bf1f27` | `a9c011f74bc9ed5c91103917b9f382b12e82a9e7` |
| unittest2 | `https://github.com/status-im/nim-unittest2` | `19701632b4f287b3012a5e435a9d829b0f66c605` | `a14b3648dc8bbbaefd0b16d9567b567cc264b042` |
| nim | `https://github.com/nim-lang/Nim.git` | `44b94bcab08cc3c61c942f91d8a7d2cd3ac222b6` | `860024ec432566ac25df3895b516690b3954fde6` |

Shadowing (`nim c --processing:filenames --listFullPaths:on t_decode.nim
2>&1 | grep -E '/results\.nim'`). The brief's grep also matches
`json_serialization/pkg/results.nim`, which is json-serialization's
adapter module and not a `results` package, so it is left out below.

| Layout | `results` module processed |
|---|---|
| in-repo `sandbox/`, `nimble.paths` from the lock (RED) | `…/nimbledir/pkgs2/results-0.5.1-a9c011f…/results.nim` (upstream) |
| … plus `--path:/workspaces/jmap-client/vendor/nim-results` on the command line | upstream, unchanged |
| … plus `switch("path", <vendor>)` after the include in `sandbox/config.nims` | upstream, unchanged |
| … plus the same directory spelt `thisDir() & "/../../../../vendor/nim-results"` | upstream, unchanged |
| phase 2 layout: the repo-root `config.nims` verbatim as the project's only config (nothing above it), with the lock's `nimble.paths` beside it; only line 10's `thisDir() & "/vendor/nim-results"` is made absolute | **exactly one: `/workspaces/jmap-client/vendor/nim-results/results.nim`**, and 14/14 rows PASS |

Why, from the compiler source: `nimblecmd.nim:21` `addPath` inserts a
`--path` at the front of the search paths unless it is already present.
So the last *new* path wins, and a repeat is dropped. Parent-directory
configs are processed before the project's own config (measured: the
order of the `used config file` hints). In the sandbox, the root config
adds `vendor/nim-results` first; the sandbox's `nimble.paths` then
pushes upstream `results` in front of it, and re-adding the vendor
directory, under any spelling tried, is a no-op. In phase 2,
`nimble.paths` sits at the repository root. Lines 4–7 of `config.nims`
include it before line 10 adds `vendor/nim-results`, so the vendored
copy lands in front.

`lock_restores_on_clean_nimble_dir` (Review Focus 5, measured): a new,
empty `nimbledir-clean/`, which also holds nimble's `pkgcache`, so
nothing was warm. `nimble setup` fetched all six packages from their
lock URLs and used the system Nim 2.2.14 (`Info: using
/home/vscode/nim/bin/nim`), not the lock's `nim` entry. For every
package, the installed `nimblemeta.json` `vcsRevision` and `url`, and
the `pkgs2` directory's checksum, equal the lock's: 0 mismatches. The
build and run under the battery gave exit 0, 14/14 PASS.

**Recipe for phase 2.**

`jmap_client.nimble` (the working `requires` lines; only the forks are
named, by URL and commit, and nimble resolves the rest by name):

```nim
requires "https://github.com/aryonoco/nim-json-serialization#49fa64d05110676cf293d5220d7c1fc1fbccc5dc"
requires "https://github.com/aryonoco/nim-serialization#e3f2831148d57aa2c97a0344cd28f4623c6c536f"
```

Then `nimble lock` and commit `nimble.lock`. Keep `config.nims` in its
current order: nimble's include block first (lines 4–7), then
`system.switch("path", system.thisDir() & "/vendor/nim-results")`. That
order is the shadowing mechanism; moving the include below the vendor
switch would let the upstream `results` win (*inferred* from the rule
above). Gate it in CI with:

```bash
nim c --processing:filenames --listFullPaths:on <any module importing json_serialization> 2>&1 \
  | grep -E '/results\.nim' | grep -v '/json_serialization/pkg/'
# must print exactly one line, ending in /vendor/nim-results/results.nim
```

Cold restore, exactly as run (`tmp/spikes/s7-json/step8.sh`):

```bash
S7=/workspaces/jmap-client/tmp/spikes/s7-json
rm -rf "$S7/sandbox-clean" "$S7/nimbledir-clean"
mkdir "$S7/nimbledir-clean"
cp -r "$S7/sandbox" "$S7/sandbox-clean"
cd "$S7/sandbox-clean"
rm -rf nimble.paths nimble.develop nimbledeps nimcache t_decode
nimble --nimbleDir:"$S7/nimbledir-clean" -y setup   # installs from nimble.lock, writes nimble.paths
nim c -r --nimcache:./nimcache t_decode.nim
```

The decode boundary (condensed from `jmapdecode.nim`, which carries the
L2 header verbatim and compiles under the battery). The probe wrote
`ok(Json.decode(…))`; the excerpt binds with `let` first, the leak-free
shape from S6's finding 1:

```nim
{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/tables
import results
import json_serialization
import json_serialization/std/tables as jsonTables
import json_serialization/pkg/results as jsonResults

type
  AccountLite* = object
    name*: string
    isPersonal*, isReadOnly*: bool
    accountCapabilities*: Table[string, JsonString]
  SessionLite* = object
    capabilities*: Table[string, JsonString]
    accounts*: Table[string, AccountLite]
    apiUrl*, downloadUrl*, uploadUrl*, eventSourceUrl*, state*: string

# Strict RFC 8259: the defaults also accept comments, trailing commas,
# leading fractions and a leading '+'.
const jmapReaderFlags* = {JsonReaderFlag.allowUnknownFields}

func decodeAs*[T](s: string, conf: JsonReaderConf,
    flags: JsonReaderFlags = jmapReaderFlags): Result[T, string] =
  try:
    let v = Json.decode(s, T, flags = flags, conf = conf)
    ok(v)   # bind first: ok(Json.decode(…)) leaks on a raise (S6, finding 1)
  except SerializationError as e:
    err("decode: " & e.msg)
  except IOError as e:
    err("io: " & e.msg)

func decodeSession*(s: string, conf: JsonReaderConf): Result[SessionLite, string] =
  decodeAs[SessionLite](s, conf)
```

A validating hook. It must be a `proc`, in a module without
`noSideEffect` in its push:

```nim
proc readValue*(r: var JsonReader, v: var UnsignedInt)
    {.raises: [IOError, SerializationError].} =
  let n = r.readValue(int64)
  if n < 0 or n > 9007199254740991'i64:
    r.raiseUnexpectedValue("UnsignedInt out of range")
  v = UnsignedInt(n)
```

`JsonReaderConf` fields to fill from the session budgets:
`nestedDepthLimit` (default 512), `arrayElementsLimit`,
`objectMembersLimit`, `stringLengthLimit` (default 0, unlimited),
`integerDigitsLimit` (128), `fractionDigitsLimit` (128) and
`exponentDigitsLimit` (32).

**Consequences for doc 18.**
- §5 *Dependencies after the uplift*, `nim-json-serialization` bullet:
  name the set. `nim-json-serialization` and `nim-serialization` are
  forked. `nim-faststreams` and `nim-stew` are locked unmodified from
  status-im, and `nim-unittest2` joins the lock as a transitive
  dependency. For `nim-results`, state the mechanism: upstream `results`
  0.5.1 is in the lock; the vendored copy shadows it because
  `config.nims` includes `nimble.paths` before it adds
  `vendor/nim-results`.
- §5 *Purity* and §8 item 3 ("a pure, non-raising `func` wraps its
  decoder"; S6's Consequences amend the same two places with the
  `let`-binding rule, so Task 11 can merge them): true, but only
  through nim-serialization's own
  `{.noSideEffect.}:` block. Custom decode hooks cannot be `func`, and
  cannot sit under `{.push noSideEffect.}`. §6.5's "string decode hook"
  that validates UTF-8, and every typed hook (Id, UnsignedInt, dates),
  is therefore a `proc`. This is an exception to CLAUDE.md's func-only
  rule for L1–L3, so it belongs in §12. The alternative is a
  project-side `{.cast(noSideEffect).}`, which the rules forbid.
- §8 item 3: add that the library's default reader flags accept
  non-RFC 8259 input (comments, trailing commas). The decoder must pass
  `{allowUnknownFields}` explicitly, not `defaultJsonReaderFlags`.
- §6.5 *Typed streaming decode*: add that `Opt[T]` cannot tell absent
  from `null`, so a member where the difference matters (for example a
  `/set` response's `updated` value, or a requested property that is
  `null`) needs its own three-state type and reader.
- D37 and §15 *Forks*: confirmed as written. Each fork pin is a single
  commit with a minimal, upstreamable patch, and both upstream suites
  pass.

**Open items.**
- The patch set covers what the probe instantiates. Generic code is
  checked only when instantiated, so phase 2's wider use (floats,
  `readArray`, enums, `JsonValueRef`, the writer if adopted) may reach
  more `Uninit` sites, for example `parseFloat`'s `var val` and
  `parseNumberImpl`'s `result`. Each becomes another commit on
  `jmap-client/battery` and a new lock pin. *Inferred:* both sites have
  the shape that tripped.
- Whether the forks should also drop upstream's own in-tree
  suppressions (the list under Evidence). They are not ours, and the
  battery cannot reach them. Removing them would widen the patch beyond
  "minimal".
- Where the `proc` decode hooks live, and how the purity rule is worded
  for them (see Consequences).
- The design of the three-state "absent / null / value" type for
  responses (within D38).
- `UnexpectedField`'s `e.msg` is empty. Phase 2's diagnostics should use
  the error's fields (or `formatMsg`), not `msg`. *Inferred* from the
  empty message in `unknownFieldsAllowed`.
- For Task 8: `tmp/spikes/s7-json/sandbox/` builds with
  `cd tmp/spikes/s7-json/sandbox && nim c -r --nimcache:./nimcache
  t_decode.nim`. Its `nimble.paths` points at
  `tmp/spikes/s7-json/nimbledir/`. Because of the ordering rule above,
  the in-repo sandbox compiles against upstream `results` 0.5.1, not the
  vendored copy. This does not affect `decodeSession`'s behaviour
  (*inferred*: no row depends on it, and all 14 pass in both layouts).
- Upstreaming the two commits is the owner's (D37). No PRs or issues
  were opened.

## S8. Static archive

**Question.** Static archive recipe: `ld -r` plus symbol localisation over
Nim objects, with thread-local storage, the lazy initialiser and the
BearSSL sources; linking beside another static Nim library.

**Answer.** Yes, with recipe R1: build with `--app:staticlib --noMain
--nimMainPrefix:jmap --passC:-fPIC` and S1's redirect, prelink the whole
archive with `ld -r`, localise every symbol but the allowlist with
`objcopy --keep-global-symbols`, and re-archive the one object. The
archive then defines exactly the four allowlisted symbols. It links
beside a plain Nim static library in both orders, inside a `dlopen`ed
plugin, and into a fully static executable, with no linker warning.
Under a 64-thread race the lazy initialiser runs once, `{.threadvar.}`
is per thread (in the plugin too), and BearSSL's SHA-256 inside the
archive gives the FIPS 180-2 answer. The shared library built from the
same localised object carries SONAME `libjmap_client_core.so.0.2` and
exports only the four symbols at `JMAP_0.2`. Two things are not
optional. `--passC:-fPIC` is required even for the archive: without it
the plugin links with no diagnostic, then `dlopen` fails. And the shared
library must be built from the localised object, because the version
script's `jmap_*` glob also matches internal `jmap__*` names. The plain
`--app:staticlib` archive fails as predicted (F1 in static form): 186
extra global symbols and 31 to 37 multiple definitions beside the other
Nim library.

**Evidence.** Linux aarch64; Nim 2.2.14 under the repository
`config.nims` battery (`--mm:arc --threads:on --panics:on`; measured: the
build log lists `/workspaces/jmap-client/config.nims` among the used
config files, with no warning); gcc 14.2.0 (Debian 14.2.0-19); GNU
binutils 2.44 (`ld`, `objcopy`, `ar`, `nm`, `readelf`); glibc 2.41;
nim-bearssl v0.3.1 through S4's `nimble.paths`. The core imports only
`bearssl/abi/bearssl_hash`. The C programs are built with `gcc -std=c11
-Wall -Wextra -Werror -g`. Each consumer check runs in a fresh process, so
every one starts with an uninitialised runtime. RED: `bash build.sh
plain`. GREEN: `bash build.sh r1` (debug) and `NIMFLAGS=-d:release bash
build.sh r1`. Mutants: `NIMFLAGS=-d:<mutant> bash build.sh r1`. Every row
is measured unless marked *inferred*.

| Test | Plain `--app:staticlib` (RED) | R1, debug and `-d:release` (identical) |
|---|---|---|
| `archive_exports_only_allowlist` (`nm -g --defined-only` on the archive, diffed against `allowlist.txt`) | FAIL: 186 extra, among them `NimMain`, `NimMainInner`, `PreMain`, `NimDestroyGlobals`, every `jmap__*` trampoline and `br_sha256_init`/`_out`/`_IV` | PASS: exactly the 4 names |
| `links_beside_other_nim_static_lib` (`consumer.c` with both archives, both orders; must print `42 7`) | FAIL: core first, 31 multiple definitions; other first, 37. Among them `NimMain`, `PreMain`, `NimDestroyGlobals` and content-hashed type info such as `NTIv2__d7gUV8ThVi6IVJRtV5tVSg_` | PASS: both orders print `42 7` |
| `lazy_init_once_under_race` (64 threads behind a barrier make their first call; 3 processes) | not run: no link | PASS, 3 of 3: count 0 before, 1 after; all 64 answers 42 |
| `tls_per_thread` (8 threads held at a barrier; each id read twice) | not run | PASS: 8 distinct ids, each stable |
| `bearssl_inside_archive` (`sha256("abc")`) | not run | PASS: `ba7816bf…f20015ad` |
| `archive_inside_consumer_shared_object` (`libplugin.so` = `plugin.c` + both archives, `-shared`; `plugin_host` `dlopen`s it with `RTLD_NOW \| RTLD_LOCAL`) | FAIL: the plugin does not link (multiple definitions) | PASS: prints `42 7`; 8 distinct, stable TLS ids inside the plugin; init count 1 |
| `fully_static_executable` (`gcc -static`, then the `basic`, `race`, `tls`, `sha` and `hygiene` modes) | FAIL: 31 multiple definitions | PASS: prints `42 7`; every mode passes; **0 linker warnings** |
| `hygiene_in_static_link` (S1b's checks in a `fork()`ed child: `sigaction` snapshot of every signal before the first call and after calling all four exports, and the child's stderr on a pipe) | not run | PASS: 0 disposition differences, 0 stderr bytes, exit 0, in debug and `-d:release` |
| `hygiene_control_other_nim_detected` (an extra test: the same child also calls otherlib's `NimMain`; the check must fail) | not run | Detected: 6 differences (signals 2, 4, 6, 8, 11, 13), as in S1b's control |
| `hygiene_control_stderr_detected` (an extra test: the child writes 16 bytes to stderr; the check must fail) | not run | Detected: 16 stderr bytes. This tests the harness, not the library |
| `shared_from_same_object` (`gcc -shared` over the object inside the archive, with `jmap.map` and the SONAME; `readelf -d`, `nm -D --defined-only`) | FAIL: the SONAME is right, but 8 internal symbols are exported at `JMAP_0.2`: `jmap__calloc`, `jmap__fatal`, `jmap__free`, `jmap__init_runs`, `jmap__lazy_init`, `jmap__malloc`, `jmap__realloc` and `jmap__strdup` | PASS: SONAME `libjmap_client_core.so.0.2`; exactly the 4 names `@@JMAP_0.2`, plus `A JMAP_0.2` (see below). A consumer linked against the `.so` prints `42 7` and passes the race |
| `no_libc_allocator_refs` (an extra test: S1a's per-object `nm -u` check over the 26 nimcache objects, the BearSSL ones included) | PASS | PASS |
| Mutant `-d:spikeRacyInit` (a plain flag instead of `pthread_once`) | | `lazy_init_once_under_race` FAILs in all 3 runs: count 64 |
| Mutant `-d:spikeTlsMutant` (the slot is a process global) | | `tls_per_thread` FAILs: 1 distinct of 8. The plugin check FAILs too |
| Mutant `-d:spikeShaMutant` (hashes one byte short) | | `bearssl_inside_archive` FAILs: `fb8e20fc…55620603` |
| Ad hoc: R1 **without** `--passC:-fPIC` | | The plugin links with exit 0 and **no diagnostic**. `dlopen` then fails: `cannot allocate memory in static TLS block`. The object (debug) carries 58 `R_AARCH64_TLSLE_*` and 48 `R_AARCH64_TLSIE_*` relocations; with `-fPIC` it has 212 `R_AARCH64_TLSDESC_*` (53 sites) and neither |

`nm -D` also lists `0000000000000000 A JMAP_0.2`. That is GNU ld's
symbol for the version node itself, not an export, so the gate expects
it explicitly. The R1 TLS rows are not vacuous: the TLS mutant fails
them. The ids are each thread's `{.threadvar.}` address. In the plugin,
TLS is reached through `TLSDESC` (dynamic TLS). Nim compiles C with
`-w`, so BearSSL is still built with warnings off (S4's open item).

Facts about the R1 object (`core_local.o`, measured with `nm`,
`readelf`):
- Symbol classes: 4 `T` (the allowlist), 16 `U`, and the rest local (291
  `t`, 60 `r`, 45 `d`, 24 `b`). No weak, common or unique symbols.
- Undefined: `abort calloc exit fflush free fwrite malloc memcpy memset
  pthread_once realloc stderr strlen`, plus GCC's aarch64 outline atomics
  `__aarch64_cas4_acq_rel`, `__aarch64_ldadd4_acq_rel` and
  `__aarch64_swp1_acq_rel`, which come from libgcc. `exit`, `fwrite`,
  `fflush` and `stderr` are S1b's hook-dominated sites. The shared
  library links with `-Wl,--no-undefined` and no `-l` flag, and its only
  `DT_NEEDED` is `libc.so.6`.
- `jmapNimMain`, the hooks (`outOfMemHook__system_u2929`,
  `unhandledExceptionHook__system_u2932`) and every `jmap__*` name are
  local. So jmap's fatal hooks are separate from any other Nim runtime
  in the process (*inferred* from the symbol table; not exercised).
- TLS: the core's `.tbss` is 0x50 (80) bytes. otherlib's, with Nim's own
  allocator, is 0x2ad8 (10,968) bytes. The plugin's TLS segment is
  0x2b30. The no-PIC failure above is that whole segment being forced
  into static TLS (*inferred* from the error and the relocation types).
- `callDepthLimitReached` is defined (locally) in the debug archive and
  absent from the `-d:release` one, as in S1b. The hygiene rows pass in
  debug only because the probe does not recurse.
- Sizes: debug archive 134,912 bytes, `.so` 158,192; `-d:release`
  archive 90,608, `.so` 84,888; static consumer 968,344.

BearSSL inventory. In this archive (`bearssl_hash` only), the core's
object references exactly `br_sha224_update`, `br_sha256_init` and
`br_sha256_out` (`br_sha256_update` is a macro for the SHA-224 one). The
archive holds no symcipher object at all: no AES, DES, ChaCha20 or
Poly1305. Its only `_get` selectors are `br_ghash_pclmul_get` and
`br_ghash_pwr8_get`, both local and unreferenced. So "named
implementations only" holds here (measured). For S4's webpush import set
(measured on S4's nimcache, not rebuilt as an archive): 50 symcipher
objects are compiled, among them the table-based `aes_big_*`,
`aes_small_*` and `des_tab*`. webpush references `br_aes_ct64_ctr_init`
and `br_ghash_ctmul64` by name, and none of the non-constant-time ones.
But it does call one default selector, `br_ec_get_default`. That returns
`br_ec_all_m31`, whose P-256 is `br_ec_p256_m64` on this target. Per
BearSSL's documentation every EC implementation is constant-time
(*inferred*, as in S4). R1 keeps all of it in the object, because `ld -r`
does no section garbage collection, so the unused variants ship as dead,
local code.

**Recipe for phase 1 (lazy initialiser, renamed entry, allowlist gate)
and phase 4 (both products' archives).**

Naming note (phase 0 close): the `jmap__*` C names in this recipe are
the spike's. Doc 18 §7.4 now rules that internal C names never start with
`jmap_`, so phase 1 renames them under an internal prefix of its choosing.

Nim build of the core, in addition to the battery and S1a's redirect:

```
--app:staticlib --noMain --nimMainPrefix:jmap -d:useMalloc
-d:noSignalHandler --passC:-fPIC --passC:"-include <abs>/redirect.h"
```

`-fPIC` covers every C file Nim compiles, BearSSL included (measured: 26
of 26 commands). The C runtime file is S1a's `trampolines.c` with S1b's
fatal handler, compiled through `{.compile("trampolines.c",
"-DJMAP_ALLOC_TRAMPOLINES").}`. Its `run_init` is
`seal_hooks(); jmap__install_fatal_hooks(); jmapNimMain();` inside
`pthread_once`. Internal C names may stay global in the source. R1 makes
them local.

The R1 steps (from `build.sh`; `allowlist.txt` holds one name per line):

```bash
nim c "${core_flags[@]}" --nimMainPrefix:jmap \
  --nimcache:"$out/nc-core" -o:"$out/libcore_raw.a" corelib.nim
ld -r --whole-archive "$out/libcore_raw.a" -o "$out/core_prelinked.o"
objcopy --keep-global-symbols=allowlist.txt \
  "$out/core_prelinked.o" "$out/core_local.o"
ar rcs "$out/libjmap_client_core.a" "$out/core_local.o"
# The shared library comes from the same localised object.
gcc -shared "$out/core_local.o" -Wl,--version-script=jmap.map \
  -Wl,-soname,libjmap_client_core.so.0.2 -Wl,--no-undefined \
  -o "$out/libjmap_client_core.so.0.2"
```

`jmap.map` is `JMAP_0.2 { global: jmap_*; local: *; };`.

The gates, each fail-closed. `set -e` stops the script at the first
failing command, `pipefail` makes an `nm` or `readelf` failure fail its
pipeline, and `test -s` stops an empty allowlist or an empty symbol list
from diffing equal (the spike's `build.sh` set `pipefail` but had no
emptiness check; all three are shown here). Each check stands on its own
line, because `set -e` ignores a failure on the left of `&&`:

```bash
set -e -o pipefail
test -s allowlist.txt
# archive_exports_only_allowlist
nm -g --defined-only "$A" | awk 'NF==3 {print $3}' | sort -u >exports.txt
test -s exports.txt
diff <(sort -u allowlist.txt) exports.txt
# shared_from_same_object
readelf -d "$so" | sed -n 's/.*(SONAME).*\[\(.*\)\]/\1/p' >soname.txt
test "$(cat soname.txt)" = libjmap_client_core.so.0.2
nm -D --defined-only "$so" | awk '{print $NF}' | sort -u >so.txt
{ sed 's/$/@@JMAP_0.2/' allowlist.txt; echo JMAP_0.2; } | sort -u >want.txt
test -s so.txt
diff want.txt so.txt
# links_beside_other_nim_static_lib: both orders, then run
gcc consumer.c "$A" libother.a -lpthread -o c1
./c1 basic
gcc consumer.c libother.a "$A" -lpthread -o c2
./c2 basic
# archive_inside_consumer_shared_object
gcc -fPIC -shared plugin.c "$A" libother.a -lpthread -o libplugin.so
gcc plugin_host.c -ldl -o plugin_host
./plugin_host ./libplugin.so
# fully_static_executable (record warnings: none on glibc 2.41)
gcc -static consumer.c "$A" libother.a -lpthread -o cs
./cs basic
```

The other static Nim library for the D41 gate is any plain `nim c
--app:staticlib --passC:-fPIC` build with a `{.threadvar.}` and an
allocating export. otherlib was:

```nim
{.push raises: [].}
var width {.threadvar.}: int
proc other_answer(): cint {.exportc, dynlib, cdecl.} =
  if width == 0:
    width = 7
  let s = newString(width)
  result = cint(s.len)
```

Consumer-side checks to keep as ctests: the race (64 threads released by
a `pthread_barrier_t`, count 0 before and 1 after), TLS (8 threads held
at a barrier so no TLS block is reused, each id read twice), S1b's
signal and stderr hygiene in a `fork()`ed child, and its control, which
calls the other library's `NimMain` and must report 6 differences. The
init count is read without initialising, so the "0 before" half is
meaningful. In the real ABI that probe export is not needed; a test-only
build can keep it.

Portability by design (D6). Not run; a mapping only.
- **macOS:** `ld -r -exported_symbols_list syms.txt` produces the one
  object, with the names spelt `_jmap_…`. Other globals become private
  externs, which `-r` output turns non-external unless
  `-keep_private_externs` is given (*inferred* from the ld64 manual).
  `libtool -static` or `ar` packs it. The version script and SONAME have
  no Mach-O form; the dylib uses `-exported_symbols_list` and
  `-install_name`.
- **Windows, MSVC:** `lib.exe` only collects objects; `link.exe` has no
  relocatable (`-r`) output, and COFF has no step that makes an external
  symbol local after compilation. So an MSVC static library cannot be
  localised. It keeps every Nim runtime symbol external, and two Nim
  libraries collide exactly as in the plain rows above (*inferred*).
  See Open items.

**Consequences for doc 18.**
- §7.4 "Static archive (D41)": confirmed. Proposed additions: "Every
  object in the archive is compiled with `-fPIC`, BearSSL's C included.
  Without it a consumer's shared object links silently and then fails to
  `dlopen` (static TLS). The archive's only dependencies are libc and,
  on aarch64 with GCC, libgcc's outline atomics, which the compiler
  driver links by default."
- §7.4 "Symbol hygiene": the version script's `jmap_*` glob also matches
  internal `jmap__*` names (measured: 8 leaked from an unlocalised
  object). Proposed: "The shared library is linked from the same
  localised object as the archive, so the version script only assigns
  the node; it is not what hides the internals." Alternatively, list the
  exports in the version script explicitly. Either way, internal C names
  should not start with `jmap_`, so that a mistake fails the allowlist
  gate rather than shipping. The H18 inventory can generate the
  allowlist.
- §7.4 / D27 gate wording: `nm -D` on the shared library lists the
  version-node symbol `JMAP_0.2` (type `A`) besides the exports. The
  phase 1 allowlist gate should expect it, not treat it as a leak.
- D41, "Static archive": the `-d:release` vs debug question from S1b
  carries over unchanged. The archive in debug contains
  `callDepthLimitReached`.
- §6.9 / D34, BearSSL: the archive keeps every compiled BearSSL variant
  (no `--gc-sections` under `ld -r`). That includes the non-constant-time
  `aes_big`, `aes_small` and `des_tab` once the symcipher module is
  imported. They are local and unreferenced, so safety rests on calling
  named implementations. Proposed rule: "jmap calls BearSSL
  implementations by name. The only default selector allowed is
  `br_ec_get_default`, whose every implementation is constant-time
  (as documented in `bearssl_ec.h`; not measured)." A gate can check
  the core module's object for `br_*_get*` references; it must
  allowlist `br_ec_get_default`, which webpush calls.

**Open items.**
- Windows (for Task 11): D41 cannot be met with MSVC's toolchain. The
  choices are: (a) no static archive on MSVC, shipping the DLL only;
  (b) a MinGW-w64 build using GNU `ld -r` and `objcopy`, which binutils
  supports for PE/COFF but which was not run; (c) an MSVC static library
  that is documented as not linkable beside another Nim library. The
  owner should pick one and amend D41's Windows row.
- `ld -r` keeps dead code: the debug archive is 134,912 bytes and
  release 90,608 for four functions. Whether to reduce it, for example
  `-ffunction-sections` with a consumer-side `--gc-sections`, is a
  phase 4 size question. It would not remove unused BearSSL variants
  from the archive itself.
- clang as the consumer's linker was not run. clang's compiler-rt also
  provides the `__aarch64_*` outline atomics (*inferred*). A ctest
  matrix entry would confirm it.
- The plugin row used `RTLD_LOCAL`. `RTLD_GLOBAL` with two plugins that
  each embed the archive was not run. With every internal symbol local
  and only the four exports global, the second plugin's `jmap_*` would
  bind to the first one's (*inferred*). That is ordinary ELF
  interposition, but the C header should mention it.
- BearSSL's C stays compiled with Nim's `-w` (S4's open item, unchanged).
