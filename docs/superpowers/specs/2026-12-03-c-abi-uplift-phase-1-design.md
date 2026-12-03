# C ABI uplift, phase 1: runtime and binary hygiene — design

Date: 2026-12-03. Status: draft for approval (builder check done).

Umbrella: [`docs/design/18-C-ABI-Uplift-Design.md`](../../design/18-C-ABI-Uplift-Design.md)
(doc 18). Measured groundwork:
[`docs/design/19-Phase-0-Spike-Results.md`](../../design/19-Phase-0-Spike-Results.md)
(doc 19), sections S1a, S1b and S8. Where this document and doc 18
disagree, §9 lists the amendment to doc 18 that phase 1 carries.

## 1. Intent

Make today's library a well-behaved guest in its host process, without
changing the shape of its API. After phase 1 a C program can load
`libjmap_client`, call any function first, from any thread, and the
library will not have touched the program's signal handlers, will route
its memory through the program's allocator if asked, and will end an
unrecoverable condition with the program's own callback and `abort()`.
The binary has a SONAME, versioned symbols, and exports nothing but its
documented API, as a shared library and as a static archive.

Phase 1 closes findings F1, F2 and F9 of doc 18 §3, and part of F3 and
F4. It is the first of eight phases; the API itself is rebuilt in
phases 3 and 4.

## 2. Goals, non-goals, anti-goals

### 2.1 Goals

- **G1.** No init call. The first call into the library starts the
  runtime, once, whichever thread makes it. `jmap_init` and
  `jmap_cleanup` are removed.
- **G2.** The library changes no signal disposition.
- **G3.** A host can install an allocator, and every allocation made by
  jmap's own code and its language runtime goes through it.
- **G4.** Out-of-memory and internal bug checks end in an optional host
  callback and then `abort()`, with nothing written to stderr and no
  `exit()`.
- **G5.** One build pipeline produces a shared library with a SONAME and
  a version node, and a static archive, from one object whose only
  global symbols are the documented API.
- **G6.** Each of the above is held by a test or gate in `just ci` and
  in `.github/workflows/ci.yml`.

### 2.2 Non-goals

- Any change to the other 100 exported functions, to the status
  enumeration, or to the Nim public API.
- Any change to dependencies. The nim-results fork (doc 19 D-18) is
  carried out in phase 2.
- Replacing the built-in HTTP transport. `std/httpclient` and its
  run-time loading of OpenSSL stay until phase 3 deletes them.
- The whole-library audits for `exit`, stderr writes, environment reads
  and `dlopen`. The owner ruled on 2026-12-03 that these wait for
  phase 3, when the old transport is gone, so that no exemption list
  ever exists (§8).
- The generated header, the new naming scheme and the header macros
  (`JMAP_API` and the rest). The header stays hand-written until
  phase 4.
- Windows and macOS. The runtime file is written so that the once
  primitive and the forced include are isolated, and nothing more.
- A fully static executable (`gcc -static`). It waits for phase 4,
  because the old transport's `dlopen` and name lookups make a static
  glibc link warn.

### 2.3 Anti-goals: phase 1 fails if any of these is true

- A hygiene test passes without having been seen to fail first (§7.4).
- A gate carries an exemption or suppression list.
- A compiler, analyser or lint setting is loosened.
- An internal symbol is global in the shared library or the archive.
- An allocator hook receives a pointer it did not allocate.
- Installing an allocator changes the documented contract of any
  existing function.

## 3. Constraints

- Nim 2.2.14 under the repository battery (`config.nims`); nimalyzer
  rules are never relaxed; nph formatting; REUSE headers on new files.
- `{.push raises: [].}` and `{.experimental: "strictCaseObjects".}` on
  every `src/` module, as today.
- Every C export stays in `src/jmap_client.nim` as
  `{.exportc: "jmap_…", dynlib, cdecl, raises: [].}` (CLAUDE.md, H18).
- Internal C names never start with `jmap_` (doc 18 §7.4).
- Default goto exceptions are load-bearing. No build sets
  `--exceptions` (doc 18 D27).
- `src/jmap_client.nim` is compiled two ways: as the library, and as an
  ordinary module that every testament test imports into an executable.
  The runtime file and its forced include apply to library builds only
  (`defined(library)` is true for `--app:lib` and `--app:staticlib`).
  In an executable the program's own `main` has already started the
  runtime.
- CI runs on x86-64; the devcontainer is aarch64. Gates must not depend
  on architecture-specific symbol sets (for example GCC's aarch64
  outline atomics).
- Snapshot locks are regenerated, never hand-edited, with their PR tags.

## 4. Approaches

Three forks were put to the owner on 2026-12-03.

**Build path.**

| Option | Trade-off | Outcome |
|---|---|---|
| S8's pipeline now, with the archive and its gate | One build path from the start; F1's static form is tested through phases 2 and 3. Pulls a phase 4 exit criterion forward | **Chosen** |
| S8's pipeline now, archive gate in phase 4 | Follows doc 18's phase table; the archive exists untested for three phases | Rejected |
| Plain `--app:lib` with a version script now | Smallest change; a second pipeline that phase 4 discards, and the version script alone would be hiding the internals | Rejected |

**The old transport and the whole-library audits.** Either the audits
land now with a committed list of the old transport's offending sites,
or they wait for phase 3. The owner chose to wait: no exemption list
ever exists. The run-time hygiene tests do not depend on this and land
in phase 1.

**Static reads.** `jmap_version()` and `jmap_strerror()` either start
the runtime like every other call (doc 18 §6.7 as written) or never do.
The owner chose never, so a host can check the library's version and
then install its allocator.

## 5. Design

### 5.1 The runtime file

One C file, compiled into library builds only, holds everything that
must work before the Nim runtime has started:

- the allocator hook table and the five trampolines
- the fatal handler and the one function that calls `abort()`
- the once-only initialiser and the lifecycle state
- a helper that calls libc's real `free` (§5.4)

A forced-include header rewrites `malloc`, `calloc`, `realloc`, `free`
and `strdup` in every other translation unit to the trampolines. The
runtime file opts out of the rewrite with a define on its own compile
line. This is mechanism M1 of doc 19 S1a; the recipe there, including
the ordering argument for `-D` before `-include`, is the starting point.
The trampoline semantics are exactly those listed in doc 19 S1a
("Trampoline semantics"): hooks never see a zero size or a NULL
pointer, `calloc` checks for overflow and zeroes, and with no hooks
installed every trampoline calls libc unchanged.

The two Nim runtime hooks (`outOfMemHook`, `unhandledExceptionHook`)
are assigned by a small Nim proc that the initialiser calls before the
renamed `NimMain`, as in doc 19 S1b.

### 5.2 Lifecycle

The library is in one of three states, process-wide.

| State | Meaning |
|---|---|
| Unstarted | Nothing has run. The allocator table is open |
| Started | The initialiser ran exactly once: it sealed the allocator table, installed the fatal hooks, then ran the renamed `NimMain` |
| Finalised | `jmap_global_cleanup()` has run |

Every exported function belongs to one class:

| Class | Functions | Starts the runtime | In Finalised |
|---|---|---|---|
| Static reads | `jmap_version`, `jmap_strerror` | Never | Work as always |
| Allocator setter | `jmap_global_set_allocator` | Never | `JMAP_E_MISUSE` |
| Fatal setter | `jmap_global_set_fatal_handler` | Never | Works, under its once rule |
| Cleanup | `jmap_global_cleanup` | Never | No-op |
| Everything else | The other 98 functions | Yes, as its first act | See below |

Rules:

- **Starting** is thread-safe and happens once (`pthread_once`). Any
  number of threads may make their first call at the same moment.
  Starting cannot fail in phase 1; the only failure inside it is
  out-of-memory, which is fatal (§5.5).
- **The uniform guard.** Every function in the last class begins with
  the same guard, including the pure accessors and the `_free` family
  that skip today's latch. The 32 `l5Initialised` checks and the
  variable itself go.
- **After cleanup.** The header says every handle must be freed before
  `jmap_global_cleanup()`, and that no call may follow it. The library
  still answers predictably: functions that return a status return
  `JMAP_E_MISUSE`; accessors return their absent value without reading
  the handle; `_free` functions do nothing. The runtime is never
  restarted.
- **Cleanup** from Unstarted moves straight to Finalised without
  starting the runtime. From Started it runs the renamed
  `NimDestroyGlobals`. A second call is a no-op. It must not run while
  another thread is inside the library; the header says so.

### 5.3 New functions

Three functions and two types are added to the hand-written header.
The new types follow doc 18's final naming (`_t` suffix, D17) so they
are not renamed again; the return type is today's `jmap_status`, which
is renamed with everything else in phase 4.

```c
typedef struct jmap_allocator_t {
  void *(*malloc_fn)(void *userdata, size_t size);
  void *(*realloc_fn)(void *userdata, void *ptr, size_t size);
  void (*free_fn)(void *userdata, void *ptr);
  void *userdata;
} jmap_allocator_t;

jmap_status jmap_global_set_allocator(const jmap_allocator_t *allocator);

typedef void (*jmap_fatal_fn_t)(void *userdata, const char *reason);

jmap_status jmap_global_set_fatal_handler(jmap_fatal_fn_t handler,
                                          void *userdata);

void jmap_global_cleanup(void);
```

The three are thin Nim exports in `src/jmap_client.nim` that call into
the runtime file. They touch no Nim runtime state, as `jmap_strerror`
and `jmap_version` already do not, so H18, H19 and H20 see them like
any other export.

### 5.4 Allocator

- **Set once.** Exactly one call to `jmap_global_set_allocator()` can
  succeed per process, and only in the Unstarted state. A second call,
  a call after the runtime has started or been finalised, a NULL
  argument, or a table with a NULL function member returns
  `JMAP_E_MISUSE` and changes nothing. A NULL `userdata` is allowed.
  The table is copied.
- **Racing the first call.** If one thread installs while another makes
  the library's first call, either the install wins and every
  allocation uses the hooks, or it loses with `JMAP_E_MISUSE` and none
  does. There is never a mix.
- **Coverage.** Every allocation made by jmap's code and the Nim
  runtime. Not the TLS library that the built-in transport loads, which
  allocates through its own mechanism; the header says so.
- **The transport callback keeps its contract.** Today a caller's
  `jmap_send_fn` returns a `malloc`ed body that the library releases
  with `free()` (`cFree` in `src/jmap_client.nim`). Under the forced
  include that `free` would be rewritten and would hand the host's
  `free_fn` a pointer it never allocated. That one site calls the
  runtime file's libc-`free` helper instead, so the documented contract
  holds whether or not an allocator is installed. The header gains one
  sentence saying so.
- **Foreign frees (doc 19 D-06).** Two gates, both clean on today's
  tree: a lint that fails on a direct import of a banned standard
  module under `src/` (`std/os` at least), and a check that no object
  in the build references a libc function that returns a `malloc`ed
  buffer (`realpath`, `getline`, `getdelim`, `getcwd`, `asprintf`,
  `vasprintf`, `get_current_dir_name`, `tempnam` at least). A hit is
  fixed in the code, not listed.
- **No escapes.** A per-object check that no object except the runtime
  file references `malloc`, `calloc`, `realloc`, `free`, `strdup`,
  `strndup`, `posix_memalign`, `aligned_alloc`, `memalign`, `valloc`,
  `pvalloc` or `reallocarray`. This is what catches a call the macro
  cannot rewrite, such as taking the function's address.

### 5.5 Fatal paths

As doc 18 §6.6 "Fatal paths", unchanged:

- Reasons are the static strings `"out of memory"` and
  `"internal bug check"`. A Defect raised while allocation is failing
  reports `"out of memory"`.
- The handler is set at most once per process, before or after the
  runtime starts. A second call or a NULL handler is `JMAP_E_MISUSE`.
- The handler runs on the thread that hit the condition, then the
  library calls `abort()`. A fatal condition raised inside the handler,
  or on a second thread while it runs, skips the handler and aborts.
- With no handler set, the library aborts silently.
- `-d:noSignalHandler` removes every `signal()` call. Signals such as a
  nil dereference reach the host's own handlers.

Release builds add `--stackTrace:off` explicitly, which removes Nim's
call-depth check. Debug builds keep it, with the known exit path at a
call depth of 2,000 (doc 19 D-01).

### 5.6 Build pipeline

One pipeline, recipe R1 of doc 19 S8, for every library flavour:

1. `nim c` with `--app:staticlib --noMain --nimMainPrefix:<prefix>
   -d:useMalloc -d:noSignalHandler -d:ssl --passC:-fPIC` and the forced
   include. Release adds `-d:release --stackTrace:off`.
2. `ld -r --whole-archive` into one relocatable object.
3. `objcopy --keep-global-symbols=<allowlist>`: every other symbol
   becomes local.
4. `ar` packs that object as the static archive.
5. The shared library is linked from the same object, with
   `-Wl,--no-undefined`, SONAME `libjmap_client.so.0.2` and a version
   script assigning the node `JMAP_0.2`.

Products: `libjmap_client.so.0.2`, the development symlink
`libjmap_client.so`, and `libjmap_client.a`. `just build` produces the
debug flavour and `just build-release` the release flavour, as today.

**The allowlist has one source.** It is the list of functions the
header declares, taken through the parser H18 and H19 already use
(`scripts/render_c_header.nim`). It is derived when needed, not
committed, so the H19 snapshot is what locks it.

**Version 0.2.0.** The nimble file, the header's
`JMAP_CLIENT_VERSION_*` macros and `jmap_version()` move to 0.2.0,
because the SONAME and the version node say 0.2. The macro and function
names stay as they are until phase 4. A new lint, H21, fails unless the
nimble version, the header macros, the string `jmap_version()` returns,
the SONAME and the version node agree.

**The test flavour.** Three behaviours cannot be reached through the
public API: forcing a Defect, recursing to a chosen depth, and reading
how many times the initialiser ran. A second root module, outside
`src/`, imports the library and adds three `jmap_test_*` exports for
them. It is built by the same pipeline with its own allowlist (the
header's list plus those three), is used only by the tests that need
it, and is never installed. Nothing under `src/` knows it exists, so
H12 and H18 are unaffected. Its tests link its shared library. Every
archive gate of §7.3 uses the shipped archive.

H20 compiles with the same flag set as the pipeline's first step, from
one definition in the justfile, as it does today.

## 6. Header and consumer changes

- `include/jmap_client.h`: remove `jmap_init` and `jmap_cleanup` and
  every sentence that mentions them; add §5.3's declarations with their
  contracts (§5.2, §5.4, §5.5); correct the opening comment; bump the
  version macros; add the sentence on the transport callback's body.
  The prose obeys doc 18 §7.8.
- `ctests/`: every test drops its `jmap_init`/`jmap_cleanup` calls,
  which is itself the proof that no init is needed. `t01` is rewritten
  around the new lifecycle.
- `examples/jmap-c-cli`: drops the init ritual.
- `tests/wire_contract/c-header.txt` is regenerated (`[C-ABI-CHANGE]`).
  If a Nim module is added, `module-paths.txt` is regenerated too
  (`[MODULE-PATH-CHANGE]`).

## 7. Verification

### 7.1 Run-time tests against the shipped library

Run against the debug and the release flavour, as C programs under
ASan and UBSan like today's `ctests/`. Tests that expect the process to
die, or that inspect process state, run each case in a `fork()`ed child
with stderr on a pipe.

| Test | Proves |
|---|---|
| Existing canned suite, with the init calls removed | Any function may be the first call |
| Signal dispositions | A `sigaction` snapshot of every signal is identical before the first call and after a canned workload. Masks are compared with `sigismember`, not `memcmp` (doc 19 S1b) |
| Silent stderr | The same child writes zero bytes to stderr and exits 0 |
| Harness controls | The signal comparison reports the six expected differences when the child also runs a second Nim library's own `NimMain`; the stderr check reports bytes the child writes itself. These stay in CI, so the two tests above are known to be able to fail |
| Beside a second Nim library, shared | A program linked against jmap and a plain Nim shared library, in both link orders, gets correct answers from both (F1) |
| First-call race | 64 threads released by a barrier make their first call; all succeed |
| Hooks see everything | With counting hooks installed, a single-threaded canned workload, every handle freed, then cleanup, leaves exactly as many frees as allocations. This is a hard gate (see below) |
| No foreign pointer | With pointer-tracking hooks, the whole canned workload, own-transport bodies included, never passes `free_fn` or `realloc_fn` a pointer the hooks did not return |
| Setter rules | Allocator: second install, install after first use, NULL, NULL member, install after cleanup are each `JMAP_E_MISUSE`; install after `jmap_version()` succeeds. Fatal handler: second set and NULL are `JMAP_E_MISUSE`; set after first use succeeds |
| Hooks under threads | 8 threads run a workload with pointer-tracking hooks installed: no foreign pointer, and clean under the sanitizers with leak detection on, as today. No balance is asserted, because threads the host created keep per-thread runtime state (doc 19 S1a) |
| Out of memory | A hook that returns NULL after *n* calls ends the child with SIGABRT, the handler's marker `out of memory`, and zero bytes on stderr; also with *n* = 0, so the library's very first allocation fails; also with no handler set |
| Cleanup | Cleanup twice; cleanup before any use; a status-returning call after cleanup is `JMAP_E_MISUSE` |

**The balance gate.** Measured on today's debug library (2026-12-03,
counting only allocations made from inside the library): start-up then
cleanup allocates 112 times and leaves nothing; the canned tests
balance once the callback bodies are accounted for, except the client
lifecycle test, which leaves 3. The plan explains and fixes those 3. If
a residue turns out to sit in the Nim runtime or standard library where
jmap's code cannot release it, the builder stops and brings it to the
owner. No count is ever allowed for.

### 7.2 Run-time tests against the test flavour

| Test | Flavours | Proves |
|---|---|---|
| Defect | Debug, release | A forced Defect ends in SIGABRT with the marker `internal bug check` and zero stderr bytes; the same on a thread the host created; the same with no handler |
| Defect during out-of-memory | Debug, release | Reports `out of memory` |
| Fatal inside the handler | Debug, release | The handler runs once, then `abort()` |
| Initialised once | Debug, release | The count is 0 before the 64-thread race and 1 after |
| Deep recursion | Release only | 3,000 nested calls return, with zero stderr bytes (doc 19 D-01) |

### 7.3 Binary gates

Each is fail-closed: a failing tool fails the gate, and an empty symbol
list never compares equal (doc 19 S8, "The gates").

| Gate | Checks |
|---|---|
| Shared exports | The dynamic symbols are exactly the allowlist at `JMAP_0.2`, plus the version-node symbol `JMAP_0.2` |
| SONAME | `libjmap_client.so.0.2` |
| Declared dependencies | `DT_NEEDED` matches a committed expected list. OpenSSL is absent from it until phase 3, because it is loaded at run time |
| Archive exports | The archive's defined global symbols are exactly the allowlist |
| Archive beside a second Nim static library | Links in both orders and runs |
| Archive inside a consumer's shared object | A plugin embedding both archives is `dlopen`ed and runs a canned workload from several threads. Seen to fail by removing `-fPIC`, which makes the `dlopen` fail (doc 19 S8) |
| Hygiene in a static link | The signal and stderr tests of §7.1, statically linked |
| No call-depth check in release | `callDepthLimitReached*` is not defined in the release build's system object |
| No allocator escapes; no foreign-free producers | §5.4 |
| Banned imports | §5.4 |
| H21 | §5.6 |
| H18, H19, H20 | As today, against the edited header |

### 7.4 Seen to fail first

Every test and gate above is shown failing before the change that
makes it pass, and the failing output goes into the pull request.
Against today's library that is direct for most of them: six signal
differences, 28 leaked symbols, no SONAME, zero hook calls, exit 1 with
text on stderr. Where today's library cannot show it, a deliberately
broken local build does: a plain flag in place of the once primitive
for the race, `calloc` without its overflow check or without zeroing,
`-fPIC` removed for the plugin gate. Broken builds are not committed
and no production file carries a switch for them.

### 7.5 Wiring

All of §7.1–§7.3 run in `just ci` and in the CI workflow. CI builds the
debug and release flavours of the library and of the test flavour.

## 8. Known gaps until phase 3

Phase 1 does not claim these, and its tests do not cover them. Each
closes when phase 3 replaces the built-in transport.

- A missing OpenSSL makes the library write to stderr and call `exit`
  at the first call, where today it does so in `jmap_init`.
- The built-in transport's closure reads the environment (`getenv`).
- With Nim's signal handlers gone, `SIGPIPE` keeps the host's
  disposition. A TLS write to a connection the peer has closed may
  raise it (*inferred* from OpenSSL writing without `MSG_NOSIGNAL`; not
  measured). A host that ignores `SIGPIPE`, as networked programs
  normally do, is unaffected. This is the price of closing F2 before
  the transport is replaced.
- OpenSSL's allocations bypass the installed allocator.
- The whole-library audits for `exit`, stderr, environment reads and
  `dlopen` do not exist yet.

One gap is permanent by owner ruling (doc 19 D-01): a debug build exits
at a call depth of 2,000.

## 9. Document changes carried by phase 1

- **Doc 18 §6.7 and §6.6.** Static reads never start the runtime or
  seal the allocator; the allocator setter must precede the first call
  that starts the runtime. Add the lifecycle of §5.2, the
  after-cleanup behaviour included.
- **Doc 18 §10.** Phase 1 gains the build pipeline, the static archive
  and its gates, version 0.2.0 and H21. Phase 3 gains the whole-library
  audits for `exit`, stderr, environment reads and `dlopen`, with an
  empty result as an exit criterion. Phase 4 keeps the fully static
  executable and the second product.
- **Doc 18 §5 and §12.** The nim-results fork is carried out in
  phase 2.
- **Doc 18 §13.** F1's static form is verified from phase 1.
- **Doc 18 §2.1.** G4 is scoped to release builds, as §2.3 already is.
- **Doc 19 S1b recipe.** The hygiene ctests exclude the call-depth
  test on debug builds, per D-01; the "owner's call" sentence goes.
- **CLAUDE.md.** The C ABI section's `jmap_init` paragraph is replaced
  by the lazy start; the build outputs and the new gates join the
  command list. The header is still described as hand-curated, which
  stays true until phase 4.
- **`docs/TODO/l5-c-abi-deferred-items.md`.** Mark the items phase 1
  closes.
- Doc 17 is not touched; doc 18 remains authoritative over it.

## 10. Left to the builder

- The internal C prefix and the `--nimMainPrefix` value. Suggested:
  `jmc`.
- File names and locations of the runtime file, the forced-include
  header, the version script, the second Nim library used by the
  gates, and the test flavour's root module.
- How library flavours are laid out under `bin/`.
- The form of the guard in Nim, and how the three new exports and the
  guard compile when `src/jmap_client.nim` is imported into an
  executable.
- How the runtime file reaches the Nim proc that assigns the fatal
  hooks. H18 inventories every `exportc` under `src/` against the
  header, so an internal `exportc` needs either a rule in H18 for
  names that do not start with `jmap_`, or a route that avoids one
  (for example a function pointer handed over by the guard).
- Test file names, the shared test harness, and how the suite is split
  between recipes.
- The full banned-module and banned-symbol lists, beyond the minimums
  in §5.4.
- The exact wording of the new header text, within doc 18 §7.8.
- The expected `DT_NEEDED` list, once measured on both architectures.
- Recipe names and the arrangement of CI steps.

## 11. Exit criteria

- Every row of §7 is green in `just ci` and in CI, on a branch of its
  own merged by its own pull request.
- The pull request shows each row failing first (§7.4).
- Snapshots are regenerated with their tags.
- The documents of §9 are amended in the same pull request.
