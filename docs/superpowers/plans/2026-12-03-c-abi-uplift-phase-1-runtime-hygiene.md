# C ABI Uplift Phase 1 (Runtime and Binary Hygiene) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make today's `libjmap_client` a well-behaved guest in its host
process: no init call, no signal handlers, a host allocator, fatal paths
that end in a host callback and `abort()`, and a binary with a SONAME,
versioned symbols and no exported internals, as a shared library and as a
static archive.

**Architecture:** One C file (`jmc_runtime.c`) holds everything that must
work before the Nim runtime starts: the allocator table and trampolines,
the fatal handler, the once-only initialiser and the lifecycle state. A
small Nim module (`runtime.nim`) binds it, and every exported function in
`src/jmap_client.nim` starts with one guard that calls it. One build
script turns `--app:staticlib` output into a prelinked, symbol-localised
object, from which both the static archive and the shared library are
made.

**Tech Stack:** Nim 2.2.14 (ARC, threads, panics, goto exceptions); C11
(`stdatomic.h`, `pthread_once`); GCC and GNU binutils (`ld -r`,
`objcopy`, `ar`, `nm`, `readelf`); ASan and UBSan for every C test;
`just`; GitHub Actions on x86-64, devcontainer on aarch64.

**Spec:** `docs/superpowers/specs/2026-12-03-c-abi-uplift-phase-1-design.md`.
Read it in full before starting. Umbrella:
`docs/design/18-C-ABI-Uplift-Design.md` (§6.6, §6.7, §7.4, §7.8).
Measured recipes: `docs/design/19-Phase-0-Spike-Results.md`, sections
S1a, S1b and S8. The recipes there use the spike's `jmap__*` names; this
plan renames them `jmc_*`.

## Global Constraints

**Settings**
- Nim 2.2.14 under the `config.nims` battery. Never loosen a compiler,
  analyser or lint setting. Never add a nimalyzer `ruleOff`. If a step
  cannot proceed without one, stop and report.
- Every `src/` module keeps `{.push raises: [].}` and
  `{.experimental: "strictCaseObjects".}`.
- No build sets `--exceptions`. Default goto exceptions are load-bearing.

**Names and values, copied from the spec**
- Every C export stays in `src/jmap_client.nim` as
  `{.exportc: "jmap_…", dynlib, cdecl, raises: [].}`.
- Internal C names start with `jmc_` and never with `jmap_`. The Nim
  entry point is renamed with `--nimMainPrefix:jmc`.
- Version `0.2.0`. SONAME `libjmap_client.so.0.2`. Version node
  `JMAP_0.2`.
- Fatal reasons are exactly `"out of memory"` and
  `"internal bug check"`.
- Misuse is `JMAP_E_MISUSE` (ordinal 5).
- The allocator's banned-reference list: `malloc`, `calloc`, `realloc`,
  `free`, `strdup`, `strndup`, `posix_memalign`, `aligned_alloc`,
  `memalign`, `valloc`, `pvalloc`, `reallocarray`.
- The foreign-free producer list: `realpath`, `getline`, `getdelim`,
  `getcwd`, `asprintf`, `vasprintf`, `get_current_dir_name`, `tempnam`.

**Gates**
- Every gate fails closed: a failing tool fails the gate, and an empty
  symbol list never compares equal (`set -euo pipefail`, `test -s`, one
  check per line; see doc 19 S8, "The gates").
- No gate carries an exemption or suppression list.
- No gate compares a set of undefined symbols. Those differ between
  aarch64 and x86-64 (GCC's outline atomics, `__tls_get_addr`).
- Snapshots under `tests/wire_contract/` are regenerated, never
  hand-edited.

**Seen to fail first (spec §7.4)**
- Every test and gate is run and seen to fail before the change that
  makes it pass. Save the failing output to
  `tmp/phase-1-evidence/<task>-<name>.txt` (git-ignored), and put the
  one-line result in the commit body. Task 10 assembles the pull request
  text from these files.
- Where the current tree cannot show the failure, use a deliberately
  broken local build. Never commit it, and never add a switch for it to a
  production file.

**Housekeeping**
- Work on the branch `phase-1/runtime-hygiene`, created from `main`.
  Its first commit adds this plan and the spec. The spec sits under
  `docs/superpowers/specs/`, which `.gitignore` excludes, so it needs
  `git add -f`; without it a fresh worktree has no spec to read.
- Add each new C directory to the justfile's `c_sources` in the task
  that creates its first file, so `clang-format` covers it.
- New files carry the inline SPDX header and copyright line used by
  their neighbours. Nim is formatted with `nph`, C with `clang-format`.
- Comments explain why, in British English.
- Validate with `just ci`. Use `just test`, never `just test-full`.
- Commit messages follow the Linux kernel style
  (`subsystem: imperative summary`, under 75 columns, body explains why)
  and end with exactly these three lines and no other attribution:

  ```
  Co-developed-by: Aryan Ameri <github@aryan.ameri.coffee>
  Signed-off-by: Aryan Ameri <github@aryan.ameri.coffee>
  Assisted-by: Claude:claude-5-fable
  ```
- Commit at the end of each task. Do not push and do not open the pull
  request until the owner asks.

**Stop and ask the owner when**
- an allocation is left after cleanup that sits in the Nim runtime or
  standard library where jmap's code cannot release it (spec §7.1, "The
  balance gate")
- a step would need a loosened setting, an exemption list, or a tool
  that comes from neither apt nor mise.

## Decisions this plan makes

Spec §10 leaves these to the builder. They are fixed here so every task
uses the same names.

| Item | Decision |
|---|---|
| Internal prefix | `jmc_` for C names, `--nimMainPrefix:jmc` |
| Runtime file | `src/jmap_client/internal/jmc_runtime.c`, with `jmc_runtime.h` (internal prototypes) and `jmc_redirect.h` (the forced include) beside it |
| Nim binding | `src/jmap_client/internal/runtime.nim`. Not a top-level module, so H13's snapshot does not change |
| When the runtime file is compiled | Only under `-d:jmcRuntime`, which the justfile passes with the library flags. `runtime.nim` raises a compile-time error if `jmcRuntime` is defined without `library`. This is narrower than the spec's `defined(library)`: a Nim consumer who builds their own `--app:lib` around `import jmap_client` must not have the runtime file, the renamed `NimMain` and the forced include pulled into their build |
| Library layout | `bin/debug/` and `bin/release/`, each with `libjmap_client.so.0.2`, `libjmap_client.so` (symlink), `libjmap_client.a`, `allowlist.txt` and `nimcache/`. `just build` fills the first and `just build-release` the second. Nothing is written to `bin/` directly any more |
| Version script | Generated by the build script from the nimble version. Not committed |
| Second Nim library | `ctests/support/otherlib.nim`, built into `bin/<flavour>/other/` |
| Test flavour | Root module `tests/mcabi_testlib.nim`; library `libjmap_client_test`, built into `bin/<flavour>/test/` |
| Guard | Two templates in `src/jmap_client.nim`: `guardStarted(absent)` and `guardStartedVoid()` |
| Fatal-hook installer | Handed to C as a function pointer through `jmc_enter`. No internal `exportc`, so H18 keeps its rule that every `exportc` under `src/` is in the header |
| `DT_NEEDED` list | `tests/wire_contract/dt-needed.txt`, one line per `uname -m` value |
| C standard for new C | `-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror -fsanitize=address,undefined -pthread`. The existing canned suite keeps its `-std=c99` line |

Two facts measured while planning (2026-12-03, aarch64, throwaway probe):

- The pipeline of spec §5.6 works on the real library. The localised
  object defines exactly the header's functions; the shared library has
  `DT_NEEDED` `libc.so.6` only and links with `-Wl,--no-undefined` and no
  `-l` flag. H20 passes unchanged under `--app:staticlib`.
- The 3 allocations the client lifecycle test leaves (48, 2,056 and 48
  bytes) come from `std/httpclient.getDefaultSSL`, which stores a
  `std/net.newContext` result in a thread-local variable that nothing
  ever destroys. jmap's code can avoid it: Task 6 has the built-in
  transport create and destroy its own context.

## File Structure

| Path | Responsibility |
|---|---|
| `src/jmap_client/internal/jmc_runtime.c` | Allocator table and five trampolines, fatal handler, once-only start, lifecycle state, libc `free` helper |
| `src/jmap_client/internal/jmc_runtime.h` | Prototypes of the `jmc_*` functions, for the unit test |
| `src/jmap_client/internal/jmc_redirect.h` | Forced include: rewrites the five allocation calls to trampolines |
| `src/jmap_client/internal/runtime.nim` | Nim binding of the runtime file, the fatal hooks, and stubs for builds without `-d:jmcRuntime` |
| `src/jmap_client.nim` | The guard, three new exports, `jmap_init`/`jmap_cleanup` removed |
| `src/jmap_client/internal/transport.nim` | Built-in transport owns its TLS context |
| `include/jmap_client.h` | Two types, three functions, lifecycle prose, version 0.2.0 |
| `scripts/render_c_header.nim` | Parser gains struct typedefs and a function-name listing |
| `scripts/build_library.sh` | The one build pipeline (spec §5.6) |
| `scripts/binary_gates.sh` | The binary gates of spec §7.3, one subcommand each |
| `tests/lint/h18_c_header_inventory.nim` | Gains the guard check |
| `tests/lint/h21_version_agreement.nim` | Version agreement lint |
| `tests/lint/h22_banned_imports.nim` | Banned standard-module imports under `src/` |
| `tests/mcabi_testlib.nim` | Test flavour root: three `jmap_test_*` exports |
| `ctests/support/` | `child.h` (fork harness), `hooks.h` (allocator hooks), `workload.h` (canned workload), `jmap_test.h`, `test-allowlist.txt`, `otherlib.nim` |
| `ctests/unit/u01_runtime.c` | Unit test of the runtime file alone |
| `ctests/hygiene/` | Run-time tests against the shipped library (spec §7.1) |
| `ctests/flavour/` | Run-time tests against the test flavour (spec §7.2) |
| `ctests/links/` | Two-library, plugin and static-link tests (spec §7.3) |

## Review Focus

Conditions the spec implies but its test tables do not exercise. Each has
a test in the task named.

1. **An exported function without the guard.** Called first, or after
   cleanup, it reads runtime state that does not exist. Expected: every
   function outside the five non-starting ones begins with the guard.
   Pinned by the H18 guard check (Task 4, Step 7).
2. **A Nim consumer builds their own shared library around
   `import jmap_client`.** Expected: it links as it does today, without
   the runtime file. Pinned by `lint-runtime-define` (Task 4, Step 12).
3. **The host's `realloc_fn` returns NULL.** Expected: the fatal
   handler with `out of memory`, then `abort()`; never a NULL
   dereference. Pinned in `h05_oom.c` (Task 7, Step 7).
4. **A call after cleanup with a handle that was never freed.**
   Expected: accessors return their absent value without reading the
   handle, and `_free` does nothing. Pinned in `h02_cleanup.c` (Task 4,
   Step 3).
5. **Two threads race the same setter.** Expected: exactly one call
   returns `JMAP_OK`, for the allocator and for the fatal handler.
   Pinned in `u01_runtime.c` (Task 2, Step 2) and `h03_setter_rules.c`
   (Task 4, Step 3).

---

### Task 1: Header parser accepts a struct with members

`jmap_allocator_t` is the header's first struct with a body. The shared
parser accepts only opaque and callback typedefs, and splits statements
on every `;`, including those inside braces.

**Files:**
- Modify: `scripts/render_c_header.nim`
- Create: `tests/unit/tc_header_parser.nim`

**Interfaces:**
- Produces: `parseHeader` accepts
  `typedef struct <tag> { <members> } <name>;` and returns
  `Declaration(section: secTypes, name: <name>, lines: …)`. The first
  line is `typedef struct <tag> <name>`. Each member follows, indented
  two spaces: a data member as `<type> <name>`, a function-pointer
  member as `<return type> (*<name>)(<parameter types>)`. Member names
  are kept, because C callers write them in initialisers.
- Produces: `func functionNames*(declarations: seq[Declaration]): seq[string]`,
  in header order.
- Produces: `nim r scripts/render_c_header.nim --function-names` prints
  one function name per line and exits non-zero if there are none. With
  no argument the program renders as it does today.

- [ ] **Step 1: Write the failing test** in `tests/unit/tc_header_parser.nim`

```nim
import ../../scripts/render_c_header

block structTypedefWithMembers:
  let decls = parseHeader(
    """
#ifndef X_H
#define X_H
typedef struct jmap_allocator_t {
  void *(*malloc_fn)(void *userdata, size_t size);
  void (*free_fn)(void *userdata, void *ptr);
  void *userdata;
} jmap_allocator_t;
int after(void);
#endif
"""
  )
  doAssert decls.len == 2
  doAssert decls[0].section == secTypes
  doAssert decls[0].name == "jmap_allocator_t"
  doAssert decls[0].lines ==
    @[
      "typedef struct jmap_allocator_t jmap_allocator_t",
      "  void * (*malloc_fn)(void *, size_t)",
      "  void (*free_fn)(void *, void *)",
      "  void * userdata",
    ]
  doAssert functionNames(decls) == @["after"]
```

- [ ] **Step 2: Run it and see it fail**

Run: `just test-file tests/unit/tc_header_parser.nim`
Expected: FAIL; the parser aborts with `not a callback typedef`.

- [ ] **Step 3: Implement.** Split statements on `;` at brace depth 0
  only. Add the struct-with-body shape to `parseStatement`. Add
  `functionNames` and the `--function-names` mode. Anything the parser
  does not recognise still aborts.

- [ ] **Step 4: Run the test and the three header gates**

Run: `just test-file tests/unit/tc_header_parser.nim && just lint-c-header lint-c-header-snapshot lint-c-header-types`
Expected: PASS; the snapshot is unchanged.
Run: `nim r --hints:off --warnings:off scripts/render_c_header.nim --function-names | wc -l`
Expected: `102`.

- [ ] **Step 5: Commit** — `scripts/render_c_header: parse struct typedefs and list functions`

---

### Task 2: The runtime file

Everything that must work before the Nim runtime exists, written and
tested in C alone. No Nim build uses it yet.

**Files:**
- Create: `src/jmap_client/internal/jmc_runtime.c`, `jmc_runtime.h`, `jmc_redirect.h`
- Create: `ctests/support/child.h`, `ctests/support/hooks.h`, `ctests/unit/u01_runtime.c`
- Modify: `include/jmap_client.h` (two typedefs), `tests/wire_contract/c-header.txt` (regenerated)
- Modify: `justfile` (`c_sources`, new recipe `test-c-unit`, `ci`), `.github/workflows/ci.yml`

**Interfaces:**
- Produces, in `include/jmap_client.h`, placed after `jmap_status`
  (declarations exactly as spec §5.3; a short comment each for now, the
  contracts arrive with the functions in Tasks 4, 6 and 7):

```c
typedef struct jmap_allocator_t {
  void *(*malloc_fn)(void *userdata, size_t size);
  void *(*realloc_fn)(void *userdata, void *ptr, size_t size);
  void (*free_fn)(void *userdata, void *ptr);
  void *userdata;
} jmap_allocator_t;

typedef void (*jmap_fatal_fn_t)(void *userdata, const char *reason);
```

- Produces, in `jmc_runtime.h` (includes `jmap_client.h` for the types
  and the status):

```c
int jmc_enter(void);              /* 1: started, starting on the first call; 0: finalised */
void jmc_global_cleanup(void);
int jmc_init_count(void);         /* times the initialiser ran; never starts the runtime */
jmap_status jmc_set_allocator(const jmap_allocator_t *allocator);
jmap_status jmc_set_fatal_handler(jmap_fatal_fn_t handler, void *userdata);
_Noreturn void jmc_fatal(const char *reason);
void jmc_libc_free(void *ptr);    /* libc's real free, whatever is installed */
extern void jmcNimMain(void);            /* from the Nim build */
extern void jmcNimDestroyGlobals(void);  /* from the Nim build */
```

- Produces, in `jmc_redirect.h`: prototypes of `jmc_malloc`,
  `jmc_calloc`, `jmc_realloc`, `jmc_free`, `jmc_strdup`, and the five
  function-like macros, skipped when `JMC_RUNTIME_FILE` is defined. Same
  shape as `redirect.h` in doc 19 S1a.
- Produces, in `ctests/support/child.h`:

```c
typedef struct {
  int exit_code;       /* -1 when the child died from a signal */
  int term_signal;     /* 0 when the child exited */
  size_t stderr_bytes; /* everything the child wrote to fd 2 */
  char marker[64];     /* what the child wrote to marker_fd, NUL-terminated */
} child_result;
child_result child_run(void (*body)(int marker_fd));
```

  `child_run` forks; the child points fd 2 at a pipe, runs `body`, then
  calls `_exit(0)`. The parent drains both pipes before `waitpid`.
- Produces, in `ctests/support/hooks.h`: `hooks_counting` — a
  `jmap_allocator_t` whose hooks count calls and record each size, fill
  every returned block with `0xA5`, and forward to libc. Task 6 adds the
  pointer-tracking table to this file.

**Behaviour to implement** (spec §5.2, §5.4, §5.5; doc 19 S1a
"Trampoline semantics" and S1b recipe):

- Lifecycle state is one atomic: Unstarted, Started, Finalised.
  `jmc_enter` returns 0 if Finalised; otherwise runs the initialiser
  through `pthread_once` and returns 1. The initialiser seals the
  allocator table, runs `jmcNimMain`, marks Started and increments the
  init count. Keep the once primitive behind one static function, so a
  later Windows port replaces one function.
- `jmc_global_cleanup`: from Unstarted, seal the table and go to
  Finalised without running `jmcNimMain`. From Started, call
  `jmcNimDestroyGlobals` and go to Finalised. From Finalised, nothing.
- `jmc_set_allocator` succeeds at most once per process and only while
  Unstarted. NULL, a NULL function member, a second call, or any call
  after the start or after cleanup returns `JMAP_E_MISUSE` and changes
  nothing. A NULL `userdata` is fine. The table is copied. A set racing
  the first `jmc_enter` either wins entirely or loses with
  `JMAP_E_MISUSE` (the three-state compare-and-swap of doc 19 S1a).
- `jmc_set_fatal_handler` succeeds at most once, in any state. NULL or
  a second call is `JMAP_E_MISUSE`. Handler and userdata are published
  together.
- `jmc_fatal` runs the handler only if one is set and no fatal is
  already in progress, then calls `abort()`.

- [ ] **Step 1: Write `ctests/support/child.h` and `hooks.h`**

- [ ] **Step 2: Write the failing unit test** `ctests/unit/u01_runtime.c`.
  It defines `jmcNimMain` and `jmcNimDestroyGlobals` as stubs that count
  their calls. Each case runs through `child_run`, because the state is
  per process. Cases and assertions:

| Case | Assertions |
|---|---|
| `no_hooks_is_libc` | `jmc_malloc(0)` is non-NULL; `jmc_free(NULL)` returns; `jmc_strdup("abc")` compares equal to `"abc"` |
| `malloc_zero_asks_for_one` | with `hooks_counting` installed, `jmc_malloc(0)` makes 1 `malloc_fn` call of size 1 |
| `calloc_overflow` | `jmc_calloc(SIZE_MAX / 2, 4) == NULL` with 0 `malloc_fn` calls |
| `calloc_zeroes` | `jmc_calloc(16, 8)` makes exactly 1 `malloc_fn` call of size 128 and all 128 bytes are 0, though the hook filled them with `0xA5` |
| `calloc_zero_count` | `jmc_calloc(0, 8)` is non-NULL through a size-1 call |
| `realloc_edges` | `jmc_realloc(NULL, 32)` makes a `malloc_fn` call and no `realloc_fn` call; `jmc_realloc(p, 0)` makes one `free_fn` call and returns NULL |
| `free_null_skips_hook` | `jmc_free(NULL)` makes 0 `free_fn` calls |
| `allocator_set_once` | NULL → `JMAP_E_MISUSE`; a table with each function member NULL in turn → `JMAP_E_MISUSE`; a valid table with NULL `userdata` → `JMAP_OK`; a second valid table → `JMAP_E_MISUSE`, and the next `jmc_malloc` still reaches the first table |
| `allocator_after_start` | `jmc_enter() == 1`, then `jmc_set_allocator(&valid) == JMAP_E_MISUSE` |
| `enter_starts_once` | `jmc_init_count() == 0`; two `jmc_enter()` calls both return 1; `jmc_init_count() == 1`; the `jmcNimMain` stub ran once |
| `enter_once_under_race` | 64 threads behind a `pthread_barrier_t` call `jmc_enter()`; all return 1; `jmc_init_count() == 1` |
| `cleanup_from_unstarted` | `jmc_global_cleanup()`; `jmc_enter() == 0`; the `jmcNimMain` stub ran 0 times; `jmc_set_allocator(&valid) == JMAP_E_MISUSE` |
| `cleanup_from_started` | enter, cleanup, cleanup: the `jmcNimDestroyGlobals` stub ran once; `jmc_enter() == 0` |
| `fatal_set_once` | NULL → `JMAP_E_MISUSE`; a handler → `JMAP_OK`; a second → `JMAP_E_MISUSE`; a set after `jmc_enter()` in a fresh child → `JMAP_OK` |
| `fatal_calls_handler_then_aborts` | the handler writes its `reason` to `marker_fd`; `jmc_fatal("out of memory")` gives `term_signal == SIGABRT`, `marker` equal to `out of memory`, `stderr_bytes == 0` |
| `fatal_without_handler` | `term_signal == SIGABRT`, empty `marker`, `stderr_bytes == 0` |
| `fatal_inside_handler` | a handler that writes one byte and then calls `jmc_fatal` again: `marker` holds exactly one byte, `term_signal == SIGABRT` |
| `setter_races` (Review Focus 5) | two threads behind a barrier call `jmc_set_allocator` with valid tables: exactly one `JMAP_OK`. The same for `jmc_set_fatal_handler`. Repeat in 50 children |
| `set_races_first_enter` | one thread calls `jmc_set_allocator`, another `jmc_enter`; afterwards `jmc_malloc(8)` reaches the hook if and only if the set returned `JMAP_OK`. Repeat in 50 children |

- [ ] **Step 3: Add the `test-c-unit` recipe and see it fail**

```bash
gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror \
    -fsanitize=address,undefined -pthread -DJMC_RUNTIME_FILE \
    -Iinclude -Isrc/jmap_client/internal -Ictests/support \
    ctests/unit/u01_runtime.c src/jmap_client/internal/jmc_runtime.c \
    -o /tmp/jmc_u01_runtime && /tmp/jmc_u01_runtime
```

Run: `just test-c-unit`
Expected: FAIL; `jmc_runtime.c` does not exist.

- [ ] **Step 4: Add the two typedefs to `include/jmap_client.h`**, then
  run `just snapshot-c-header` and review the diff: two new lines in
  `## types`, nothing else.

- [ ] **Step 5: Write `jmc_redirect.h`, `jmc_runtime.h`, `jmc_runtime.c`**

- [ ] **Step 6: Run the unit test**

Run: `just test-c-unit`
Expected: PASS, every case named, no sanitizer report.

- [ ] **Step 7: Show three mutants failing.** Copy `jmc_runtime.c`
  aside first. For each mutant, edit the file, run `just test-c-unit`,
  save the output, then restore the copy:
  1. overflow check removed from `jmc_calloc` → `calloc_overflow` fails
  2. zeroing removed from `jmc_calloc` → `calloc_zeroes` fails
  3. a plain flag in place of the once primitive → `enter_once_under_race`
     fails (run it up to 20 times if needed).

- [ ] **Step 8: Wire and commit.** Add
  `src/jmap_client/internal/*.c`, `src/jmap_client/internal/*.h`,
  `ctests/support/*.h` and `ctests/unit/*.c` to `c_sources`. Add `test-c-unit` to `ci` (after `build`) and a step to
  `ci.yml`. Run `just fmt-c-check reuse lint-c-header lint-c-header-snapshot lint-c-header-types test-c-unit`.
  Commit — `runtime: add the pre-start C runtime file and its unit test`.
  The pull request needs the `[C-ABI-CHANGE]` tag from here on.

---

### Task 3: One build pipeline, version 0.2.0, binary gates

Replace `--app:lib` with the pipeline of spec §5.6. The API is unchanged
in this task: `jmap_init` still exists, and the runtime file is not yet
compiled in.

**Files:**
- Create: `scripts/build_library.sh`, `scripts/binary_gates.sh`
- Create: `tests/lint/h21_version_agreement.nim`, `tests/wire_contract/dt-needed.txt`
- Create: `ctests/support/otherlib.nim`, `ctests/support/workload.h`, `ctests/links/l01_two_nim_libs.c`
- Modify: `justfile`, `.github/workflows/ci.yml`
- Modify: `jmap_client.nimble` (`version = "0.2.0"`), `include/jmap_client.h` (minor macro 2), `src/jmap_client.nim` (`jmap_version` returns `"0.2.0"`), `ctests/t01_init_version.c` (minor assertion 2), `tests/wire_contract/c-header.txt` (regenerated)
- Modify: `examples/jmap-c-cli/README.md` (version and paths)

The default `userAgent` string in `transport.nim`
(`jmap-client-nim/0.1.0`) is left alone: it is part of the Nim public
API snapshot, which phase 1 does not change, and phase 3 deletes it.

**Interfaces:**
- Produces: `scripts/build_library.sh <debug|release> <root.nim> <libname> <outdir> [extra-allowlist]`.
  Reads the Nim flags from the environment variable `JMC_NIM_FLAGS`
  (set by the justfile) and the tools from `CC`, `LD`, `OBJCOPY`, `AR`
  (defaults `gcc`, `ld`, `objcopy`, `ar`). Reads `MAJOR.MINOR` from
  `jmap_client.nimble`. Writes into `<outdir>`:
  `lib<libname>.a`, `lib<libname>.so.<MAJOR>.<MINOR>`, the symlink
  `lib<libname>.so`, `allowlist.txt` and `nimcache/`. Steps:
  1. `allowlist.txt` = `render_c_header.nim --function-names`, plus the
     lines of `extra-allowlist` if given. `test -s`.
  2. `nim c $JMC_NIM_FLAGS [-d:release] --nimcache:<outdir>/nimcache -o:<outdir>/raw.a <root.nim>`
  3. `ld -r --whole-archive raw.a -o prelinked.o`
  4. `objcopy --keep-global-symbols=allowlist.txt prelinked.o local.o`
  5. `ar rcs lib<libname>.a local.o` (remove any old archive first)
  6. `gcc -shared local.o -Wl,--version-script=<generated> -Wl,-soname,lib<libname>.so.<MAJOR>.<MINOR> -Wl,--no-undefined -Wl,--as-needed -o lib<libname>.so.<MAJOR>.<MINOR>`,
     where the generated script is `JMAP_<MAJOR>.<MINOR> { global: jmap_*; local: *; };`
- Produces: `scripts/binary_gates.sh <gate> <outdir> <libname>` with the
  gates `shared-exports`, `soname`, `dt-needed`, `archive-exports`
  (commands in doc 19 S8, "The gates"). `shared-exports` expects each
  allowlist name at `@@JMAP_<MAJOR>.<MINOR>` plus the node symbol
  itself. `dt-needed` compares against the line of
  `tests/wire_contract/dt-needed.txt` whose first field is `uname -m`,
  and prints the observed list when it differs.
- Produces: justfile variable `lib_flags`, the one definition H20 and
  the build share. In this task:
  `--app:staticlib --noMain -d:useMalloc -d:ssl --passC:-fPIC`.
- Produces: recipes `build` (→ `bin/debug`), `build-release`
  (→ `bin/release`), `build-otherlib flavour` (→ `bin/<flavour>/other/libother.so`
  from `--app:lib`, and `libother.a` from
  `--app:staticlib --noMain --passC:-fPIC`), `lint-binary flavour`,
  `lint-version`, `test-c flavour`, `test-c-links flavour`. Every recipe
  that takes `flavour` defaults to `debug` and depends on that flavour's
  build. `build-c-bench` links against `bin/debug`.
- Produces: `ctests/support/otherlib.nim`, the library of doc 19 S8:
  `other_answer(): cint` returns 7, through a `{.threadvar.}` and a
  `newString`.
- Produces: `ctests/support/workload.h`:
  `static inline int canned_workload(void)` — builds a canned transport,
  creates a client on it, reads the primary account as
  `ctests/t04_accounts.c` does, frees both, and returns 0 on success.
  Built on `canned.h`.
- Produces: `tests/wire_contract/dt-needed.txt`:

  ```
  aarch64 libc.so.6
  x86_64 libc.so.6
  ```

  The aarch64 line is measured. The x86-64 line is the expectation that
  follows from linking with `--no-undefined` and no `-l` flag; Task 10
  confirms it on CI.

- [ ] **Step 1: Write `otherlib.nim`, `workload.h` and the failing link test** `ctests/links/l01_two_nim_libs.c`

```c
int main(void) {
#ifdef OTHER_NEEDS_NIMMAIN /* the static otherlib is built --noMain */
  NimMain();
#endif
  assert(jmap_init() == JMAP_OK); /* removed in Task 4 */
  assert(canned_workload() == 0);
  assert(other_answer() == 7);
  assert(canned_workload() == 0);
  printf("l01 ok\n");
  return 0;
}
```

- [ ] **Step 2: See it fail against today's build.** Run the current
  `just build` (still `--app:lib` at this point), build `libother.so`
  and `libother.a` by hand, then link `l01` four ways: shared
  with `-ljmap_client -lother`, shared with `-lother -ljmap_client`, and
  against a plain `nim c --app:staticlib` archive of `src/jmap_client.nim`
  in both orders.
  Expected: at least one shared order fails at run time, because both
  libraries export `NimMain`; both static orders fail to link with
  multiple definitions. Save all four outputs. If both shared orders
  happen to pass, record that and rely on the exports gate of Step 4 as
  the failing evidence for the shared form.

- [ ] **Step 3: Bump the version in its four places** (nimble, header
  macro, `jmap_version`, `t01`'s assertion), then
  `just snapshot-c-header` and review: one macro line changes.

- [ ] **Step 4: Write `binary_gates.sh` and see the gates fail on
  today's library.** Point `shared-exports` and `soname` at the existing
  `bin/libjmap_client.so`.
  Expected: `shared-exports` reports 28 names that are not in the
  allowlist; `soname` finds none.

- [ ] **Step 5: Write `build_library.sh` and the recipes.** Update
  `lint-c-header-types` to read `lib_flags`. Update `clean` if it needs
  it. Remove `shared_lib_flags`.

- [ ] **Step 6: Build both flavours and run the gates**

Run: `just build build-release && just lint-binary debug && just lint-binary release`
Expected: PASS. On failure of `dt-needed`, read the printed list and
decide whether the dependency is right before touching the file.

- [ ] **Step 7: Run the link test and the canned suite, both flavours**

Run: `just test-c-links debug && just test-c-links release && just test-c debug && just test-c release`
Expected: `l01 ok` four times per flavour (shared and static, both
orders); `All C compliance tests passed` twice.

- [ ] **Step 8: Write H21 and see it fail, then pass.**
  `nim r tests/lint/h21_version_agreement.nim <outdir>` compares five
  values: the nimble `version`; the three header macros (through
  `parseHeader`); the string `jmap_version()` returns, read by loading
  `<outdir>/libjmap_client.so` with `std/dynlib`; the SONAME from
  `readelf -d`; the version node from `nm -D`. It fails naming the first
  pair that disagrees, and fails if any value cannot be read.
  Red: temporarily set the header's minor macro to 3 → `lint-version`
  fails naming the header and the nimble file. Revert → PASS.

- [ ] **Step 9: Wire and commit.** In `ci` and `ci.yml`: `build`,
  `build-release`, `lint-binary` for both, `lint-version`, the three
  header gates, `test-c` for both, `test-c-links` for both,
  `build-c-bench`. Run `just ci`.
  Commit — `build: make the library from one localised object`.

---

### Task 4: Lazy start

The first call starts the runtime. `jmap_init` and `jmap_cleanup` go.

**Files:**
- Create: `src/jmap_client/internal/runtime.nim`
- Create: `ctests/hygiene/h01_first_call_race.c`, `h02_cleanup.c`, `h03_setter_rules.c`
- Modify: `src/jmap_client.nim`, `include/jmap_client.h`, `tests/wire_contract/c-header.txt` (regenerated)
- Modify: `tests/lint/h18_c_header_inventory.nim` (guard check)
- Modify: every `ctests/t*.c`, `ctests/links/l01_two_nim_libs.c`, `examples/jmap-c-cli/jmap_c_cli.c`
- Rename: `ctests/t01_init_version.c` → `ctests/t01_version.c`
- Modify: `justfile` (`lib_flags`, `test-c-hygiene flavour`, `lint-runtime-define`, `ci`), `.github/workflows/ci.yml`

**Interfaces:**
- Consumes: Task 2's `jmc_enter`, `jmc_global_cleanup`,
  `jmc_set_allocator`, `jmc_set_fatal_handler`.
- Produces: `lib_flags` becomes
  `--app:staticlib --noMain --nimMainPrefix:jmc -d:jmcRuntime -d:useMalloc -d:ssl --passC:-fPIC --passC:-I<repo>/include`
  (absolute path through `justfile_directory()`).
- Produces, in `runtime.nim`:

```nim
type
  RuntimeState* = enum
    rsStarted
    rsFinalised

  FatalHandler* = proc(userdata: pointer, reason: cstring) {.cdecl, raises: [].}

proc enterLibrary*(): RuntimeState
proc setAllocator*(table: pointer): cint
proc setFatalHandler*(handler: FatalHandler, userdata: pointer): cint
proc globalCleanup*()
```

  Under `-d:jmcRuntime` the module compiles the C file with
  `{.compile("jmc_runtime.c", "-DJMC_RUNTIME_FILE").}` and each proc
  forwards to its `jmc_*` function. Without it, `enterLibrary` returns
  `rsStarted` (an executable's own `main` has started the runtime),
  both setters return 5, and `globalCleanup` does nothing. `jmcRuntime`
  without `library` is a compile-time `{.error.}`. None of these procs
  may allocate or touch a Nim global: they run before `jmcNimMain`.
- Produces, in `src/jmap_client.nim`:

```nim
template guardStarted(absent: untyped) =
  if enterLibrary() == rsFinalised:
    return absent

template guardStartedVoid() =
  if enterLibrary() == rsFinalised:
    return

proc jmapGlobalSetAllocator(allocator: pointer): cint
  {.exportc: "jmap_global_set_allocator", dynlib, cdecl, raises: [].}
proc jmapGlobalSetFatalHandler(handler: FatalHandler, userdata: pointer): cint
  {.exportc: "jmap_global_set_fatal_handler", dynlib, cdecl, raises: [].}
proc jmapGlobalCleanup() {.exportc: "jmap_global_cleanup", dynlib, cdecl, raises: [].}
```

- Produces: the five **non-starting** functions are `jmap_version`,
  `jmap_strerror`, `jmap_global_set_allocator`,
  `jmap_global_set_fatal_handler`, `jmap_global_cleanup`. The other 98
  exports each begin with the guard. `absent` is
  `asCint(jsMisuse)` for a function that returns a status, and for every
  other function the value it already returns for a NULL handle.
- Produces: the header declares 103 functions.

- [ ] **Step 1: Drop the init ritual from the consumers.** Remove every
  `jmap_init()` and `jmap_cleanup()` call from `ctests/t*.c`, `l01` and
  the C bench. In `t02`, delete the "before `jmap_init`" block. Rewrite
  `t01` as `t01_version.c`: the ordinal and version static assertions,
  the `jmap_strerror` loop, and the `jmap_version()` comparison; nothing
  else.

- [ ] **Step 2: See the canned suite fail**

Run: `just test-c debug`
Expected: compile errors are gone (no test names `jmap_init`), and `t02`
onwards abort on an assertion, because every call answers
`JMAP_E_MISUSE` without the latch. Save the output.

- [ ] **Step 3: Write the three hygiene tests**

`h01_first_call_race.c`: 64 threads wait on a `pthread_barrier_t`; each
then calls `canned_workload()`. All 64 return 0. The recipe runs the
program 3 times.

`h02_cleanup.c`, each case through `child_run`, each expecting
`exit_code == 0` and `stderr_bytes == 0`:

| Case | Assertions |
|---|---|
| `cleanup_twice` | workload, `jmap_global_cleanup()` twice |
| `cleanup_before_use` | `jmap_global_cleanup()`; then `jmap_transport_new(canned_send, canned_close, &st, &t) == JMAP_E_MISUSE` and `t` is still NULL |
| `status_call_after_cleanup` | workload, cleanup, then `jmap_client_new("https://example.invalid/jmap", "u", "p", NULL, &c) == JMAP_E_MISUSE` |
| `static_reads_after_cleanup` | after cleanup, `jmap_version()` and `jmap_strerror(JMAP_OK)` still answer |
| `live_handle_after_cleanup` (Review Focus 4) | create a client and do not free it; cleanup; `strcmp(jmap_errmsg(c), jmap_errmsg(NULL)) == 0`; `jmap_client_free(c)` returns |

`h03_setter_rules.c`, each case through `child_run`:

| Case | Assertions |
|---|---|
| `allocator_null` | `jmap_global_set_allocator(NULL) == JMAP_E_MISUSE` |
| `allocator_null_member` | each function member NULL in turn → `JMAP_E_MISUSE` |
| `allocator_twice` | `JMAP_OK`, then `JMAP_E_MISUSE` |
| `allocator_after_first_use` | workload, then `JMAP_E_MISUSE` |
| `allocator_after_cleanup` | cleanup, then `JMAP_E_MISUSE` |
| `allocator_after_static_reads` | `jmap_version()`, `jmap_strerror(JMAP_OK)`, then `JMAP_OK` |
| `fatal_null` | `jmap_global_set_fatal_handler(NULL, NULL) == JMAP_E_MISUSE` |
| `fatal_twice` | `JMAP_OK`, then `JMAP_E_MISUSE` |
| `fatal_after_first_use` | workload, then `JMAP_OK` |
| `setters_race` (Review Focus 5) | two threads behind a barrier call the same setter: exactly one `JMAP_OK`; for both setters |

- [ ] **Step 4: Add `test-c-hygiene flavour` and see the three fail**

Run: `just test-c-hygiene debug`
Expected: `h02` and `h03` fail to compile, because the three new
functions are not declared; `h01` fails at run time on
`JMAP_E_MISUSE`.

- [ ] **Step 5: Edit the header.** Remove `jmap_init`, `jmap_cleanup`
  and every sentence that names them (9 mentions). Add the three
  declarations with the lifecycle contract of spec §5.2 and the setter
  rules of §5.4 and §5.5: when each may be called, what it returns, that
  every handle must be freed before `jmap_global_cleanup()`, that no call
  may follow it, and that it must not run while another thread is inside
  the library. Rewrite the opening comment: no init call; the first call
  starts the library; `jmap_version()` and `jmap_strerror()` never do.
  Follow doc 18 §7.8. Leave allocator coverage and fatal semantics to
  Tasks 6 and 7.

- [ ] **Step 6: Write `runtime.nim`; rewrite the top of the L5 section.**
  Delete `l5Initialised`, the `NimMain` and `NimDestroyGlobals` imports,
  `jmapInit` and `jmapCleanup`. Add the two templates and the three
  exports. Replace each of the 32 `l5Initialised` checks with the guard
  (a combined check such as `not l5Initialised or update.isNil` becomes
  the guard followed by the remaining condition). Add the guard as the
  first statement of the other 66. If nimalyzer's complexity rule then
  rejects a proc, split the proc; do not suppress the rule. Rewrite the
  section's opening comment.

- [ ] **Step 7: Add the guard check to H18 and see it work.** For every
  `exportc` it already finds, read the proc body that follows the
  pragma: skip doc-comment lines; the first statement must be
  `guardStarted(` or `guardStartedVoid()`, except in the five
  non-starting functions, where neither may appear at all. Report under
  a new heading `GUARD`.
  Red: delete the guard from `jmapClientFree` locally →
  `just lint-c-header` fails naming `jmap_client_free`. Restore → PASS.

- [ ] **Step 8: Regenerate the snapshot**

Run: `just snapshot-c-header`
Expected diff: `jmap_init` and `jmap_cleanup` gone, three functions
added.

- [ ] **Step 9: Build and run everything this task touches**

Run: `just build build-release && just lint-c-header lint-c-header-snapshot lint-c-header-types lint-module-paths lint-public-api lint-h12-no-test-backdoors analyse`
Expected: PASS; no snapshot other than `c-header.txt` changes.
Run: `for f in debug release; do just lint-binary $f && just test-c $f && just test-c-hygiene $f && just test-c-links $f; done`
Expected: PASS. `shared-exports` now sees 103 names.

- [ ] **Step 10: Run the Nim suite**

Run: `just test`
Expected: PASS. Testament builds executables, which take the stub
branch of `runtime.nim`.

- [ ] **Step 11: Rebuild the bench**

Run: `just build-c-bench`
Expected: `Built: bin/jmap-c-cli`.

- [ ] **Step 12: Add `lint-runtime-define` (Review Focus 2).** Two
  checks: `nim c --app:lib -d:ssl --nimcache:<tmp> -o:<tmp>/consumer.so src/jmap_client.nim`
  links, and `nim check -d:jmcRuntime src/jmap_client.nim` fails with the
  `{.error.}` text of `runtime.nim`. The recipe greps for that text, so
  an unrelated failure does not pass it.

- [ ] **Step 13: Wire and commit.** Add `test-c-hygiene` (both
  flavours) and `lint-runtime-define` to `ci` and `ci.yml`. Run `just ci`.
  Commit — `c-abi: start the runtime on the first call`.

---

### Task 5: The test flavour, and proof the initialiser runs once

**Files:**
- Create: `tests/mcabi_testlib.nim`, `ctests/support/jmap_test.h`, `ctests/support/test-allowlist.txt`, `ctests/flavour/f01_init_once.c`
- Modify: `justfile` (`build-test-flavour flavour`, `test-c-flavour flavour`, `ci`), `.github/workflows/ci.yml`

**Interfaces:**
- Consumes: `build_library.sh`'s `extra-allowlist` argument;
  `jmc_init_count` (Task 2).
- Produces: `tests/mcabi_testlib.nim` imports `jmap_client` and adds

```nim
proc jmapTestInitCount(): cint {.exportc: "jmap_test_init_count", dynlib, cdecl, raises: [].}
```

  which returns `jmc_init_count()` (declared in this module with
  `importc`) and never starts the runtime.
- Produces: `ctests/support/jmap_test.h` declares
  `int jmap_test_init_count(void);`. `test-allowlist.txt` lists the
  `jmap_test_*` names, one per line. Task 7 adds two more to both.
- Produces: `just build-test-flavour <flavour>` →
  `bin/<flavour>/test/libjmap_client_test.so.0.2` and its symlink, with
  `lib_flags`, root `tests/mcabi_testlib.nim`, libname
  `jmap_client_test`. `just test-c-flavour <flavour>` builds every
  `ctests/flavour/f*.c` against it. The recipe also runs
  `binary_gates.sh shared-exports` on the test flavour, so its exports
  are exactly the header's 103 plus the test list.

- [ ] **Step 1: Write the failing test** `ctests/flavour/f01_init_once.c`

```c
assert(jmap_test_init_count() == 0);
/* 64 threads behind a pthread_barrier_t each call canned_workload() */
for (int i = 0; i < 64; i++) assert(results[i] == 0);
assert(jmap_test_init_count() == 1);
```

- [ ] **Step 2: See it fail**

Run: `just test-c-flavour debug`
Expected: FAIL; no test flavour exists.

- [ ] **Step 3: Write the module, the header, the allowlist and the two recipes**

- [ ] **Step 4: Run it, both flavours, 3 times each**

Run: `just test-c-flavour debug && just test-c-flavour release`
Expected: PASS.

- [ ] **Step 5: Show the race mutant failing on the real library.**
  Locally replace the once primitive in `jmc_runtime.c` with a plain
  flag, rebuild the test flavour, run `f01` up to 20 times.
  Expected: a count above 1, or a crash. Save the output; revert.

- [ ] **Step 6: Confirm the lints do not see the test exports**

Run: `just lint-c-header lint-h12-no-test-backdoors lint-internal-boundary && just lint-binary debug`
Expected: PASS; the shipped library still exports 103 names.

- [ ] **Step 7: Wire and commit.** `ci` and `ci.yml` build and run the
  test flavour in both flavours.
  Commit — `ctests: add a test flavour and prove single initialisation`.

---

### Task 6: The allocator

**Files:**
- Modify: `justfile` (`lib_flags`, `test-c-hooks flavour`, `lint-banned-imports`, `ci`), `.github/workflows/ci.yml`
- Modify: `src/jmap_client/internal/runtime.nim`, `src/jmap_client.nim`, `src/jmap_client/internal/transport.nim`
- Modify: `include/jmap_client.h` (allocator contract prose)
- Modify: `scripts/binary_gates.sh` (`alloc-escapes`, `foreign-free`), `ctests/support/hooks.h`
- Create: `ctests/hygiene/hooks_main.c`, `ctests/hygiene/h04_hooks_threads.c`, `tests/lint/h22_banned_imports.nim`

**Interfaces:**
- Produces: `lib_flags` gains
  `--passC:"-include <repo>/src/jmap_client/internal/jmc_redirect.h"`.
- Produces: `proc libcFree*(p: pointer)` in `runtime.nim`:
  `jmc_libc_free` under `-d:jmcRuntime`, libc `free` otherwise. It
  replaces `cFree` in `src/jmap_client.nim`.
- Produces, in `hooks.h`: `hooks_tracking` — a `jmap_allocator_t` over a
  mutex-protected table of live pointers. `malloc_fn` and `realloc_fn`
  record what they return and fill new bytes with `0xA5`; `free_fn` and
  `realloc_fn` count a **foreign pointer** when handed one that is not in
  the table. Accessors: `hooks_calls()`, `hooks_foreign()`,
  `hooks_outstanding()`.
- Produces: gates `alloc-escapes` (no object under
  `<outdir>/nimcache/` except the runtime file's references any of the
  12 banned names) and `foreign-free` (no object references any of the
  8 producer names), both by `nm -u` per object.
- Produces: `just lint-banned-imports` → `tests/lint/h22_banned_imports.nim`,
  which fails on a direct import, under `src/`, of `std/os`,
  `std/osproc`, `std/dirs`, `std/files`, `std/paths`, `std/tempfiles` or
  `std/posix`, in any spelling (`import os`, `std/[a, os]`, `from … import`).

- [ ] **Step 1: Write `hooks_main.c` and the `test-c-hooks` recipe.**
  `hooks_main.c` has the real `main`: install `hooks_tracking`, call
  `canned_main()`, call `jmap_global_cleanup()`, then assert in this
  order and print each number:

```c
assert(hooks_calls() > 0);        /* the hooks see allocations at all */
assert(hooks_foreign() == 0);     /* never a pointer the hooks did not return */
assert(hooks_outstanding() == 0); /* hard gate: nothing is left */
```

  The recipe compiles `hooks_main.c` to an object on its own, compiles
  each `ctests/t*.c` with `-Dmain=canned_main`, and links the pair.
  (Passing `-Dmain=…` to one compile of both files renames both mains.)
  Every canned test is single-threaded, which is what makes the third
  assertion valid.

- [ ] **Step 2: See the first assertion fail**

Run: `just test-c-hooks debug`
Expected: FAIL on `hooks_calls() > 0` in every test: 0 calls. Also run
`scripts/binary_gates.sh alloc-escapes bin/debug jmap_client`; expected
FAIL naming the system object with `free malloc realloc`. Save both.

- [ ] **Step 3: Add the forced include to `lib_flags`; rebuild; see the
  second assertion fail**

Run: `just test-c-hooks debug`
Expected: `hooks_calls()` is now positive; tests that use a canned
transport fail on `hooks_foreign() == 0`, because the callback's
`strdup`ed bodies reach `free_fn`. Save the output.

- [ ] **Step 4: Route the callback bodies to libc.** Add `libcFree`,
  replace the two `cFree` calls and delete `cFree`.

Run: `just test-c-hooks debug`
Expected: only `t02_client_lifecycle` still fails, on
`hooks_outstanding() == 0`, with 3 outstanding.

- [ ] **Step 5: Give the built-in transport its own TLS context.** In
  `newHttpTransport`, under `when defined(ssl)`, create the context with
  `newContext(verifyMode = CVerifyPeer)` inside the existing `try`, pass
  it as `sslContext` to `newHttpClient`, and in the close closure call
  `destroyContext` on it after `httpClient.close()`. This is the context
  `std/httpclient` would otherwise create and keep in a thread-local
  variable for ever. Without `-d:ssl` the code is unchanged.

Run: `just test-c-hooks debug && just test-c-hooks release`
Expected: PASS for every canned test. If anything is still outstanding,
find its allocation site (print a backtrace from `hooks.h` for each
outstanding pointer). If jmap's code can release it, fix it. If it sits
in the Nim runtime or standard library out of jmap's reach, **stop and
bring it to the owner.**

- [ ] **Step 6: Write `h04_hooks_threads.c`.** `hooks_tracking`
  installed; 8 threads each run `canned_workload()` 50 times; join;
  `hooks_foreign() == 0`. No balance assertion (spec §7.1). Add it to
  `test-c-hygiene`; it runs under ASan with leak detection on.

Run: `just test-c-hygiene debug && just test-c-hygiene release`
Expected: PASS, no sanitizer report.

- [ ] **Step 7: Run the two object gates; add them to `lint-binary`**

Run: `just lint-binary debug && just lint-binary release`
Expected: PASS.

- [ ] **Step 8: Write H22 and see both foreign-free gates catch a
  planted call.** Locally add `import std/os` and a call to
  `expandFilename` in `src/jmap_client.nim`.
  Expected: `just lint-banned-imports` fails naming the file and module;
  after a rebuild, `foreign-free` fails naming `realpath`. Save both;
  revert.

- [ ] **Step 9: Finish the allocator's header text.** Add: what the
  hooks cover (every allocation made by this library's code and its
  language runtime; not the TLS library the built-in transport loads);
  that hooks never receive a zero size or a NULL pointer; and one
  sentence on `jmap_send_fn`: the library releases the buffers a callback
  returns with the C library's `free()`, whatever allocator is
  installed.

- [ ] **Step 10: Wire and commit.** `ci` and `ci.yml` gain
  `test-c-hooks` (both flavours) and `lint-banned-imports`. Run
  `just ci` (the `transport.nim` change must leave `just test` and the
  API snapshots untouched).
  Commit — `c-abi: route every allocation through the host's allocator`.

---

### Task 7: Fatal paths and signals

**Files:**
- Modify: `src/jmap_client/internal/jmc_runtime.c`, `jmc_runtime.h`, `ctests/unit/u01_runtime.c`
- Modify: `src/jmap_client/internal/runtime.nim`
- Modify: `justfile` (`lib_flags`), `scripts/build_library.sh` (release flags), `scripts/binary_gates.sh` (`no-call-depth`)
- Modify: `tests/mcabi_testlib.nim`, `ctests/support/jmap_test.h`, `ctests/support/test-allowlist.txt`
- Modify: `include/jmap_client.h` (fatal contract prose)
- Create: `ctests/hygiene/h05_oom.c`, `ctests/hygiene/h06_signals_stderr.c`, `ctests/flavour/f02_defect.c`, `ctests/flavour/f03_recursion.c`

**Interfaces:**
- Changes: `int jmc_enter(void)` becomes
  `int jmc_enter(void (*install_fatal_hooks)(void))`. The initialiser
  calls the installer after sealing the allocator table and before
  `jmcNimMain`. Sixty-four threads pass the pointer at once, so the
  hand-over must be race-free (a C11 atomic). `enterLibrary` passes
  `installFatalHooks`.
- Produces, in `runtime.nim` under `-d:jmcRuntime`, exactly as the
  doc 19 S1b recipe: `onOutOfMem` calls `jmc_fatal("out of memory")`,
  `onUnhandled` calls `jmc_fatal("internal bug check")`, and
  `installFatalHooks() {.cdecl, raises: [].}` assigns `outOfMemHook` and
  `unhandledExceptionHook`. The hook signatures must match `system.nim`:
  `{.nimcall, tags: [], gcsafe, raises: [].}`.
- Produces: `lib_flags` gains `-d:noSignalHandler`. Release builds add
  `-d:release --stackTrace:off`.
- Produces, in the test flavour (and `jmap_test.h`, `test-allowlist.txt`):

```c
void jmap_test_force_defect(void); /* starts the runtime, then indexes past the end of a seq */
int jmap_test_recurse(int depth);  /* starts the runtime; depth nested Nim calls; returns depth */
```

  Both call `enterLibrary()` first, through
  `import jmap_client/internal/runtime`.
- Produces: gate `no-call-depth <outdir>`: no symbol matching
  `callDepthLimitReached` in `nm` of `<outdir>/nimcache/@psystem.nim.c.o`.
  Fails if that object is missing.

**Signals and stderr (G2)**

- [ ] **Step 1: Write `h06_signals_stderr.c`.** In a `child_run` body:
  snapshot `sigaction` for every signal from 1 to `NSIG - 1` except
  `SIGKILL` and `SIGSTOP`, skipping numbers `sigaction` rejects; run
  `canned_workload()` twice; snapshot again; write each differing signal
  number to `marker_fd`. Compare `sa_handler`, `sa_flags`, and the mask
  with `sigismember` over every signal, never `memcmp`. The parent
  asserts an empty marker, `stderr_bytes == 0` and `exit_code == 0`.
  Two controls, selected at compile time, each built as its own program
  and kept in CI:
  - `-DCONTROL_OTHER_NIM`, linked with `bin/<flavour>/other/libother.a`:
    the child also calls otherlib's `NimMain()`. The parent asserts the
    marker is exactly the six signals 2, 4, 6, 8, 11, 13.
  - `-DCONTROL_STDERR`: the child writes 16 bytes to fd 2. The parent
    asserts `stderr_bytes == 16`.

- [ ] **Step 2: See it fail**

Run: `just test-c-hygiene debug`
Expected: the main program reports the six signals 2, 4, 6, 8, 11, 13;
both controls pass. Save the output.

- [ ] **Step 3: Add `-d:noSignalHandler` to `lib_flags`; rebuild; run**

Run: `just test-c-hygiene debug && just test-c-hygiene release`
Expected: PASS, controls included.

**Defects (G4)**

- [ ] **Step 4: Add the two test exports; write `f02_defect.c`.** Each
  case through `child_run`; the handler writes `reason` to `marker_fd`.

| Case | Assertions |
|---|---|
| `defect_calls_handler_then_aborts` | `term_signal == SIGABRT`, `marker` is `internal bug check`, `stderr_bytes == 0` |
| `defect_on_host_thread` | handler set and `canned_workload()` on the main thread, `jmap_test_force_defect()` on a new `pthread`: the same three |
| `defect_without_handler` | `SIGABRT`, empty marker, 0 bytes |
| `fatal_inside_handler` | the handler writes one byte, then calls `jmap_test_force_defect()`: `marker` holds exactly one byte; `SIGABRT` |

- [ ] **Step 5: See all four fail**

Run: `just test-c-flavour debug`
Expected: each ends with `exit_code == 1` and a stack trace on stderr
ending `[IndexDefect]`. Save the output.

- [ ] **Step 6: Hand the installer over and assign
  `unhandledExceptionHook` only.** Change `jmc_enter`, add the unit case
  `installer_runs_once_before_nimmain` to `u01` (the installer and the
  `jmcNimMain` stub each record a sequence number: installer 1,
  `jmcNimMain` 2, after 64 racing threads), update the other `u01`
  callers.

Run: `just test-c-unit && just test-c-flavour debug`
Expected: PASS for both.

**Out of memory (G4)**

- [ ] **Step 7: Write `h05_oom.c`.** Add `hooks_failing` to `hooks.h`:
  `hooks_tracking`, plus `hooks_fail_after(n)`, after which every
  `malloc_fn` and `realloc_fn` call beyond the next *n* returns NULL.
  Add one case to `f02_defect.c`, `defect_during_oom`: workload,
  `hooks_fail_after(0)`, then `jmap_test_force_defect()`; `SIGABRT`,
  `marker` is `out of memory`, `stderr_bytes == 0`.
  Cases of `h05_oom.c`, each through `child_run`:

| Case | Assertions |
|---|---|
| `oom_first_allocation` | `hooks_fail_after(0)` before any call, handler set, `canned_workload()`: `SIGABRT`, `marker` is `out of memory`, `stderr_bytes == 0` |
| `oom_during_start` | `hooks_fail_after(50)`: the same three |
| `oom_after_start` | `canned_workload()` once, then `hooks_fail_after(0)`, then again: the same three |
| `oom_without_handler` | `hooks_fail_after(0)`, no handler: `SIGABRT`, empty marker, 0 bytes |
| `oom_from_realloc` (Review Focus 3) | a variant that fails only `realloc_fn`, armed after the start, running `canned_workload()` until `realloc_fn` has been called: `SIGABRT`, `out of memory`, 0 bytes. If the workload never reallocates, use a larger canned response until it does, and say so in the test |

- [ ] **Step 8: See them fail**

Run: `just test-c-hygiene debug; just test-c-flavour debug`
Expected: every `h05` case and `defect_during_oom` end with
`exit_code == 1`, the 14 bytes `out of memory\n` on stderr and no
marker. Save the output.

- [ ] **Step 9: Assign `outOfMemHook` in the installer; rebuild; run
  everything fatal, both flavours**

Run: `for f in debug release; do just test-c-hygiene $f && just test-c-flavour $f; done`
Expected: PASS, `defect_during_oom` included.

**Call depth (doc 19 D-01)**

- [ ] **Step 10: Write `f03_recursion.c` and the `no-call-depth` gate.**
  In a `child_run` body: `jmap_test_recurse(3000) == 3000`; the parent
  asserts `exit_code == 0` and `stderr_bytes == 0`. `test-c-flavour`
  runs it for `release` only; `lint-binary` runs `no-call-depth` for
  `release` only.

- [ ] **Step 11: See both fail on the debug flavour** by pointing them
  at it by hand.
  Expected: `f03` gives `exit_code == 1` with
  `call depth limit reached` on stderr; the gate names
  `callDepthLimitReached`. Save the output.

- [ ] **Step 12: Add `--stackTrace:off` to the release flags; run**

Run: `just test-c-flavour release && just lint-binary release`
Expected: PASS.

- [ ] **Step 13: Finish the fatal handler's header text** (spec §5.5;
  doc 19 S1b "Consequences"): the two reasons; the handler runs on the
  thread that hit the condition, may run with the heap exhausted, must
  not call back into this library and should keep to async-signal-safe
  work; the library then calls `abort()`; a fatal condition inside the
  handler skips it; with no handler the library aborts silently; a crash
  that is a signal (a NULL dereference, a real stack overflow) reaches
  the host's own handlers, not this callback. Add one sentence on
  signals to the opening comment: this library changes no signal
  disposition, so a program that uses the built-in transport should
  ignore `SIGPIPE` itself (spec §8).

- [ ] **Step 14: Commit.** Run `just ci`.
  Commit — `c-abi: end fatal conditions in the host's callback and abort`.

---

### Task 8: The archive inside a plug-in, and hygiene in a static link

**Files:**
- Create: `ctests/links/plugin.c`, `ctests/links/plugin_host.c`
- Modify: `justfile` (`test-c-links`), `.github/workflows/ci.yml` if a step is new

**Interfaces:**
- Consumes: `bin/<flavour>/libjmap_client.a`,
  `bin/<flavour>/other/libother.a`, `workload.h`,
  `h06_signals_stderr.c`.
- Produces: `plugin.c` exports `int plugin_run(void)`: 4 threads each
  run `canned_workload()` 10 times; then otherlib's `NimMain()` and
  `other_answer() == 7`; returns 0 on success. `plugin_host.c` takes the
  plug-in's path, `dlopen`s it with `RTLD_NOW | RTLD_LOCAL`, calls
  `plugin_run`, and exits with its result; a failed `dlopen` prints
  `dlerror()` and exits 1.

- [ ] **Step 1: Write both files and extend `test-c-links`**

```bash
gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror -fPIC -shared \
    -Iinclude -Ictests -Ictests/support ctests/links/plugin.c \
    "bin/$flavour/libjmap_client.a" "bin/$flavour/other/libother.a" \
    -pthread -o "$out/libplugin.so"
gcc -std=c11 -Wall -Wextra -Werror ctests/links/plugin_host.c -ldl -o "$out/plugin_host"
"$out/plugin_host" "$out/libplugin.so"
```

  The plug-in is not built with the sanitizers: a sanitized shared
  object loaded by an unsanitized host fails for reasons of its own.

- [ ] **Step 2: See it fail without `-fPIC`.** Locally remove
  `--passC:-fPIC` from `lib_flags`, rebuild, run.
  Expected: on aarch64 the plug-in links and `dlopen` fails with
  `cannot allocate memory in static TLS block`; on x86-64 the link
  itself fails asking for `-fPIC`. Save the output; revert; rebuild.

- [ ] **Step 3: Run it, both flavours**

Run: `just test-c-links debug && just test-c-links release`
Expected: PASS.

- [ ] **Step 4: Add the static-link hygiene run to `test-c-links`.**
  Build `h06_signals_stderr.c` again, linked against
  `bin/<flavour>/libjmap_client.a` instead of the shared library, and
  its `CONTROL_OTHER_NIM` program the same way.
  Expected: no signal differences and 0 stderr bytes; the control
  reports its six.

- [ ] **Step 5: Commit.** Run `just ci`.
  Commit — `ctests: prove the archive inside a plug-in and a static link`.

---

### Task 9: Documents

Spec §9, plus three files it implies. No code changes.

**Files:**
- Modify: `docs/design/18-C-ABI-Uplift-Design.md` — §6.7 and §6.6
  (static reads never start the runtime or seal the allocator; the
  setter must precede the first starting call; the lifecycle table and
  after-cleanup behaviour of spec §5.2); §10 (phase 1 gains the
  pipeline, the archive and its gates, version 0.2.0 and H21; phase 3
  gains the whole-library audits for `exit`, stderr, environment reads
  and `dlopen`, with an empty result as an exit criterion; phase 4 keeps
  the fully static executable and the second product); §5 and §12 (the
  nim-results fork is carried out in phase 2); §13 (F1's static form is
  verified from phase 1); §2.1 (G4 scoped to release builds).
- Modify: `docs/design/19-Phase-0-Spike-Results.md` — in the S1b recipe,
  the hygiene ctests exclude the call-depth test on debug builds per
  D-01, and the "owner's call" sentence goes.
- Modify: `CLAUDE.md` and `AGENTS.md` (their C ABI sections are the
  same text) — replace the `jmap_init` paragraph with the lazy start and
  the five non-starting functions; say the library is built by
  `scripts/build_library.sh` into `bin/debug` and `bin/release`; add the
  new recipes to the command list and to the `just ci` description; add
  `jmc_runtime.c`, `runtime.nim`, `ctests/` sub-directories to Important
  Directories. The header is still described as hand-curated.
- Modify: `docs/TODO/l5-c-abi-deferred-items.md` — mark the items phase 1
  closes (E1 at least; read every item against the spec).
- Modify: `.claude/skills/nim-ffi-boundary/SKILL.md`,
  `export-and-types.md`, `memory-and-lifecycle.md`,
  `nim-ffi-reference.md` — replace the init latch and `NimMain`
  guidance with the guard, the non-starting functions and the allocator
  rules, so the next session is not taught the removed design.
- Modify: `examples/jmap-c-cli/README.md` if Task 3 left anything stale.
- Do not touch `docs/design/17-L5-FFI-Principles.md`.

- [ ] **Step 1: Make the edits.** Each amended passage of doc 18 states
  the rule as it now is; no change-log wording.
- [ ] **Step 2: Check nothing still teaches the removed design**

Run: `grep -rn "jmap_init\|jmap_cleanup\|l5Initialised" --include="*.md" --include="*.nim" --include="*.c" --include="*.h" . | grep -v "^./docs/superpowers\|^./docs/design/17-\|^./docs/design/19-\|^./vendor\|^./tmp"`
Expected: only historical mentions in doc 18 §3's findings, if any.
Read each remaining line and decide.

- [ ] **Step 3: Commit.** Run `just reuse`.
  Commit — `docs: record the phase 1 runtime and binary changes`.

---

### Task 10: Full gate, evidence, hand-over

- [ ] **Step 1: Run the whole pipeline from clean**

Run: `just clean && just ci`
Expected: `All CI checks passed!`

- [ ] **Step 2: Check `ci.yml` against `just ci`.** Every recipe in the
  `ci` list has a step in the workflow, in the same order, for both
  flavours where the recipe takes one.

- [ ] **Step 3: Check every row of spec §7 against a recipe.** Write
  `tmp/phase-1-evidence/PR-BODY.md`: one table row per row of §7.1, §7.2
  and §7.3, giving the test or gate, the failing output seen first (from
  the evidence files) and the recipe that now passes. Add the tags
  `[C-ABI-CHANGE]`, and `[MODULE-PATH-CHANGE]` only if
  `module-paths.txt` changed. A row with no failing evidence is not
  done: go back and produce it.

- [ ] **Step 4: Check the anti-goals of spec §2.3** one by one:
  `git diff main -- config.nims nimalyzer.cfg jmap_client.nimble` shows
  only the version line; `git diff main | grep -n "ruleOff"` shows no
  added line; no gate script contains an allowlist of exceptions.

- [ ] **Step 5: Report to the owner and wait.** Say what is done, where
  the evidence is, and that the x86-64 line of `dt-needed.txt` and the
  x86-64 form of the plug-in failure are unconfirmed until CI runs.
  Push and open the pull request only when asked.

- [ ] **Step 6: After the push, read the first CI run.** If
  `dt-needed` fails on x86-64, correct that line from the gate's printed
  list after checking each entry is a dependency the library should
  have. If the link fails for a missing symbol, find which library
  provides it before adding any `-l` flag, and tell the owner.
