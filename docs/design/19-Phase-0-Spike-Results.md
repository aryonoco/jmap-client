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

## S2a. Deadlines and cancellation

## S2b. Streams and environment

## S3. Generator architecture

## S4. RFC 8291 on BearSSL

## S5. Live push delivery

## S6. libFuzzer over Nim

## S7. json-serialization forks

## S8. Static archive
