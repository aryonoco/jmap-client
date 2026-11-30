<!--
SPDX-License-Identifier: BSD-2-Clause
Copyright (c) 2026 Aryan Ameri
-->

# 19. Phase 0 spike results

**Status:** in progress. Each spike fills its own section as it finishes;
the owner reviews the whole document in the phase close.

**Date:** 2026-11-30

**Answers:** the questions in
[doc 18 §11](18-C-ABI-Uplift-Design.md#11-spikes-phase-0). S1 is split in
two: S1a (allocator redirect) and S1b (fatal paths and signals), because
phase 1's fatal callback depends on S1b.

The probe code is throwaway and is never committed, so every section
carries the exact recipe its owning phase needs.

## Summary

To be filled in at the phase close.

| Spike | Answer | Consequences for doc 18 |
|---|---|---|
| S1a | | |
| S1b | | |
| S2a | | |
| S2b | | |
| S3 | | |
| S4 | | |
| S5 | | |
| S6 | | |
| S7 | | |
| S8 | | |

## S1a. Allocator redirect

**Question.** How do we route every Nim runtime allocation through caller
hooks under `-d:useMalloc` (forced-include redirect, runtime patch, or
another mechanism)? Can libcurl's allocations be routed the same way when
jmap initialises libcurl first?

**Answer.** Yes, with M1, the forced-include redirect. Under `-d:useMalloc`
the Nim runtime reaches libc only through `malloc`, `realloc` and `free`
call sites in the generated C (plus `free` in `std/os`). A header forced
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
Second, the hooks cover libcurl itself, not its dependencies.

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
initialisation stays balanced.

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
  `JMAP_E_INVALID`? The probe treated NULL as libc and did not check
  members.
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

**Answer.** Yes, both. Under `--mm:arc --panics:on -d:useMalloc` and the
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
build without the flag. The `exit`, `fwrite`, `fflush` and `stderr`
references remain in `system.nim`'s object, but every caller is dominated
by one of the two hooks.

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

| Test | RED (no hooks) | GREEN (debug and `-d:release`, identical) |
|---|---|---|
| `oom_calls_handler_then_abort` (`spike_set_fail_after(100)` before the first call, then `spike_alloc_work(100000)`) | FAIL: exit 1, no marker, stderr 14 bytes `out of memory\n` | PASS: SIGABRT, marker `F:out of memory`, stderr 0 bytes |
| `oom_after_init_calls_handler_then_abort` (an extra test: initialise first, then arm and work) | FAIL: exit 1, stderr `out of memory\n` | PASS: SIGABRT, `F:out of memory`, 0 bytes |
| `defect_calls_handler_then_abort` (`spike_trigger_defect()`: `xs[xs.len]` on a 3-element seq) | FAIL: exit 1, stderr 3,186 bytes (stack trace, then `Error: unhandled exception: index 3 not in 0 .. 2 [IndexDefect]`) | PASS: SIGABRT, `F:internal bug check`, 0 bytes |
| `no_handler_still_aborts_silently` (OOM and defect, no handler) | FAIL: exit 1 for both, stderr 14 and 3,197 bytes | PASS: SIGABRT for both, no marker, 0 bytes |
| `hooks_fire_on_foreign_thread` (initialise on the main thread, set the handler, then trigger the defect on a new `pthread`) | FAIL: exit 1, stderr 2,825 bytes | PASS: SIGABRT, `F:internal bug check`, 0 bytes. The hooks are not thread-local |
| `fatal_handler_set_once` (an extra test: two calls to `spike_set_fatal_handler`) | PASS: `0`, then `-1` (C-side, independent of the hooks) | PASS: `0`, then `-1` |
| `signal_dispositions_unchanged` (`sigaction` snapshot of signals 1 to `NSIG-1`, without SIGKILL and SIGSTOP, before the first call and after two `spike_alloc_work(1000)` calls) | PASS: 0 differences (S1a's build already had `-d:noSignalHandler`) | PASS: 0 differences, stderr 0 bytes |
| `signal_control_detects_f2` (the same comparison, linked against the build without `-d:noSignalHandler`) | PASS: 6 differences | PASS: 6 differences: 2 SIGINT, 4 SIGILL, 6 SIGABRT, 8 SIGFPE, 11 SIGSEGV (Nim's `signalHandler`) and 13 SIGPIPE (`SIG_IGN`). SIGBUS is not touched on Linux, because `ansi_c` declares `SIGBUS` only for macOS and Haiku, where Nim would also install a handler for it |
| OOM inside `spikeNimMain` (an ad hoc check: `spike_set_fail_after(0)`, then `spike_alloc_work(0)`, with a `backtrace()` handler) | | The probe's `NimMain` makes no trampoline allocation. The first failure was `initTable` inside `work`, so the hook was not exercised inside `NimMain` itself. It is installed before `NimMain` anyway (see the recipe), and the defect tests show that `NimMain` does not reset it |

The handler sees static strings only. The defect's message, built by
`formatErrorIndexBound`, is dropped. The snapshot compares `sa_handler`,
`sa_flags` and mask membership (`sigismember` over every signal), not the
raw struct. glibc fills only the kernel's 8 bytes of the 128-byte
`sigset_t`, so a `memcmp` of the mask reported all 60 signals as changed in
the first RED run.

Static exit and stderr audit, from the `-d:release` build. Every object was
checked with `nm -u` for `exit`, `_exit`, `_Exit`, `abort`, `fwrite`,
`fputs`, `fputc`, `fprintf`, `vfprintf`, `printf`, `puts`, `putchar`,
`write`, `perror`, `fflush`, `stderr`, `stdout`, `signal` and `sigaction`
(plus the `_chk` variants). The debug build has the same set. The control
build adds `signal`.

| Object | Symbol | Caller in the generated C (`@psystem.nim.c`) | Classification |
|---|---|---|---|
| `@psystem.nim.c.o` | `stderr`, `fwrite`, `fflush` | `raiseOutOfMem` → `rawWrite(stderr, "out of memory\n")` | Unreachable once the hooks are installed: `outOfMemHook` is called first and never returns |
| `@psystem.nim.c.o` | `exit` | `raiseOutOfMem` → `rawQuit(1)` | Unreachable, for the same reason |
| `@psystem.nim.c.o` | `stderr`, `fwrite`, `fflush` | `showErrorMessage` → `writeToStdErr` → `rawWriteString`, called only by `reportUnhandledErrorAux` | Unreachable: `reportUnhandledError` calls `unhandledExceptionHook` before `reportUnhandledErrorAux` |
| `@psystem.nim.c.o` | `exit` | `raiseExceptionAux` (the `nimPanics` Defect branch, after `reportUnhandledError`) | Unreachable: dominated by `reportUnhandledError` |
| `@psystem.nim.c.o` | `exit` | `raiseDefect` (a Defect caught by a bare `except`, after `reportUnhandledError`) | Unreachable: dominated by `reportUnhandledError` |
| `@psystem.nim.c.o` | `exit` | `nimTestErrorFlag` (emitted at the end of each module's init in `NimMain`, after `reportUnhandledError`) | Unreachable: dominated by `reportUnhandledError` |
| `@mtrampolines.c.o` | `abort` | `spike_fatal` | Intended: the one exit from the library |
| every other object (`alloclib`, `hashes`, `math`, `os`, `tables`, `times`, `std/*`) | none | | None found |
| | | | Reachable, so phase 1 must remove it: none. libc-internal: none |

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
    jmapInstallFatalHooks();          /* before NimMain: NimMain may allocate */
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

proc jmapInstallFatalHooks() {.exportc: "jmapInstallFatalHooks", cdecl.} =
  ## Called before NimMain: both hooks are plain process globals, which
  ## NimMain does not reset, so no runtime state is needed to set them.
  outOfMemHook = onOutOfMem
  unhandledExceptionHook = onUnhandled
```

The signatures must match `system.nim` exactly (`nimcall, tags: [], gcsafe,
raises: []`). The hooks are written once, inside `pthread_once`, and every
reader runs after some export's `lazy_init`. So `pthread_once` provides the
happens-before ordering, and no atomics are needed on the Nim side.

Hygiene ctests to keep (phase 1, §9 "Process-hygiene ctests"): the six
brief tests above, run under `fork()` with stderr on a pipe. Use
`sigismember` for mask comparison. Keep the control build so the signal
test is shown to detect F2. A static gate over the `nm -u` output of every
Nim object should allow exactly `exit`, `fwrite`, `fflush` and `stderr`,
in `system.nim`'s object only, with the dominance argument above as the
justification. Any new reference in any other object fails the gate.

**Consequences for doc 18.**
- §6.6, "Fatal paths". Confirmed as written. Proposed additions: "The
  callback runs on the thread that hit the condition, which may be any host
  thread. It may run with the heap exhausted, so it must not allocate
  through jmap, and should restrict itself to async-signal-safe work. It
  can be set before or after first use. A second set, or a NULL callback,
  returns `JMAP_E_MISUSE`. A fatal condition raised inside the callback
  skips it and aborts." The reasons are exactly `"out of memory"` and
  `"internal bug check"`. A Defect raised while allocation is failing
  surfaces as `"out of memory"`, because the exception object itself
  cannot be allocated.
- §2.3 and §8 "Symbol hygiene" ("calls `exit()`", "No code path writes to
  stderr"). The runtime keeps the code: `system.nim`'s object still imports
  `exit`, `fwrite`, `fflush` and `stderr`. Proposed wording: "No reachable
  code path writes to stderr or calls `exit()`. The Nim runtime's remaining
  references are dominated by `outOfMemHook` and `unhandledExceptionHook`,
  which jmap installs before `NimMain` and which never return." The D32
  gate list gains the `nm -u` audit with that four-symbol allowance.
- D27 (binary hygiene) should record `--exceptions:goto` (the default) as
  load-bearing, for the reason in the recipe.
- No change for thread-local hooks: the plan's Task 11 item "S1b, if the
  hooks are thread-local" does not arise.

**Open items.**
- A nil dereference, a stack overflow, or a crash in a host callback is not
  a Nim Defect, and no hook sees it. A nil `ref` field read under the
  battery with `-d:noSignalHandler` ended in a plain SIGSEGV (status 139)
  in both debug and `-d:release` (an ad hoc `nilprobe.nim`). The host's
  handlers see that signal.
  That matches §2.3 (jmap owns no signal dispositions), but it is a third
  "fatal" class outside the callback. The header should say so.
- A `CatchableError` escaping an export cannot happen under `raises: []`.
  One escaping a module's top-level code during `NimMain` reaches
  `nimTestErrorFlag` → `reportUnhandledError` → the hook, with the reason
  `"internal bug check"`. That is acceptable, but not probed.
- Whether `jmap_global_set_fatal_handler` with a NULL callback is misuse
  (as probed) or "clear". Clearing would break set-once.
- Windows and macOS (D6, by design and not run). The hooks are portable
  Nim. `abort()` exists on both. On Windows, `abort()` may show the CRT
  dialog unless `_set_abort_behavior` is configured. That is a process-wide
  setting, so it belongs to the host. Phase 1 should note it, not change
  it.

## S2a. Deadlines and cancellation

## S2b. Streams and environment

## S3. Generator architecture

## S4. RFC 8291 on BearSSL

## S5. Live push delivery

## S6. libFuzzer over Nim

## S7. json-serialization forks

## S8. Static archive
