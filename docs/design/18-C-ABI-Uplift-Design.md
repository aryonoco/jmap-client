<!--
SPDX-License-Identifier: BSD-2-Clause
Copyright (c) 2026 Aryan Ameri
-->

# 18. C ABI uplift — design

**Date:** 2026-11-30

**Status:** Phases 0 and 1 complete ([doc 19](19-Phase-0-Spike-Results.md));
phase 2 built ([doc 20](20-Phase-2-Probe-Results.md)). Amended at the
phase 0 close as the owner ruled on the spike results, and again on
2026-12-03 for phase 2 (typed decoding): §5, §6.5, §6.6, §8 item 3, §9,
§10, §12, §14 and §15 record what phase 2 built, measured and decided.

**Supersedes, once approved:**
- `17-L5-FFI-Principles.md` (rewritten in phase 8)
- the L4 sections of `04-layer-4-design.md`
- `00-architecture.md` §5

## 1. Intent

jmap-client is a showcase. Its C ABI should be an exemplar of how a modern
C library ABI looks in 2026. It should be the kind of interface an
experienced C programmer, with decades of embedded and networked work behind
them, would hold up as the model and not merely tolerate.

The audience is **C and C++ developers only**: no Python, Swift or Rust
bindings. It covers **every deployment context those developers work in**:
- desktop mail clients
- embedded Linux and POSIX-like RTOS devices
- services running in Kubernetes

No single context may dictate terms to the others.

The library must cover **all of RFC 8620 and RFC 8621**, including Push and
Blob upload/download, which the whole project had previously deferred. The
coverage must be correct enough that real programs can be built on it.

### 1.1 Why now

On 2026-11-30 an independent analysis of the shipped L5 C ABI, written from
the seat of a senior C/SRE engineer, found fifteen problems (§3). Some are
process-level hazards that no host application can defend against. The owner
ruled that every one is to be comprehensively addressed, not deferred, and
that the result must be exemplary rather than patched.

The library is pre-1.0 (0.1.0). The owner has ruled out a 1.0 until there are
real users, and nothing links the current ABI. This is the window P1
describes: decide the contract before it is locked.

## 2. Goals, non-goals, anti-goals

### 2.1 Goals

- **G1.** Close all fifteen findings of §3, each with a named verification
  (§13).
- **G2.** Full RFC 8620 + RFC 8621 coverage in both the Nim API and the C
  ABI:
  - every method and every entity property
  - batching and back-references
  - Blob upload, download and copy
  - EventSource push
  - PushSubscription with RFC 8291 decryption
  - service autodiscovery
- **G3.** One architecture that serves desktop, embedded and Kubernetes
  without forcing any of them into a thread-per-client model or a particular
  event loop.
- **G4.** A library whose own code, in release builds, never changes host
  process state it does not own: signal dispositions, stderr, environment,
  exit behaviour. Debug builds keep one known exception (§2.3, §6.6). The
  core-only product (D42) meets this absolutely in release builds. The
  driver product documents exactly what its libcurl dependency does
  process-wide (D36).
- **G5.** An ABI that can evolve additively:
  - versioned symbols and a SONAME
  - compile-time and runtime version checks
  - a generated, gated header
  - honest identity for each build product
- **G6.** Proof by use:
  - live conformance against Stalwart, Apache James and Cyrus
  - fuzzing of every parse boundary
  - a full-surface C bench and a C++ bench
  - a reference event-loop sync daemon
- **G7.** A first-party C++17 header-only wrapper.

### 2.2 Non-goals

- RFC 8887 (JMAP over WebSocket). Its C types are designed and reserved
  (§7.9); it is not implemented.
- Other JMAP RFCs and extensions: RFC 9404 Blob management, RFC 9425 quotas,
  RFC 9007 MDN, RFC 9219 S/MIME, calendars and contacts.
- Non-C language bindings.
- Building or testing on Windows and macOS. The ABI is designed to be
  portable to both (§7.6), but only Linux is built and tested in this
  uplift. Running 32-bit builds also waits; 32-bit is checked compile-only
  (D43). The multi-target build/CI/packaging design of 2026-08-31 stays
  deferred.
- An async Nim API. The sans-I/O core makes one possible; none is built.
- The long-form guide (tracker D9), which stays deferred by earlier owner
  decision. A C quickstart is in scope (§12).
- Backwards compatibility with today's C ABI or Nim public API (§4, D12).

### 2.3 Anti-goals: the uplift fails if any of these is true, even if it works

- jmap's own code changes a signal disposition, writes to stderr, reads an
  environment variable, or calls `exit()`. This binds the release builds,
  which are what ships. Debug builds keep Nim's stack traces and with them
  one known exception: at a call depth of 2,000 they print a traceback to
  stderr and call `exit(1)` (§6.6).
- Any symbol other than the documented `jmap_*` API is exported or left
  global. This applies to the shared libraries and to the static archive.
- A server, however hostile, can make the library terminate the process.
- A server, however hostile, can make one exchange use more memory than its
  configured budget.
- A string reaching C is silently truncated or is not valid UTF-8.
- A C caller must parse an English message to decide what to do next.
- Two public layers exist for the same task (P5).
- A borrow can be invalidated by any later call, on any object, other than
  freeing the object it came from.
- Credentials travel over cleartext without an explicit opt-in.
- One malformed entity makes the rest of a response unreadable.

## 3. The findings this design must close

These are the findings of the 2026-11-30 analysis. "Probed" means observed by
a C program run against the built library; the probe sources were throwaway.

| # | Finding | Evidence |
|---|---|---|
| F1 | The exported generic `NimMain` is interposed by any other Nim library in the process. `jmap_init()` runs the wrong initialiser and still returns `JMAP_OK`; the next `jmap_client_new()` with the built-in transport dies with SIGSEGV. | Probed |
| F2 | `jmap_init()` replaces the host's SIGINT, SIGSEGV, SIGABRT, SIGFPE and SIGILL handlers and sets SIGPIPE to `SIG_IGN`. | Probed |
| F3 | The library can terminate the host. OOM and `--panics:on` Defects print to stderr and call `exit(1)`. OpenSSL is `dlopen`ed eagerly at init, so a missing libssl exits the process even for callers that supply their own transport. | Load timing probed; exit paths read from the Nim runtime source |
| F4 | No SONAME; 28 internal symbols exported (`Dl_*`, `NimMain`, `NimDestroyGlobals`); no symbol versioning; the OpenSSL dependency is invisible to packaging tools. | `readelf`/`nm` |
| F5 | HTTP 401, 403, 429 and 503 all map to `JMAP_E_TRANSPORT`. The status code exists only in English text, and Retry-After is lost. Malformed session JSON maps to TRANSPORT, while malformed method responses map to PROTOCOL. | Probed |
| F6 | A server string containing U+0000 is silently truncated in C, which is a spoofing vector. No accessor reports a length, and UTF-8 validity is not promised. | Probed |
| F7 | C callers get no timeout, cancellation, proxy or TLS configuration. The default transport's timeout applies per socket read, DNS is unbounded, and chunked bodies are read in full before the 50 MB cap applies. | Code |
| F8 | C gets Basic authentication only, though Bearer exists in Nim. Credentials can't be rotated, and Basic credentials over `http://` are accepted silently. | Probed (cleartext) |
| F9 | `jmap_init()` is mandatory, not thread-safe, and cannot follow `jmap_cleanup()`, contrary to doc 14 decision 9 ("no init ritual"). Doc 17 §7's claims of no global state and no environment reads do not hold. | Code |
| F10 | Coverage is too thin for a mail client. Emails have nine getters: no To/Cc, keywords, mailboxIds, attachments or HTML, and only the first From address. Queries take a limit but no position, anchor or total. Sending is plain text only, with no replies and no batching. | Header |
| F11 | The own-transport callback returns a `malloc`ed body without a length, which the library then `free()`s. That couples C runtimes, is binary-unsafe and forces a `strlen`. The callback gets no request headers and no deadline. | Header |
| F12 | Borrows have three different lifetimes: the handle's, "until the next fallible call on the client", and the callback's duration. | Header |
| F13 | Builder handles have no error slot, and setopt-style setters are type-checked only at runtime. | Header |
| F14 | No export/visibility macro; no `nodiscard`, `nonnull` or deprecation attributes; no numeric version or runtime ABI check. Naming is inconsistent (`jmap_get_mailboxes` vs `jmap_mailboxes_count`, `jmap_mailbox_role_get`). | Header |
| F15 | No fuzzing of the network-facing parsers through the C API, no ABI-diff gate, no exported-symbol allowlist, and no pkg-config or CMake package. | Tree |

What is already good and must be kept:
- opaque handles, with no exposed struct layout
- no thread-local last error
- failed calls leave out-parameters untouched
- `_free(NULL)` is safe
- index accessors bounds-check up to `SIZE_MAX`
- hostile nesting depth is rejected cleanly
- calls from foreign threads work
- the header compiles clean as C89–C2x and C++17 under `-pedantic`
- the H18–H20 gates and the ASan/UBSan C suite

## 4. Decisions

**Owner** decisions were put to the owner with principle-grounded pros and
cons, and settled by them. **Design calls** were proposed by the designer and
accepted by the owner.

| # | Decision | Chosen | Alternatives considered | Why | By |
|---|---|---|---|---|---|
| D1 | Scope | Full RFC 8620 + 8621, incl. Push and Blob | Match today's Nim surface; everything incl. RFC 8887 | Real programs need attachments and push; WebSocket is a separate RFC | owner |
| D2 | RFC 8887 WebSocket | Reserved types only | Implement; implement plus other JMAP RFCs | Not part of 8620/8621; uneven server support | owner |
| D3 | PushSubscription | Full client side incl. RFC 8291 decryption | No decryption; EventSource only | Everything §7.2 defines for a client | owner |
| D4 | Push crypto | Pluggable crypto interface; BearSSL (via nim-bearssl) default | Pluggable + OpenSSL default; caller-supplied only; no decryption | Works out of the box everywhere, with no runtime dependency or allocation. Swappable for FIPS OpenSSL, Mbed TLS/PSA or a secure element | owner |
| D5 | C++ | C++17 header-only RAII wrapper | C++23 with `std::expected`; C header only | Reaches embedded C++17 toolchains | owner |
| D6 | Platforms | Portable design, Linux-tested | Three-OS CI now; Linux only | Multi-target work stays deferred, but the ABI must not need a redesign later | owner |
| D7 | I/O model | Sans-I/O core + built-in blocking driver | Blocking, hardened; easy + multi (libcurl style); sans-I/O only | The only option that serves every context. Makes "functional core, imperative shell" literal | owner |
| D8 | Initialisation | No init call: lazy and thread-safe on first use | Explicit refcounted init; load-time constructor | Removes a precondition P16 says must be encoded; verified feasible (§8) | owner |
| D9 | Fatal paths | Budgets + pluggable allocator + fatal callback + `abort()` | No allocator hooks; no process-wide settings; recoverable OOM via `longjmp` | No server can kill the process; embedded pools; core dumps | owner |
| D10 | Driver HTTP engine | libcurl, linked normally | Own HTTP/1.1 over BearSSL; hardened `std/httpclient` | P4: don't write HTTP. Gets TLS 1.3, HTTP/2, proxies and mTLS | owner |
| D11 | C API shape | Typed request builder + typed results, with one-shots on top | Extensible argument structs; one function per method | Batching and back-references; fully typed and fully opaque | owner |
| D12 | Compatibility | Break the C ABI and the Nim public API freely, with no shims; version 0.2.0 | Old API beside the new; break C only | P1's pre-1.0 window; P5 forbids parallel layers | owner |
| D13 | Header production | Generated from declarative Nim specs by a separate generator program (S3); header and Nim exports committed and snapshot-reviewed | Hand-written; hybrid | One source of truth per fact, across 500–900 functions | owner |
| D14 | Error model | Diagnostics on the object the operation concerns, plus a status return | Caller-owned error out-param everywhere; per-client slot | No last-error state; builders get diagnostics. Lifetimes per D39 | owner |
| D15 | Strings | `jmap_str_t {ptr, len}` by value; `ptr` also NUL-terminated; UTF-8 guaranteed | `const char *` + optional length; reject U+0000 | Length always present; absent and empty stay distinct | owner |
| D16 | Status granularity | Fine-grained statuses, with detail on the error object | Coarse + sub-kind; coarse + retry advice | One `switch` answers what to do next | owner |
| D17 | Naming | `jmap_<object>_<verb/property>`; every type carries `_t` | No suffix plus collision-free enum names; keep current | Types and functions can never collide. The POSIX-reserved `_t` suffix is a conscious, documented trade-off | owner |
| D18 | Spec structure | This umbrella spec + one implementation plan per phase | A spec per sub-project; one spec and one plan | One architecture; small, current plans | owner |
| D19 | Proof | Full proof, including a reference event-loop daemon | Without the daemon; canned tests only | Benches the event-loop path end to end | owner |
| D20 | Driver cancellation | Per-call deadline + thread-safe `jmap_cancel_t` token | Deadlines only; wake file descriptor | GUI cancel and SIGTERM shutdown, on the easy path | owner |
| D21 | Cleartext HTTP | Refuse `http://`, and redirects to it, unless opted in per session | Loopback/private hosts only; allow all | Secure by default | owner |
| D22 | Session discovery | Explicit core session object with stale-session detection (lifecycle per D35) | Hidden session cache in a client | One session cache; closes deferred E11 | design call |
| D23 | Auth | Basic, Bearer, or a caller-supplied `Authorization`, replaceable by deriving a new session (D35) | Basic only | Fastmail-style tokens; token refresh | design call |
| D24 | Blob I/O | Zero-copy: the core builds requests and parses the JSON reply; bytes stream outside the core | The core buffers blobs | Embedded devices never hold a 50 MB attachment | design call |
| D25 | EventSource | Incremental core parser; reconnect policy in the driver | Blocking listen only | Works with any loop and needs no threads | design call |
| D26 | Budgets | Defaults from the session's own caps, plus response-size, depth, count, string and memory caps → `JMAP_E_LIMIT` | Fixed constants | Server-declared limits are the natural defaults | design call |
| D27 | Binary hygiene | Renamed entry point, version script `JMAP_0.2`, SONAMEs, `noSignalHandler`, `--stackTrace:off` in release builds, the default `--exceptions:goto` (load-bearing: `quirky` would bypass both fatal hooks), no stderr in release builds, no `dlopen`, pkg-config + CMake | — | Closes F1–F4 and F15 | design call |
| D28 | Header affordances | C99 minimum, `bool`, `JMAP_API`, `JMAP_NODISCARD`, `JMAP_NONNULL`, `JMAP_DEPRECATED`, numeric version + runtime check, 32-bit enums asserted | — | Closes F14 | design call |
| D29 | Threading | Mutable objects are confined to one thread at a time and movable; immutable sessions are readable from many; thread-safe only: init, the set-once settings, the cancel token | — | P24 | design call |
| D30 | Observability | Structured per-driver trace callback, with raw bytes as one redacted event type | Raw wire tap only | An SRE needs timing, status and retries | design call |
| D31 | One driver | One Nim driver over libcurl serves Nim and C; `std/httpclient` removed | A separate Nim transport | P5, DRY | design call |
| D32 | Gates | Symbol allowlist, libabigail ABI diff, signal/stderr ctests, a check that `callDepthLimitReached*` is absent from the release build's system object, fuzz targets, header compile matrix, static-archive gate | — | Closes F15; G5 | design call |
| D33 | Docs | Amend doc 14, rewrite doc 17, update CLAUDE.md, add a C quickstart | — | P27 | design call |
| D34 | How nim-bearssl is brought in | A nimble dependency pinned to an exact version (v0.3.1, which compiles clean under the battery, so no fork; S4), with a committed `nimble.lock` recording commit and checksum. If our warning-as-error battery trips on its code, pin a fork commit rather than vendor | Vendored copy; pinned git submodule | P26 standard tooling. Matches the direction of tracker D4 and the `jmap_client.nimble` comment on nim-results. Upstream fixes arrive by bumping one pin | owner |
| D35 | Session object model | Immutable sessions, replaced explicitly. Refetching or rotating credentials yields a new session; exchanges copy the fields they need when created | Shared snapshots with atomic refcounts; one mutable thread-confined session | Immutability by default; borrows never invalidated; one session readable from several threads without atomics | owner |
| D36 | Scope of the environment and host-state anti-goals | They bind jmap's own code. The driver documents exactly what libcurl does process-wide; the core-only product meets them absolutely | Private statically linked libcurl; the host calls `curl_global_init` | Achievable with the system libcurl, while embedded and core-only users get the strict guarantee | owner |
| D37 | Response decoding | Typed streaming decode on a fork of Status's `nim-json-serialization`, patched to compile under the project's battery; the owner upstreams the fixes later | Own decoder on `std/parsejson`; `std/json` tree + pre-scan ceiling | Measured ~8× less peak memory than a `std/json` tree; an exact memory ceiling; a maintained, fuzzed, JSONTestSuite-compliant parser | owner |
| D38 | Malformed items | Fail per entity. The bad entity is reported as an item-level failure and the rest is delivered. Structural envelope errors still fail the response | Per method call; whole response | One bad message can't make an inbox unlistable; lenient on receive | owner |
| D39 | Diagnostic lifetimes | Objects that complete once keep one final diagnostic; builders keep an append-only list; session-level operations return an owned `jmap_error_t` | Copy out on read; last error per object | One lifetime rule everywhere (§6.6) | owner |
| D40 | One-shots | In the core, as composite exchanges; the driver runs them | Driver only | Driverless and event-loop builds get them too (P7 everywhere); DRY | owner |
| D41 | Static archive | Ship one, as a single pre-linked object with every non-`jmap_*` symbol localised, gated by linking beside another static Nim library. None on MSVC, which ships the DLL only (§7.4) | Shared only; plain static archive | RTOS users link statically; F1 stays closed | owner |
| D42 | Driverless builds | Two named products: `libjmap_client` (core + driver) and `libjmap_client_core` (no network dependencies); one header, with `JMAP_HAVE_DRIVER` from a generated `jmap_client_config.h` | One name with symbols missing; always include the driver | Honest ABI identity; embedded installs only the core | owner |
| D43 | 32-bit | Designed for. Checked by a compile-only H20 run for a 32-bit target plus the existing narrowing audits; execution waits for the multi-target work | Run 32-bit tests now | Keeps the deferred multi-target scope deferred | design call |

## 5. Constraints

- **Compiler settings.** Nim 2.2.14 with `--mm:arc`, `--threads:on`,
  `--panics:on`, `strictDefs`, `styleCheck:error` and the project's
  warning-as-error battery. Never loosen compiler or analyser settings
  (CLAUDE.md). Dependencies that trip the battery are fixed in a fork
  (D34, D37); suppressions are not added. One known gap is left as it
  is: Nim compiles every C file with `-w`, so jmap's own C (the allocator
  trampolines) and BearSSL's C build with warnings off (doc 19 S1a, S4,
  S8).
- **Purity.** L1–L3 are pure: `func` only, `{.push raises: [],
  noSideEffect.}`, and `{.experimental: "strictCaseObjects".}` in every
  `src/` file. The sans-I/O core (§6.2) and the typed decoders (§6.5) are
  held to the same rules. The spike in §8 showed that a pure, non-raising
  `func` can wrap `nim-json-serialization`'s decoder, catching its
  exceptions at the boundary. A decode wrapper binds the decoded value
  with `let` before `ok(…)`, never `ok(decode(…))`: Nim 2.2.14's ARC leaks
  a raising call's in-place `result` (Nim #26094; doc 19 S6). For the same
  reason a reader returns what it reads through a `var` parameter, never
  through `result` (Nim #25919).

  Two documented exceptions, enforced by review because the compiler's
  purity check proves nothing at these foreign boundaries:
  - **Readers** *(amended for phase 2)*. The exception covers the readers
    of one format of our own and nothing else. `JmapJson` is a
    nim-serialization format whose reader, `JmapReader`, holds the
    library's lexer beside the limits, the remaining budget and the
    current path; it never uses the library's `JsonReader`. Its
    `readValue` overloads are `proc` under `{.push raises: [].}` in
    dedicated reader modules (`read_*.nim`, beside the `serde_*.nim`
    modules whose encoders stay pure). They cannot be `func`, because
    faststreams' stream procs are not `noSideEffect`. A reader module is
    imported only by another reader module or by one of **three pure
    doors**: `serialisation/decode.nim` holds the generic doors
    (`decodeBody`, `decodeSlice`, `decodeResponse`) with the core
    readers, and `protocol/decode_methods.nim` and `mail/decode_mail.nim`
    re-export them with the readers of their layer. Three, not one,
    because a generic finds an entity's reader in the scope of the module
    that instantiates it, and the core never imports `mail/` (doc 20 B1).
    The doors compile as `func` only because nim-serialization's `decode`
    wraps the read in its own `{.noSideEffect.}:` block; two `reject`
    tests show that a reader called any other way from a `func` does not
    compile (doc 20 Q1). Lint H23 (`just lint-reader-modules`) holds the
    import rule; it also holds that nothing under `src/` casts
    `noSideEffect` away or opens a `{.noSideEffect.}:` block, that
    readers, doors and the scanner contain no cast of any kind and import
    no `std/json`, and that `parseJson` and tree `fromJson` decoders
    appear nowhere under `src/`.
  - **BearSSL calls** are pure by inspection. nim-bearssl marks every C
    import `noSideEffect`, the OS entropy seeder included, so a `func`
    could read OS entropy and the compiler would accept it. The seeder is
    placed outside `noSideEffect` code by hand (doc 19 S4).
- **nimalyzer.** Its rules are never relaxed; complexity is handled by
  decomposition.
- **Errors.** Railway-oriented, via `nim-results`; no exceptions cross a
  layer.
- **Dependencies after the uplift** *(amended for phase 2, which pinned
  the decode set)*. `jmap_client.nimble` requires each fork by URL and
  full commit, the head of its `jmap-client/battery` branch; nimble
  resolves the rest by name, and `nimble.lock` is committed. A branch may
  carry more than one commit, one per separately upstreamable change
  (§15).
  - `nim-results`: forked (`aryonoco/nim-results`, `7aee79c`, one commit
    on upstream 0.5.1 carrying the strictCaseObjects case-wraps and the
    pure defect-value probe that `vendor/nim-results` held), and locked by
    URL like the other forks. `vendor/` and its path switch in
    `config.nims` are gone, so one copy of the library serves jmap and
    the `nim-json-serialization` chain, which asks for `results` by name.
    Lint H24 (`just lint-one-results`) compiles a probe importing every
    decode dependency and fails unless exactly one `results.nim` is
    compiled, the one whose checksum the lock records. This follows
    tracker D4's devendoring direction.
  - `nim-bearssl`: v0.3.1, pinned exactly (`requires "bearssl == 0.3.1"`)
    and locked (D34); it compiles clean under the battery, so no fork. Its
    BearSSL C sources are compiled in. `nimble lock` pins nim-bearssl's
    commit, whose git submodule link pins BearSSL's C; nimble's checksum
    does not cover the submodule. jmap relies on that submodule link (a
    SHA-1 commit pin) and adds no digest gate over the C sources. The C
    is therefore only as trustworthy as the fetch: a missing tree surfaces
    as a C compile error, not a lock error, and an altered one passes lock
    verification (doc 19 S4).
  - `nim-json-serialization`: forked (`aryonoco/…`, branch
    `jmap-client/battery`), pinned at `f9b0b11`, two commits on upstream
    v0.5.0. The first (`49fa64d`, doc 19 S7) fixes the `Uninit` sites the
    battery trips. The second adds two reader flags, both off by default,
    in upstream's flag style: `rawControlChars` accepts U+0001 to U+001F
    raw inside strings, and `leadingZeros` accepts leading zeros on a
    number's integer part. Upstream's suite passes on the patched tree
    with the flags off in the four `--threads` × `--mm` combinations, and
    the commit adds tests for both flags on. The ten further `Uninit`
    sites the probe found (doc 20 Q8) are in reader-level procs our
    reader never calls, and are not patched.
  - `nim-serialization`: forked, `e3f2831`, one `Uninit` commit, unchanged
    from doc 19 S7.
  - `nim-faststreams`: forked in phase 2 (`aryonoco/nim-faststreams`),
    `393c6d7`, one commit on upstream 0.6.0 that stops it computing
    `NULL + 0` when an input is built from an empty string, which the
    fail-closed UBSan fuzz gate stops on (§9). A second `NULL + 0`, on the
    output side (`buffers.nim`), is not reached by decoding and is left.
  - `nim-stew` is locked unmodified from status-im, and `nim-unittest2`
    joins the lock as a transitive dependency (doc 19 S6, S7).
  - All four forks' patches are listed for the owner to report upstream
    in `docs/TODO/upstream-reports.md`, with the library defects doc 20
    found.
  - libcurl 7.87.0 or later (`CURLOPT_QUICK_EXIT`,
    `CURL_WRITEFUNC_ERROR`), from the system, linked normally, in the
    driver product only (D42). Creating a driver checks
    `curl_version_info` and fails with a typed error below 7.87.0, which
    covers the option-only gap that linking cannot see. The floor is
    taken from curl's documentation; it is confirmed by one run against
    7.87.0 before phase 3 closes (doc 19 S2a).

  This changes CLAUDE.md's "one dependency" rule (§12).
- **Live test servers.** Stalwart, James and Cyrus all serve plain `http://`,
  so tests use the explicit cleartext opt-in (D21).
- **Known server deviations.** Cyrus advertises relative session URLs, which
  `transport/url_resolution.nim` already resolves; James is partial.
  Deviations are recorded in `known-server-deviations.md`, never papered
  over.
- **Snapshot locks.** The five locks (H13, H15, H16, H17, H19) are
  regenerated, never hand-edited, with their PR tags.

## 6. Architecture

### 6.1 Layers after the uplift

| Layer | Contents | Effects |
|---|---|---|
| L1 types | Domain types, errors, credentials, budgets, strings | Pure |
| L2 serde | Typed streaming decode of responses on the forked `nim-json-serialization` (D37), with UTF-8 validation and memory accounting in our readers; request encoding | Pure, except the reader modules (§5) |
| L3 protocol | Request builder, typed method calls and results, back-references | Pure |
| L3c core engine (new) | Sans-I/O state machines: session bootstrap, API exchange, blob upload/download, composite one-shot exchanges, the EventSource parser, push payload decoding, autodiscovery helpers | Pure: no sockets, threads, clocks, allocator choice or environment |
| L4 driver | Blocking executor over libcurl: performs exchanges, deadlines, cancellation, TLS/proxy configuration, trace events, EventSource listening, blob streaming | Imperative shell; driver product only (D42) |
| L4 crypto | Pluggable crypto interface with the BearSSL default | Pure over caller-provided randomness, by inspection (§5), except the default RNG seeder |
| L5 C ABI | Generated exports and header over L1–L4 | Boundary |

The Nim public API mirrors the same split. Nim users drive the core directly,
or use the driver. Four things are retired (D12, D31):
- `std/httpclient`
- `Transport` and `SendProc`
- the `JmapClient` blocking `send`
- the `std/json` tree on the receive path

Request encoding may stay on `std/json`, because request bodies are small
and bounded by `maxSizeRequest`. Whether to move encoding to the forked
library's writer is left to the builder (§14).

### 6.2 The sans-I/O core

The core never performs I/O. It turns intent into HTTP requests, and HTTP
responses into typed results.

**Objects.** These are shapes; the exact names are fixed per phase under the
§7.1 rules.
- `jmap_session_t` — immutable (D35). Holds credentials, the parsed Session
  resource (capabilities, accounts, URL templates, limits), budgets and the
  cleartext opt-in.
- `jmap_request_t` — transient builder. Per-method `add` functions take an
  opaque per-method argument builder and return a typed call reference.
  Back-references take a call reference. Freezing a request yields an
  exchange.
- `jmap_exchange_t` — one protocol operation needing one or more HTTP round
  trips. Kinds:
  - session bootstrap, following redirects
  - an API request
  - a session refetch
  - a blob upload or download
  - a composite one-shot (D40)
- `jmap_http_request_t` and the response input:
  - a request view the exchange emits: method, absolute URL, header list,
    body view
  - response input fed back by the caller: status, headers and body chunks
- `jmap_response_t` — the typed results of a completed API exchange. Each
  method has readers that take its typed call reference.
- `jmap_eventsource_t` — the EventSource stream parser.
- Push objects — subscription keys and the payload decoder.

**The exchange contract.**
1. An exchange emits an outgoing HTTP request.
2. The caller performs it however it likes, then feeds back the status, the
   headers, the body chunks and end-of-body.
3. The exchange then either emits another request or completes, with a
   result or an error status.

A transport failure (network, TLS, timeout, cancelled) is fed back as an
input outcome; that is how network statuses enter the taxonomy of §6.4. The
exchange is an explicit state machine: needs request sent, awaiting response,
needs blob bytes (composite uploads), done. Feeding something an exchange is
not waiting for is `JMAP_E_MISUSE`. The phase plan decides whether to encode
these states in Nim types (P16, P21).

**Composite exchanges (D40).** One-shots are composite exchanges that run a
whole workflow:
- connect: bootstrap, following redirects
- query-then-get
- the sync loop, which repeats while `hasMoreChanges` is true
- mark, move and destroy
- send with attachments and replies: upload blobs, then Email/set, then
  EmailSubmission/set
- download

When a workflow needs caller-held bytes, the exchange emits an upload
request marked "body: blob *k* supplied by the caller". The caller streams
blob *k* directly. The driver's one-shots simply run composite exchanges.

**Budgets on the way in.** Body chunks count against the response-size
budget as they arrive, and the exchange aborts with `JMAP_E_LIMIT` as soon as
that budget is exceeded. The typed decoders then hold every decode call
under the memory budget (§6.6).

**Blob exchanges are zero-copy (D24).**
- **Upload:** the exchange emits the URL and headers, and the caller streams
  the bytes directly. The core consumes only the small JSON reply (RFC 8620
  §6.1).
- **Download:** the exchange emits the URL, expanded from the download
  template, and the caller streams the body wherever it likes. The core only
  classifies the status and any RFC 7807 problem body.

**No clocks in the core.** Deadlines, ping liveness and retry timing live in
the driver or the caller. The core reports what it learns: Retry-After and
the ping interval.

**Autodiscovery (RFC 8620 §2.2) as pure helpers.**
- Domain → the SRV query name `_jmap._tcp.<domain>`.
- SRV answer → `https://host:port/.well-known/jmap`.
- Fallback → `https://<domain>/.well-known/jmap`.

The bootstrap exchange follows redirects. The driver performs the SRV lookup
with the platform resolver where one exists; a core-only caller uses its own
DNS.

### 6.3 Session lifecycle (D22, D23, D35)

**Sessions are immutable.** A `jmap_session_t` never changes after it is
created. Two operations produce a new session and leave the old one valid
until the caller frees it:
- refetching the Session resource
- replacing credentials (token refresh)

An exchange copies what it needs (URLs, credentials, limits) when it is
created, so it never depends on the session object's lifetime.

**Stale detection.** Every API response carries `sessionState`. When it
differs from the state the exchange was built with, the response reports the
session as stale. The caller (or the driver) then runs a refetch exchange,
which yields a new session.

**The driver's in/out session.** Driver runs take `jmap_session_t **session`
as an in/out parameter. When a refetch is needed, the driver performs it and
replaces `*session` with the new session; the old one is still valid until
the caller frees it.

**One cache.** This makes the session the single cache and closes deferred
E11.

**Credentials.**
- Accepted forms: Basic (RFC 7617), Bearer (RFC 6750), or a caller-supplied
  `Authorization` value for other schemes.
- Secrets are zeroed when freed, with `explicit_bzero` or an equivalent the
  compiler cannot optimise away.

**Cleartext (D21).**
- The core refuses to emit a credential-bearing request to an `http://` URL
  unless the session was created with the cleartext opt-in.
- A redirect from https to http is refused regardless.

**Sharing across threads.** An immutable session may be read from several
threads at once (D29). Its accessors must never touch reference counts; this
is a phase-3 rule, checked by review and by a ThreadSanitizer ctest.

### 6.4 Errors and statuses (D14, D16, D39)

Every fallible function returns `jmap_status_t`. The fine-grained taxonomy,
finalised in phase 3:

| Status | Meaning | Typical action |
|---|---|---|
| `JMAP_OK` | Success | — |
| `JMAP_E_VALIDATION` | An argument is not legal JMAP or not valid UTF-8 | Fix the input |
| `JMAP_E_MISUSE` | Caller bug: NULL, wrong state, wrong object | Fix the code |
| `JMAP_E_LIMIT` | A budget or a session-declared limit would be exceeded | Narrow the request, or raise the budget |
| `JMAP_E_CANCELLED` | Cancelled by the caller | — |
| `JMAP_E_TIMEOUT` | The deadline passed | Retry later |
| `JMAP_E_NETWORK` | Connect, DNS or reset failure | Retry with backoff |
| `JMAP_E_TLS` | TLS handshake or verification failure | Fix configuration; don't blind-retry |
| `JMAP_E_AUTH` | HTTP 401, or 403 on the session resource | Re-authenticate |
| `JMAP_E_RATE_LIMITED` | HTTP 429, or 503 with Retry-After | Wait for Retry-After |
| `JMAP_E_HTTP` | Any other non-success HTTP status | Inspect the HTTP status |
| `JMAP_E_REQUEST` | Request-level JMAP error (RFC 8620 §3.6.1, RFC 7807) | Inspect the wire type |
| `JMAP_E_PROTOCOL` | The server's response is not valid JMAP, in any phase, the session included | Report the server bug |
| `JMAP_E_METHOD` | Method-level error (§3.6.2) | Inspect the wire type |
| `JMAP_E_SET` | A single-object create or update was refused (§5.3) | Inspect the wire type |
| `JMAP_E_CAPABILITY` | The session lacks a required capability | Degrade the feature |

Rules:
- **Enumerators.** Statuses are 32-bit and values are never reused. The
  header documents that callers must treat an unknown value as an error.
- **Consistency.** The same class of input always maps to the same status,
  whatever phase it arrives in. Malformed session JSON is `JMAP_E_PROTOCOL`
  (F5).
- **`jmap_status_str()`** (renamed from `jmap_strerror`) is static and needs
  no object.

**Diagnostics.** A diagnostic is readable through typed accessors:
- kind and sub-kind
- the HTTP status
- Retry-After, in seconds
- the wire `type` string
- the RFC 7807 fields
- the offending argument or property name
- a message for humans

Where a diagnostic lives depends on the object (D39):

| Object | Diagnostic | Lifetime |
|---|---|---|
| Objects that complete once (exchange, response) | One final diagnostic | The object's lifetime |
| Builders (request, per-method argument builders, filters) | An append-only list of diagnostics, one per failed setter or add, read by count + index | The builder's lifetime; bounded by the caller's own calls on a short-lived object |
| Session-level operations and constructors (derive a session, create any object) | An owned `jmap_error_t` through an optional out-parameter | Until `jmap_error_free()` |

Per-item outcomes in `/set` results remain data on the response, not errors.
Entity-level decode failures (D38) are also data on the response (§6.5).

### 6.5 Strings, data and decoding (D15, D37, D38)

**Strings.**
- Accessors return `jmap_str_t { const char *ptr; size_t len; }` by value.
  `ptr` is always NUL-terminated as well.
- An absent value is `{NULL, 0}`; an empty one is `{"", 0}`.
- **Output** *(amended for phase 2)*. Every string leaving the library is
  valid UTF-8 by RFC 3629. Every string the decoder keeps (member values,
  map keys and raw JSON text) is checked by a strict validator of our
  own, a pure L1 `func` that refuses encoded surrogates, overlong forms,
  values above U+10FFFF and stray continuation octets. It is needed
  because the forked parser accepts raw invalid octets, and because its
  surrogate handling is incomplete: it rejects only a high surrogate not
  followed by `\u`, and turns `\udc00` and `\ud800A` into encoded
  surrogates (doc 20 Q6). `std/unicode.validateUtf8` accepts all three
  of those forms and is not used. An escaped U+0000 is kept.
- **Inputs.** Identifiers and tokens take `const char *`; they are
  validated and can never legitimately contain U+0000. Free text (bodies,
  subjects, names) takes a pointer and a length. Inputs are validated as
  UTF-8; a violation is `JMAP_E_VALIDATION`.

**Other data.**
- **Lists.** Count plus index accessors on the owning object. Index
  accessors bounds-check up to `SIZE_MAX`, as today.
- **Booleans and optionals.** Booleans are C99 `bool`. Optional scalars use
  a presence accessor (`jmap_x_has_y()`), never a magic sentinel.
- **Dates.** Exposed as the RFC 3339 string. Integer conveniences (Unix
  seconds) are added where they cannot lose information.

**Typed streaming decode (D37)** *(amended for phase 2, which built
it)*. Responses decode straight into typed values, with no intermediate
JSON tree: `parseJson` appears nowhere under `src/`, and no `std/json`
value is reachable from anything the decoder returns. Requests are still
built as `std/json` trees; they are small, bounded and ours.
- **Forward compatibility.** Unknown members are allowed, as JMAP
  requires, and are never refused for what they hold, whatever their
  depth, length or content: the structural scanner (below) finds where
  the value ends and the lexer's stream is advanced past it, using no
  stack (doc 20 B3).
- **Accepted grammar.** Lenient in what is received: everything
  `std/json` accepted, the decoder accepts. The reader passes exactly
  `allowUnknownFields`, `trailingComma`, `allowComments`,
  `leadingFraction`, `rawControlChars` and `leadingZeros`, never the
  library's default flag set, so a version bump cannot change the
  grammar.

  | Input | Outcome |
  |---|---|
  | Trailing commas; `/* */` and `//` comments; `.5`; raw U+0001 to U+001F in a string; leading zeros | accepted |
  | A UTF-8 byte-order mark before the value | accepted: the door steps over it, and offsets stay in the whole body |
  | Duplicate member names | the last wins; each repeat is read in turn and the replaced value's charge refunded, so an invalid earlier repeat is refused where `std/json` dropped it unread |
  | Text after the top-level value; two values | refused (`svkTrailingData`); the library does not check, so the reader does |
  | `+1`, `NaN`, single quotes, an empty body | refused |
  | A body that is not JSON at all | `jeProtocol`, as any other malformed response (§6.4) |
  | Raw invalid UTF-8 in a string; an ill-formed surrogate escape | **refused** (`svkInvalidUtf8`): the two tightenings, ruled by F6 and D15; inside an entity they cost that entity, not the response |

- **Numbers.** The reader reads integers itself from the lexer's token,
  because the library's typed reads are wrong for exponents: `1e2` reads
  as the integer 1 (doc 20 Q6). An integer member whose number has a
  fraction or an exponent is a wrong-kind violation, and one outside the
  64-bit range is refused. The range checks of `UnsignedInt` and `Int`
  apply through their smart constructors. No type under `src/` holds a
  float, so there is no float reader.
- **Optional members.** An `Opt[T]` member that is absent, `null` or of
  the wrong JSON kind reads as none, silently: one rule for every
  optional member, on full records, on the `Partial*` types and on the
  envelope. A member the wire may omit that the type holds with a
  default reads as its default by the same rule. The leniency is about
  the JSON kind only: a value of the right kind that is wrong inside (a
  string that is not a date, a list with a bad element) is a violation.
- **Absent versus `null`.** `Opt[T]` cannot tell an absent member from a
  `null` one. Members where RFC 8620 or RFC 8621 give `null` a meaning
  decode into the existing three-state `FieldEcho[T]` (absent, `null`,
  value) with its own reader; a wrong kind there reads as absent.
- **Smart constructors keep their privilege.** A reader reads the wire
  pieces, then calls the type's existing constructor; a refusal becomes a
  violation at that path.
- **Parser limits.** In phase 2 they are one `Limits` value set on the
  client (§6.6); phase 3 moves them to the session.
- **Invocations.** The envelope reader decodes `sessionState`,
  `createdIds`, and each invocation's name and call id. It checks that
  the arguments start as an object and records their span, `[a, b)` in
  the body, by the scanner; nothing is copied. The response keeps the
  body and the spans, private to it, and `get` decodes an invocation's
  arguments from its slice only when its typed result is asked for.
  Errors inside a slice report offsets in the whole body.
- **Raw JSON text.** Where the library keeps a value it does not model
  (`extras` on the three error types, `asRawData` on capabilities, the
  results of `addEcho` and `addCapabilityInvocation`), it keeps `RawJson`:
  the octets of the value's span exactly as the server sent them, copied
  once, charged first and valid UTF-8. It is delimited by the scanner,
  not checked to be well-formed JSON, and may hold anything the grammar
  above accepts. Only the decoder constructs it. No encoder under `src/`
  parses JSON text, so the encoders of types that now hold raw text left
  `src/` for test support.
- **The structural scanner.** A small pure L2 module over
  `openArray[char]`, with no library underneath and no recursion. It
  tracks string boundaries, backslashes, comments and a bracket depth,
  and answers where a value ends, how many elements or members it holds,
  and how long a string is between its quotes. It does not check
  escapes, numbers or literals, and does not match bracket kinds: what
  it delimits is either decoded afterwards by the lexer, which checks
  everything, or not decoded at all.

**Partial failure (D38)** *(amended for phase 2)*.
- **Where.** Entity records only: the `list` of every `/get` and of
  SearchSnippet/get; the created and updated echoes of `/set`; the
  created echoes of `/copy` and Email/import; `parsed` of Email/parse. A
  malformed element of a bare id list (`ids`, `notFound`, the `/changes`
  lists, `destroyed`) fails the method call, because a hole there would
  look like a complete answer.
- **How a bad entity is skipped.** The first read of a method result
  records each entity's span with the scanner; a list is walked in one
  pass that also checks the array's own grammar (doc 20 B2). Each entity is then decoded
  by a fresh reader over its slice, through an internal entry, called only by the doors, that trusts
  the scanner's span and so does not scan it again; the lexer still
  reads every octet and every allocation is still charged first. A
  failure inside the slice is caught at the entity, and the next entity
  starts clean. Because the scanner does not look inside strings, a
  lexical fault inside one entity costs that entity alone; the library's
  skipper would have failed the response (doc 20 Q4).
- **Which faults.**

  | Fault inside one entity | Outcome |
  |---|---|
  | wrong JSON kind for a required member; a missing required member | item failure |
  | invalid UTF-8; an ill-formed surrogate escape | item failure |
  | a string, a list or nesting over its limit | item failure |
  | a value a smart constructor refuses | item failure |
  | text that is not JSON | item failure |
  | the body ends inside the entity | the response fails |
  | the memory budget runs out | the call fails with `jeLimit` |

- **Representation.** Each result type that carries entity records
  (`GetResponse`, `SetResponse`, `CopyResponse`, `EmailImportResponse`,
  `EmailParseResponse`, `SearchSnippetGetResponse`) has a `failures`
  list of `ItemFailure`: where the entity stood (its index, or its map
  key), its id when it could be recovered, and the violation with its
  path from the method result. A failed entity appears nowhere else in
  the result. The id is recovered by a second, lenient read of that
  entity alone, taking a string `id` member wherever it sits; it is none
  when the id is itself the fault or the entity cannot be walked.
  `ItemFailure`, `ItemPositionKind` and `message(ItemFailure)` are
  public, because a public list whose elements cannot be read would lose
  the failure.
- **No silent loss.** The one-shot helpers return the failure lists with
  their results. Until phase 4 exposes item failures to C, an export
  whose result holds any fails with `JMAP_E_PROTOCOL` and `jmap_errmsg`
  names the count and the first failure. `jmap_send` is the one gap: it
  never reads the implicit Email/set `onSuccess` response, so a failure
  there is unseen (`docs/TODO/l5-c-abi-deferred-items.md`).
- **Structural failures** (the envelope, an invocation's shape, a broken
  session, a broken non-entity part of a method result) still fail with
  `jeProtocol`, which C sees as `JMAP_E_PROTOCOL`. A limit that ends a
  call is `jeLimit` (`JMAP_E_LIMIT`), wherever it is met, the arguments
  of an `"error"` invocation included.
- **Violations.** `SerdeViolation`'s wrong-kind arm names a JSON kind
  enum of our own, not `std/json`'s, and it has kinds for invalid UTF-8,
  a syntax fault, trailing data and a limit met inside an entity. A
  body-part tree nested more than 128 parts deep is still refused, as
  `svkFieldParserFailed` with a value that names the cap.

### 6.6 Memory, ownership and fatal paths (D9, D26, D37)

**One lifetime rule.** Every borrow lives exactly as long as the object it
came from, and is invalidated by nothing except freeing that object (F12).
Diagnostics follow D39. Every owned object is released only by its paired
`jmap_*_free()`, and `_free(NULL)` is a no-op.

**Budgets (D26).**
- **Request side.** Per-session limits default to the server's declared
  caps: `maxSizeRequest`, `maxCallsInRequest`, `maxObjectsInGet`,
  `maxObjectsInSet` and `maxSizeUpload`. The builder enforces them before
  anything is emitted.
- **Response side.** Library caps cover response size, nesting depth,
  string length, list length and a **per-exchange memory budget**.

  *Amended for phase 2, which built the response side.* The caps are one
  L1 value, `Limits`, built by a smart constructor (`parseLimits`).
  Every field is a positive count; there is no "unlimited" value, and a
  caller who wants none passes a large number.

  | Field | Bounds | Default |
  |---|---|---|
  | `maxResponseBytes` | the body | 50,000,000 |
  | `maxDepth` | JSON nesting levels of a typed value | 300; at most 880 (below) |
  | `maxStringBytes` | one string | `maxResponseBytes` |
  | `maxListLength` | elements of one array, members of one object | 1,000,000 |
  | `maxMemoryBytes` | one decode call | 4 × `maxResponseBytes` |

  The derived budget follows a lowered cap, and decoding costs many
  times the octets it reads: a session 15 to 19 times, a `/set` result
  over 6, a `/get` of id-only Email records about 50. So a caller who
  lowers `maxResponseBytes` towards the size of the bodies it receives
  has them refused with `jeLimit` naming `maxMemoryBytes`
  (`parseLimits(maxResponseBytes = 64_000)` cannot fetch a 15 KB
  session). The fix is to raise `maxMemoryBytes` with the cap, to some
  twenty times the largest body expected. The defaults are far from it;
  phase 3 derives budgets from the session's caps (§15).

  Inside an entity, a depth, string or list overrun is an item failure
  (§6.5); elsewhere, and for the size cap and the memory budget, the
  call fails with `jeLimit` (`JMAP_E_LIMIT`), whose payload names the
  limit, its configured value, and the path and offset when known. In
  phase 2 the limits are set when the client is built and copied into
  each dispatched response; phase 3 moves them to the session and
  defaults them from its caps, and joins the decode calls of one exchange
  under one budget. Until then a decode call is a session, a response
  envelope, one `get` of a method result, or a problem-details body, and
  the budget bounds one call, not what the application keeps.

  The size cap has two checks until phase 3: the response classifier
  enforces `maxResponseBytes` for every transport, before it looks at the
  HTTP status, and the built-in transport keeps its own cap and early
  check (zero there still means none), reported as
  `tekResponseTooLarge` and surfaced as `jeLimit`. `initJmapClient`
  passes the limits' cap to the transport it builds; an application that
  sets them apart gets the smaller.

  **What the memory budget means.** It is an upper bound on the octets
  the library requests from the allocator on behalf of one decode call.
  It excludes the body, the allocator's own overhead, and a fixed
  allowance of 4,096 octets per call for the stream object and one
  exception. The original wording here ("exact … no calibration of Nim
  internals is needed") did not survive measurement: a count by `sizeof`
  and length was exceeded by the heap 1.8× to 6.9× (doc 20 Q2).

  It holds because the reader charges capacity, not length, and always
  before the allocation:
  - **Lists** are counted by the scanner first and allocated once at that
    size; nothing grows.
  - **Strings** are measured by the scanner between their quotes (the
    decoded form is never longer) and allocated once.
  - **Maps and sets** are our own (below), allocated once from a counted
    size.
  - **Item failures, spans and raw text** are charged like anything
    else; the reader's own path and key buffers are charged as they grow.
  - **Smart constructors** the reader calls may allocate on their own (a
    lower-cased copy, a URI template's variable set, the rejected value
    inside a `ValidationError`); the reader charges a bound for each
    before the call.
  - **Refunds.** A replaced duplicate member and a failed entity's
    half-built value are refunded when freed.

  Two constants of Nim's are restated, the 8-octet capacity word of a
  seq or string payload and a string's terminator, and a test fails
  closed if either changes. A counting allocator linked in by `--wrap`
  checks the bound on real emails and sessions and on the amplifying
  inputs (lists of zeros, of empty objects, of maps): peak requested
  never exceeds peak charged plus 4,096, and a decode refused at half its
  budget never requested more than the budget plus 4,096.

  **Maps and sets of our own.** `WireMap[K, V]` and `WireSet[T]` are L1
  containers, immutable once built from a counted run of pairs, iterated
  in wire order, with lookup better than linear and no operation that
  raises. Every map or set the decoder fills is one (the session's
  account maps and capability sets, `createdIds`, the `/set`, `/copy` and
  import result maps, `parsed`, the email maps, and the insides of
  `KeywordSet`, `MailboxIdSet`, `NonEmptyMailboxIdSet`, the
  delivery-status map, the submission-parameter maps and a URI template's
  variable set). `std/tables` allocates 64 slots for a one-entry map, and
  two such maps per email were 83% of the heap on realistic input (doc 20
  Q2). Maps the application builds to send stay `std/tables`.
- **Stack depth** *(amended for phase 2)*. Measured: typed records cost
  1.5 to 2 Nim frames per JSON nesting level, the library's skipper 2,
  and the scanner none; the fixed cost is under 25 frames (doc 20 Q5).
  The rule the limits constructor enforces is that `2 × maxDepth + 25`
  leave 200 of the 2,000 frames a debug build allows, so `maxDepth` may
  not exceed 880, and the default of 300 needs about 625. Every recursive
  reader is held to two frames per level: the filter reader was cut from
  five frames per operator node to three for its two levels, and a test
  decodes nesting at 880 in a debug build. `maxDepth` counts JSON levels,
  not body parts: the existing cap of 128 body parts, about 256 levels,
  stays as it is. Unknown members are skipped by the scanner and so are
  not held to `maxDepth` at all (§6.5).
- Exceeding any budget outside an entity is `JMAP_E_LIMIT`.

**Allocator hooks.**
- `jmap_global_set_allocator()` installs malloc, realloc and free plus user
  data, for the Nim runtime and for libcurl itself (through
  `curl_global_init_mem`, only when jmap initialises libcurl first). Not
  for libcurl's dependencies (OpenSSL, nghttp2, zlib and others), which
  allocate through libc or their own hooks.
- The shape stays malloc, realloc and free plus user data (D9): no
  `calloc`, which jmap synthesises, and no sizes on free, so hosts with
  sized-free allocators track sizes themselves.
- Each of the two setters, this one and `jmap_global_set_fatal_handler()`,
  succeeds at most once per process. A second call, a NULL argument, or a
  table with a NULL member returns `JMAP_E_MISUSE` and changes nothing.
  The allocator setter must also precede the first call that starts the
  runtime (§6.7): starting seals the table, and afterwards the setter
  fails the same way, as it does after cleanup. The static reads
  (`jmap_version`, `jmap_strerror`) never start the runtime and never
  seal the table, so a host may call them first. The fatal setter may
  come before or after the start, and after cleanup.
- The header says, in these words (D36): "The allocator installed with
  `jmap_global_set_allocator()` reaches libcurl only if jmap performs the
  process's first libcurl global initialisation. If the host, or another
  library, has already called `curl_global_init()` or
  `curl_global_init_mem()`, libcurl keeps the allocator it was given
  then, and jmap cannot detect this: `curl_global_init_mem()` returns
  success either way. jmap's own allocations still use the installed
  hooks. The hooks never cover libcurl's dependencies (its TLS library
  and so on), which allocate through their own mechanisms."
- BearSSL's crypto modules (`bearssl/abi/*`) allocate nothing. jmap never
  imports `bearssl` or `bearssl/brssl`, whose `abi/brssl.c` calls
  `malloc` and `free`; a fail-closed `nm -u` gate over the BearSSL
  objects enforces it.
- **Foreign frees.** jmap never frees memory that libc allocated on its
  behalf. Under the redirect such a `free` would hand the host's
  `free_fn` a pointer it never allocated (seen with
  `std/os.expandFilename` freeing the result of `realpath(…, NULL)`). Two
  gates enforce it: a banned-import lint (`std/os` and similar) and a
  banned-symbol check on the generated C for libc functions that return
  malloc'd buffers (`realpath`, `getline`, `getcwd`, `asprintf` and
  similar).
- The mechanism is a forced-include redirect of the C allocation calls to
  internal trampolines, with the hook table sealed before the Nim runtime
  starts (doc 19 S1a).
- This is a documented, set-once exception to P10.

**Fatal paths.** Genuinely unrecoverable conditions are a true out-of-memory
and an internal bug check. On either:
1. the optional fatal callback, set once with
   `jmap_global_set_fatal_handler()` (a documented exception to P11), is
   called with a static reason string
2. then `abort()` is called

The callback runs on the thread that hit the condition, which may be any
host thread. It may run with the heap exhausted, so it must not allocate
through jmap and should restrict itself to async-signal-safe work. It can
be set before or after first use. A fatal condition raised inside the
callback skips it and aborts. The reasons are exactly `"out of memory"`
and `"internal bug check"`; a Defect raised while allocation is failing
surfaces as `"out of memory"`. Signals (a nil dereference, a real stack
overflow, a crash in a host callback) bypass the callback and reach the
host's handlers; jmap owns no signal disposition.

A release build never calls `exit()` and never writes to stderr. It is
built with `--stackTrace:off`, which removes Nim's call-depth check, the
one path to either that neither fatal hook dominates (doc 19 S1b). A
debug build keeps `--stackTrace:on` for its tracebacks, and with it that
check: at a call depth of 2,000 it prints a traceback to stderr and calls
`exit(1)`, consulting neither hook. This is a conscious trade-off.
Tracebacks while developing are kept, at the price of the first anti-goal
of §2.3 holding only for release builds; the stack-depth budgets keep
untrusted input from reaching the limit, but jmap's own deep recursion
elsewhere could still reach it in a debug build. With stack traces off, a
real stack overflow in a release build is a silent SIGSEGV that reaches
the host's handlers; the same budgets keep untrusted input from causing
one.

**Secrets.** Credentials, push private keys and auth secrets are zeroed when
freed.

### 6.7 Initialisation and threading (D8, D29)

**Initialisation.**
- **No init call.** The first call to any function that starts the
  runtime starts it. That is every exported entry point except five that
  never do: `jmap_version`, `jmap_strerror`, the set-once setters
  (`jmap_global_set_allocator`, `jmap_global_set_fatal_handler`) and
  `jmap_global_cleanup`. Starting is thread-safe and happens once:
  `pthread_once` (`InitOnceExecuteOnce` on Windows, by design) around the
  Nim runtime entry point, renamed with `--nimMainPrefix`. The five
  never start it, because `NimMain` itself allocates and the hooks must
  be sealed and installed before it runs (doc 19 S1a, S1b); they touch no
  Nim runtime state.
- **The guard.** Every other export begins with the same guard, the
  accessors and the `_free` family included. H18 checks it for as long
  as the header is hand-written.
- **libcurl.** In the driver product, initialisation also calls the
  reference-counted `curl_global_init` (D36).
- **Failure** surfaces as a status from whichever call ran first. In
  phase 1 starting cannot fail: its one failure, out-of-memory, is fatal
  (§6.6).
- **Cleanup.** `jmap_global_cleanup()` is optional and final, for leak
  checkers at process exit. From Unstarted it moves straight to
  Finalised without starting the runtime; from Started it runs the
  renamed `NimDestroyGlobals`. Every handle must be freed first, and no
  other thread may be inside the library. It tears down jmap's runtime
  only and never calls `curl_global_cleanup`. A name lookup abandoned under
  `CURLOPT_QUICK_EXIT` (§6.8) leaves a detached libcurl thread running
  until the system resolver returns, and jmap may not be the process's
  only libcurl user. The header documents that thread, and that the host
  must not unload libcurl or call `curl_global_cleanup` while one may be
  alive. The cost is that leak checkers may report libcurl's global state
  at exit (doc 19 S2a).

**Lifecycle.** The library is in one of three states, process-wide:

| State | Meaning |
|---|---|
| Unstarted | Nothing has run. The allocator table is open |
| Started | The initialiser ran exactly once: it sealed the allocator table, installed the fatal hooks, then ran the renamed `NimMain` |
| Finalised | `jmap_global_cleanup()` has run. The runtime is never restarted |

In Finalised, a function that returns a status returns `JMAP_E_MISUSE`;
an accessor returns its absent value without reading the handle it was
given, which points into a torn-down runtime; a `_free` function does
nothing. The static reads work as always, the fatal setter works under
its once rule, the allocator setter returns `JMAP_E_MISUSE`, and a
second cleanup is a no-op.

**Threading.**
- **Mutable objects** (requests, exchanges, responses, the driver) are
  confined to one thread at a time and may be moved between threads.
- **Immutable sessions** may be read from several threads at once (D35).
- **Thread-safe pieces:** exactly three — initialisation, the set-once
  settings (allocator, fatal callback, any global crypto override), and
  `jmap_cancel_t` (§6.8).
- **Callbacks.** The core never invokes callbacks. The driver invokes its
  trace, stream and event callbacks only on the calling thread, during a
  driver call.
- **Re-entrancy.** A callback must not free the object whose call is running
  it. The driver detects this, and the outer call returns `JMAP_E_MISUSE`
  rather than leaving a use-after-free. This closes deferred E12.

### 6.8 The driver (D10, D20, D25, D30, D31, D36)

The driver is a blocking executor over libcurl. It exists only in the
`libjmap_client` product (D42).

- **Running.** `jmap_driver_run(driver, &session, exchange, deadline,
  cancel)` runs any exchange to completion, composite one-shots included.
  The deadline and the cancel token are optional per call.
- **Configuration.** A typed driver-config object is the one configuration
  surface (P17):
  - TLS: always verified, with the CA bundle or path, client certificate and
    key (mTLS), and minimum TLS version as options
  - proxy: an explicit URL or none, and its no-proxy list; the host's
    `NO_PROXY` is never consulted
  - the user agent
  - connect and DNS timeouts
  - HTTP/2 preference

  The driver sets every per-handle libcurl option that stops libcurl reading
  the environment, the proxy variables included.
- **Environment (D36).** The header documents exactly which process-wide
  inputs libcurl and its TLS library still consult, because no per-handle
  option disables them:
  - `SSLKEYLOGFILE` (verified in the system libcurl 8.14.1; read once by
    libcurl's global initialisation, and when set it writes every TLS
    session's secrets to that file; no option disables it)
  - OpenSSL's configuration file (`OPENSSL_CONF`, else OpenSSL's default
    `openssl.cnf`), loaded by the same initialisation, a missing file
    ignored silently
  - `CURL_SSL_BACKEND`, only in libcurl builds with several TLS backends
  - whatever libcurl's own dependencies read when they are loaded, which
    varies by distribution

  The core-only product consults none of them. jmap neither suppresses
  OpenSSL's configuration loading nor replaces OpenSSL's allocator: both
  are process-global OpenSSL state that the host may rely on, so they are
  documented, not changed (doc 19 S2b).
- **Deadlines** are total wall-clock limits for the whole exchange, DNS
  included, not per socket read (F7). The driver sets
  `CURLOPT_QUICK_EXIT`, so an abandoned name lookup never holds up a
  deadline or cancellation; the lookup's thread lives on, detached, until
  the system resolver returns (§6.7, "Cleanup").
- **Cancellation (D20).** `jmap_cancel_t` is an atomic flag. Firing it is
  an atomic store and nothing else, so it is async-signal-safe and a
  SIGTERM handler may fire it. The driver runs libcurl's multi interface
  in a loop of `curl_multi_perform` and `curl_multi_poll` with a timeout
  of at most 50 ms, checks the token after every poll, and returns
  `JMAP_E_CANCELLED` within that bound (p99 58 ms measured), whichever
  thread receives the signal. libcurl's progress callback is not used for
  this: with the easy interface it runs about once a second on an idle
  connection (p99 952–1,005 ms; doc 19 S2a).
- **Redirects.**
  - The driver does not let libcurl follow them; it feeds each one back to
    the exchange.
  - The exchange applies RFC 8620 and cleartext policy and strips credentials
    on cross-origin hops.
- **Retries.** None are automatic, except the session refetch of §6.3.
  Retry-After reaches the caller through the diagnostic.
- **Streaming.** Blob upload and download stream through per-call read and
  write callbacks: callback plus user data (P11).
- **EventSource.**
  `jmap_driver_listen(driver, &session, eventsource, on_event, userdata,
  cancel)` blocks while delivering events. It:
  - reconnects with `Last-Event-ID` and backoff
  - chooses `closeafter` and `ping` with defaults the caller can override
  - uses the ping interval for liveness
- **Connection reuse.** Each driver owns one libcurl multi handle and one
  easy handle, reused across exchanges; the multi handle holds the
  keep-alive cache.
- **Trace callback.** One callback per driver receives structured events:
  - exchange start and end
  - HTTP request and response metadata
  - status, bytes and duration
  - redirect hops
  - session refetches
  - EventSource reconnects

  Raw bytes are one event type, with `Authorization` redacted. This replaces
  `jmap_set_debug_callback`.
- **No SIGPIPE.** The driver sets `CURLOPT_NOSIGNAL`, so libcurl never
  touches signal dispositions (with it unset, libcurl sets SIGPIPE to
  `SIG_IGN` for each transfer). libcurl 8.14.1 with OpenSSL on Linux was
  measured sending with `MSG_NOSIGNAL` over HTTPS; other platforms and TLS
  backends need their own check (doc 19 S2b).

### 6.9 Push (D3, D4)

**EventSource (RFC 8620 §7.3).**
- The core's parser takes text/event-stream bytes incrementally.
- It emits typed events: `state`, carrying a StateChange decoded into
  accountId → type → state, and `ping`, carrying the interval. It tracks the
  last event id.
- It works with any loop; the driver's `listen` is a convenience over it.

**PushSubscription (RFC 8620 §7.2).** These parts are in Nim L1–L3 and in
the C builder:
- PushSubscription/get and /set, with `expires` and `types`. The builder
  rejects a push `url` that does not begin with `https://`
  (`JMAP_E_VALIDATION`), as RFC 8620 §7.2 requires. An `updated` entry of
  `null` does not mean the `expires` was accepted as sent (Stalwart clamps
  it and still reports `null`), so the builder docs tell clients to read
  `expires` back with `/get`. Stalwart's report is recorded as a server
  deviation (RFC 8620 §5.3, an *inferred* reading)
- a `deviceClientId` helper, computed as the secure hash the RFC recommends
- the verification flow: a PushVerification payload decoder, plus a builder
  helper that sets `verificationCode`
- a decoder for StateChange and PushVerification bodies received by the
  application's own HTTPS endpoint. Decryption is chosen by whether the
  subscription has keys, not by `Content-Encoding`, and the decoder does
  not require a well-formed `Content-Type` (James's encrypted
  PushVerification omits `Content-Encoding` and sends
  `application/json charset=utf-8`)

**Encryption (RFC 8291 over RFC 8188 aes128gcm).**
- The library generates a P-256 key pair and a 16-byte auth secret, exports
  the `p256dh` and `auth` values for the subscription, and decrypts incoming
  payloads.
- It exports `p256dh` (the 65-octet point) and `auth` in URL-safe base64
  with padding (RFC 4648 §3.2, as RFC 8620 §7.2 cites); imports accept
  padded or unpadded. James accepts `p256dh` only as an X.509
  SubjectPublicKeyInfo, which is recorded as a server deviation and not
  supported (doc 19 S5).
- Decryption failures are named, one variant each: `headerTruncated`,
  `recordSizeTooSmall`, `keyIdNotP256Point`, `invalidPublicKey`,
  `recordTruncated`, `multipleRecords`, `authenticationFailed` and
  `paddingDelimiterInvalid`. Every one is reachable (doc 19 S4).
- Private key material can be exported and imported, so subscriptions
  survive restarts. It is zeroed on free. The header documents that the
  caller must store it securely.

**Crypto interface.**
- A small table: random bytes, P-256 key generation, ECDH, HKDF-SHA-256,
  AES-128-GCM decrypt.
- The default implementation is BearSSL via the pinned nim-bearssl
  dependency (D34). Its crypto modules allocate nothing (§6.6). jmap calls
  BearSSL implementations by name: AES is `br_aes_ct64`, GHASH
  `br_ghash_ctmul64`, and P-256 comes from `br_ec_get_default` (the only
  default selector allowed), which is `br_ec_p256_m64` on 64-bit gcc and
  clang targets and `br_ec_p256_m31` otherwise. All are constant-time by
  BearSSL's documentation. A gate checks the core object for `br_*_get*`
  references, allowlisting `br_ec_get_default` (doc 19 S4, S8).
- An alternative (FIPS OpenSSL, Mbed TLS/PSA, a secure element) is installed
  by a per-session override or by `jmap_global_set_crypto()` (set-once). The
  phase plan chooses which, preferring per-session (P10).
- RFC 8291's own test vectors gate it.

### 6.10 Blob (RFC 8620 §6) and RFC 8621 integration

- **Endpoints.** Upload (§6.1), download (§6.2) and Blob/copy (§6.3) are in
  both Nim and C, through the zero-copy exchanges of §6.2.
- **Email/import and Email/parse** become usable end to end, because blob
  ids can now be produced.
- **Attachments, both ways.** Sending uploads the blobs, then creates the
  email with blob references in its body structure; the composite send
  one-shot does this. Receiving takes the blobId from the body structure and
  fetches it with a download exchange.

### 6.11 Coverage (F10)

Every RFC 8620/8621 method, entity property and argument is reachable from C.

**Methods.**
- Core/echo
- Blob/copy
- PushSubscription/get and /set
- Mailbox get, changes, query, queryChanges, set
- Thread get and changes
- Email get, changes, query, queryChanges, set, copy, import, parse
- SearchSnippet/get
- Identity get, changes, set
- EmailSubmission get, changes, query, queryChanges, set
- VacationResponse get and set

**Endpoints.** Upload, download and EventSource.

**Querying.**
- Paging: `position`, `anchor`, `anchorOffset`, `limit`, `calculateTotal`
  and `collapseThreads`, with `total` and `queryState` on results.
- Filters and sorts: the full filter grammar (AND/OR/NOT trees) and every
  sort comparator.

**Email.** Every property is reachable:
- all address fields
- keywords and mailboxIds
- the full body structure and body values
- parsed header forms

That makes reply, reply-all and forward possible. Threading headers
(`inReplyTo`, `references`) are set when an email is created.

**What the Nim side already has.** L3 has builders for every RFC 8621 method
and Core/echo. New work: Blob/copy, PushSubscription, upload, download,
EventSource and autodiscovery.

**One-shots.** The one-shots (D40, P6) are composite exchanges in the
generated surface. They never acquire semantics JMAP lacks.

## 7. The C ABI

### 7.1 Conventions (D17, D28)

- **Functions:** `jmap_<object>_<verb or property>`, for example
  `jmap_request_add_email_query`, `jmap_email_subject`, `jmap_session_free`.
- **Types:** every type name ends in `_t` (`jmap_session_t`,
  `jmap_status_t`, `jmap_str_t`). The POSIX reservation of `_t` names is
  acknowledged as a conscious trade-off for collision-free naming.
- **Enumerators:** `JMAP_<CONCEPT>_<VALUE>`; statuses are `JMAP_OK` and
  `JMAP_E_*`.
- **Fallible functions** return `jmap_status_t` and deliver results through
  out-parameters. A failed call leaves every out-parameter untouched.
- **Pure read accessors** return values directly and are defined for every
  input, NULL included (they return the absent value).
- **Header macros:**
  - `JMAP_API` — visibility, plus dllexport/dllimport on Windows
  - `JMAP_NODISCARD` — C23 `[[nodiscard]]`, falling back to
    `__attribute__((warn_unused_result))`
  - `JMAP_NONNULL(...)`
  - `JMAP_DEPRECATED(msg)`
- **Version checks:**
  - compile time: `JMAP_VERSION_MAJOR/MINOR/PATCH`, `JMAP_VERSION_NUMBER`
    and `JMAP_CHECK_VERSION(a,b,c)`
  - run time: `jmap_version_number()` and `jmap_version_str()`, so a program
    can refuse an incompatible library
- **Build-product identity:** `jmap_client_config.h` (generated per product)
  defines `JMAP_HAVE_DRIVER`. The driver section of the header is guarded by
  it (D42).
- **Language floor.** The header requires C99 (`stdint.h`, `stdbool.h`,
  `stddef.h`). It compiles warning-free under `-pedantic` as C99, C11, C17
  and C23, and as C++11, C++17 and C++20.
- **Enums** are 32 bits, asserted by `_Static_assert` in the C suite.

### 7.2 Request builder (D11)

- **Argument setters.** Each method has an opaque argument builder with one
  typed setter per argument. For example,
  `jmap_email_query_args_set_limit(args, uint32_t)` and
  `jmap_email_query_args_set_filter(args, const jmap_filter_t *)`. Setters
  validate immediately; a failure appends a diagnostic to the builder (D39,
  F13).
- **Adding a call.** `jmap_request_add_<method>(req, args, &ref)` returns a
  typed `jmap_<method>_ref_t`.
- **Back-references.** Arguments that accept a back-reference have a setter
  taking the earlier call's ref and the result path. These are typed per
  pairing wherever the generator can, for example "ids from the query's
  `/ids`".
- **Limits.** The request enforces `maxCallsInRequest` and the request-size
  budget.
- **Freezing** produces an exchange. A frozen request cannot be added to
  (P21).
- **Results** are read from the `jmap_response_t` by ref, through typed
  per-method readers and entity views. Item-level decode failures (D38) have
  their own readers.

### 7.3 Generation (D13)

Each entity, method and argument is declared once, in a Nim-side spec table,
with:
- name
- C type
- nullability and presence rule
- ownership and lifetime class
- validation rule
- RFC section
- doc text

A generator turns the tables into:
- the Nim export procs (`{.exportc, dynlib, cdecl, raises: [].}`)
- `include/jmap_client.h`, with prose taken from the tables
- the per-product `jmap_client_config.h`
- the exported-symbol allowlist

Sections that carry semantics rather than mechanics (lifecycle overview,
error model, driver, push) are hand-written prose blocks in the generator's
inputs and appear in the header verbatim.

The generated header is committed and reviewed through H19. H18 checks the
inventory both ways, and H20 cross-checks against `nim c --header`. H20
learns struct-by-value types (`jmap_str_t` is returned by value, D15)
and, because `exportc` names reach the emitted header, compares pointee
types too. The generator has its own tests, and its output must be
deterministic.

The generator is a separate Nim program that imports the spec tables
(spike S3, doc 19). It writes the Nim export module as well as the
header. Both are committed and drift-gated, so nimalyzer, nph and review
see the code that is compiled; a macro was rejected because nimalyzer
cannot see its expansion. genny's C backend is consulted as a reference
only. This reverses CLAUDE.md's "hand-curated header" rule (§12).

### 7.4 Binary and packaging (D27, D41, D42)

**Two products from one source tree (D42):**

| Product | Contents | Dependencies | SONAME (pre-1.0) |
|---|---|---|---|
| `libjmap_client` | Core + driver | libcurl | `libjmap_client.so.0.2` |
| `libjmap_client_core` | Core only | None beyond libc | `libjmap_client_core.so.0.2` |

Each product ships:
- a shared library
- a static archive (D41)
- a `.pc` file. The driver product's lists `libcurl >= 7.87.0` under
  `Requires.private`, the conventional form for a dependency the consumer
  does not include. With pkgconf 1.8.1 that floor is enforced by
  `--exists`, `--cflags` and `--static --libs`, but not by a dynamic
  `--libs`; the driver's runtime version check (§5) covers that case
  (doc 19 S2a)
- a CMake target (`jmap_client::jmap_client`, `jmap_client::core`)

While pre-1.0 the SONAME carries major.minor; from 1.0 it carries major
only.

**Symbol hygiene.**
- `--nimMainPrefix` renames the runtime entry point.
- The shared library is linked from the same localised object as the
  archive, so the version script (`JMAP_0.2`) only assigns the version
  node; it is not what hides the internals. Internal C names never start
  with `jmap_`, so a mistake fails the allowlist gate rather than
  shipping. The H18 inventory generates the allowlist. A new version node
  is added per minor release.
- The allowlist gate on the shared library expects GNU ld's version-node
  symbol `JMAP_0.2` (type `A`) beside the exports.
- `-d:noSignalHandler`.
- `--stackTrace:off` in release builds (§6.6).
- No code path in a release build writes to stderr or calls `exit()`. The
  Nim runtime's remaining call sites are each dominated by `outOfMemHook`
  or `unhandledExceptionHook`, which jmap installs before `NimMain` and
  which never return. A debug build's call-depth limit is the one known
  exception (§6.6).
- No `dlopen`: libcurl is a normal `DT_NEEDED`, and BearSSL is compiled in.

**Static archive (D41).** Each archive holds one pre-linked relocatable
object (`ld -r`), with every non-`jmap_*` symbol made local (`objcopy`). A
gate links it beside another static Nim library and runs the hygiene
ctests. Spike S8 proved the recipe (doc 19 S8), covering thread-local
storage and the lazy initialiser. Every object in the archive is compiled
with `-fPIC`, BearSSL's C included. Without it a consumer's shared object
links silently and then fails to `dlopen` (static TLS). The archive's
only dependencies are libc and, on aarch64 with GCC, libgcc's outline
atomics, which the compiler driver links by default. With `RTLD_GLOBAL`,
two plugins that each embed the archive share one set of `jmap_*`
exports by ordinary ELF interposition; the header says so.

There is no static archive for MSVC. Its linker has no relocatable output
and COFF has no post-compile localisation, so an MSVC static library
would keep every Nim runtime symbol global and collide beside another Nim
library (*inferred*). Windows MSVC consumers get the DLL only; a
MinGW-w64 archive is revisited with the multi-target work.

**Install layout.** A `just install` recipe (with prefix and DESTDIR)
installs:
- the libraries and archives
- `include/jmap_client.h`, `include/jmap_client_config.h` and
  `include/jmap_client.hpp`
- `lib/pkgconfig/*.pc`
- `lib/cmake/jmap_client/`

**Version 0.2.0.** H21 keeps the header macros, the nimble version and
`jmap_version_number()` in agreement. This is the version-agreement lint
from the 2026-08-31 design, pulled forward.

### 7.5 What the C surface removes

All of the following are gone, with no compatibility layer (D12):
- `jmap_init`
- `jmap_cleanup`, replaced by `jmap_global_cleanup`
- `jmap_client_*`
- `jmap_transport_*` and its `malloc`/`free` body contract (F11)
- `jmap_errmsg` and `jmap_errtype`, replaced by object diagnostics
- `jmap_set_debug_callback`, replaced by the trace callback
- the setopt-style `*_set_str` and `*_set_u32`, replaced by typed setters
- every `int` boolean

### 7.6 Platform portability by design (D6, D43)

- No POSIX types appear in the header.
- No C-runtime ownership crosses the boundary: every allocation the caller
  sees is freed by the library's own `_free`.
- The calling convention is the default `cdecl`.
- `InitOnceExecuteOnce` is specified for Windows, and the allocator hooks
  cover the CRT boundary.
- No `size_t`-equals-64-bit assumptions. The narrowing audits enforce this,
  and a compile-only H20 run for a 32-bit target checks it.

Windows, macOS and 32-bit execution are designed for, not run, in this
uplift (§2.2).

### 7.7 The C++17 wrapper (D5)

`include/jmap_client.hpp` is header-only and adds no ABI. It provides:
- RAII owners for every owned type, with move-only semantics
- `std::string_view` from `jmap_str_t`
- a small owning view or span type with range-for iteration, since
  `std::span` is C++20
- `jmap::result<T>`, carrying the status and the diagnostic
- typed builder wrappers

It compiles warning-free as C++17 and C++20 and has its own test suite.

### 7.8 Header style

- The header is the only document a C developer must read.
- It never mentions other libraries, a standing owner rule carried forward.
- It cites RFC sections inline.
- Prose is British English; wire identifiers keep the RFCs' spelling.

### 7.9 Reserved surfaces

RFC 8887 WebSocket gets named types, documented as reserved:
- `jmap_websocket_t`
- a WebSocket exchange kind
- event types for push over WebSocket

It will arrive as new types and new functions; nothing in this design needs
renaming to accommodate it (P20, P23).

## 8. Verified facts this design relies on

1. **Lazy initialisation** (throwaway probe, 2026-11-30).
   - Mechanism: `pthread_once` around an entry point renamed with
     `--nimMainPrefix`.
   - 64 threads raced their first call, three runs each in debug and release
     builds. The runtime initialised exactly once every time, and all 64
     answers were correct.
   - It still worked with another Nim library in the same process.
   - With a version script, only the API symbols were exported, versioned
     and with a SONAME.
2. **`--nimMainPrefix`** exists in Nim 2.2.14 and also renames
   `NimDestroyGlobals`.
3. **`nim-json-serialization` v0.5.0** (throwaway probe, 2026-11-30, under
   the project's own config).
   - **Purity:** a pure, non-raising `func` wraps its decoder. The
     wrapper binds the decoded value with `let` before `ok(…)`, never
     `ok(decode(…))`: Nim 2.2.14's ARC leaks a raising call's in-place
     `result` (Nim #26094; doc 19 S6).
   - **Validation:** custom decode hooks validate typed values.
   - **Limits:** string-length and array-size limits are enforced.
   - **Surrogates and NUL** *(corrected for phase 2)*: only a high
     surrogate not followed by `\u` is rejected. A lone low surrogate
     (`\udc00`) and a high surrogate followed by a non-surrogate escape
     (`\ud800\u0041`) are accepted and decoded into ill-formed UTF-8, so
     our own validator refuses them (§6.5; doc 20 Q6). An escaped U+0000
     is decoded and preserved.
   - **Raw invalid UTF-8 is accepted,** so we validate it ourselves.
   - **Reader flags** *(amended for phase 2)*. Unknown fields are rejected
     by default, so we enable them, and the decoder never passes
     `defaultJsonReaderFlags`. It passes exactly `allowUnknownFields`,
     `trailingComma`, `allowComments`, `leadingFraction` and the fork's
     `rawControlChars` and `leadingZeros`: with them it accepts
     everything `std/json` accepted (§6.5). No upstream flag set accepts
     leading zeros, raw control characters in strings or a byte-order
     mark; the fork adds the first two, and the door steps over the third
     (doc 20 Q6).
   - **Raw-slice capture works** for deferred invocation decoding. Only a
     span of the original octets is byte-exact; the library's
     `parseAsString` re-serialises, and its lexer's string sink emits
     invalid JSON for a string holding `\"` (doc 20 Q9).
   - **The compiler battery:** its code fails our `Uninit` warning-as-error,
     which is why it is forked (D37). The fork-set spike is S7; doc 20 Q8
     found ten more sites, none reached by our reader.
   - **Peak heap growth while decoding** *(corrected for phase 2)*. The
     first table is the phase 0 probe's. Its typed column cannot have
     been for a record holding maps: with an email's `mailboxIds` and
     `keywords` as `std/tables` maps, a typed decode peaks at 9.2× to
     9.7× the input, and at 2.7× to 3.2× when the maps start small (doc
     20 Q2). The worst case is not 16× but `sizeof(T)` over the three
     octets of `{},`, times up to three for growth: 40× was measured for
     a 64-octet record, and a narrow `properties` list on `Email` would
     give about 130× (*inferred*). The memory budget, not a ratio, is
     what bounds a decode (§6.6).

     | Input | `std/json` tree | Typed decode (phase 0 probe) |
     |---|---|---|
     | 4.9 MiB of 100k realistic emails | 85 MiB (17.6×) | 10 MiB (2.2×) |
     | 1 MiB of zeros | 35 MiB (37×) | 3 MiB (4.1×) |
     | 0.6 MiB of empty objects | 79 MiB (138×) | 9 MiB (16×) |

     The decoder phase 2 built, on 321,513,944 octets of 100,000
     realistic emails as an Email/get result, release build: the heap
     grew by about 632 MB (about 2.0×) against about 4,237 MB (about
     13.2×) for the `std/json` tree and its typed read, and it ran in
     0.901 of the tree path's time (doc 20 B2).
   - **Library defects found** (doc 20 Q6, Q8; doc 19 S6), recorded for the
     owner to report upstream in `docs/TODO/upstream-reports.md`:
     - its typed number reads are wrong for exponents: `1e2` reads as the
       integer 1 and the float 1.0, and `1e23` as 1.0;
     - `decode` never checks for the end of input, so `[1] x` and
       `[1] [2]` decode as `[1]`;
     - the surrogate handling above;
     - the escapes `\'`, `\v` and `\0`, outside RFC 8259, are accepted
       (harmless; left);
     - ten `Uninit` sites in reader-level procs;
     - faststreams computes `NULL + 0` for an input built from an empty
       string (fixed in the fork), and once more on the output side
       (left).
   - **Maintenance:** v0.5.0 released October 2026, with commits in November
     2026. Its CI runs ASan and UBSan, it has a fuzzer, and it passes
     JSONTestSuite.
4. **libcurl 8.14.1** (the system build) references `SSLKEYLOGFILE`,
   `CURL_SSL_BACKEND` and the proxy variables, and reports thread-safe
   global initialisation. It reads `SSLKEYLOGFILE` in `curl_global_init`;
   `CURL_SSL_BACKEND` is read only by builds with several TLS backends,
   and the Debian single-backend build never reads it (doc 19 S2b).
5. **`std/json`** rejects nesting deeper than 1000 levels cleanly. That is
   moot once decoding moves off it.
6. **nim-bearssl** (Status) is actively released (v0.3.1, 2026-10-22;
   requires Nim ≥ 2.2.12 and brings `unittest2` into the lock) and exposes
   P-256 ECDH, HKDF, AES-GCM and HMAC-DRBG. It compiles clean under the
   battery with no fork, and its primitives reproduce every RFC 8291
   Appendix A intermediate (doc 19 S4). BearSSL itself is TLS 1.2-only and
   labelled 0.6 beta, which doesn't matter for primitives-only use.
7. **Phase 0** (doc 19, 2026-11-30, Linux aarch64, Nim 2.2.14 under the
   project's battery). Each fact is measured unless doc 19 marks it
   *inferred*.
   - **Allocator redirect** ([S1a](19-Phase-0-Spike-Results.md#s1a-allocator-redirect)):
     a forced-include redirect routes every Nim runtime allocation through
     the hooks; libcurl's follow only when jmap's `curl_global_init_mem`
     is the process's first.
   - **Fatal paths** ([S1b](19-Phase-0-Spike-Results.md#s1b-fatal-paths-and-signals)):
     `outOfMemHook` and `unhandledExceptionHook`, installed before
     `NimMain`, catch out-of-memory and Defects on any thread; signals
     reach the host's handlers. With `--stackTrace:on`, the call-depth
     limit (2,000) writes to stderr and calls `exit(1)`, bypassing both
     hooks; `--stackTrace:off` removes it, and `-d:nimCallDepthLimit`
     cannot (the counter is `int16` and wraps).
   - **Deadlines and cancellation** ([S2a](19-Phase-0-Spike-Results.md#s2a-deadlines-and-cancellation)):
     `CURLOPT_TIMEOUT_MS` with `CURLOPT_QUICK_EXIT` bounds the whole
     exchange, DNS included (overshoot about 4 ms). Cancellation
     through the easy interface's progress callback has p99 952–1,005 ms;
     a multi loop polling every 50 ms has p99 52–58 ms.
   - **Streams and environment** ([S2b](19-Phase-0-Spike-Results.md#s2b-streams-and-environment)):
     a 256 MiB streamed upload and download add at most 2,276 KiB of
     peak RSS.
     `CURLOPT_NOPROXY ""` is needed to ignore the host's `NO_PROXY`;
     `SSLKEYLOGFILE` and OpenSSL's configuration stay process-wide.
   - **Generator** ([S3](19-Phase-0-Spike-Results.md#s3-generator-architecture)):
     a macro and a separate program both build 900 specs and produce the
     same header; nimalyzer misses a defect injected into the macro's
     expansion and reports it in the program's output.
   - **RFC 8291 on BearSSL** ([S4](19-Phase-0-Spike-Results.md#s4-rfc-8291-on-bearssl)):
     see fact 6. `nimble lock` pins the BearSSL submodule only through
     nim-bearssl's gitlink, not its checksum.
   - **Live push** ([S5](19-Phase-0-Spike-Results.md#s5-live-push-delivery)):
     only James delivers end to end, after its SSRF guard is disabled and
     the test CA trusted; Stalwart v0.15.5 cannot trust a private CA;
     Cyrus 3.12.2 has no PushSubscription.
   - **Fuzzing** ([S6](19-Phase-0-Spike-Results.md#s6-libfuzzer-over-nim)):
     libFuzzer over Nim-generated C finds a planted bug in under 0.5 s.
     Nim 2.2.14's ARC leaks (#26094, #25919) make a leak-detecting gate
     fail, and faststreams computes `NULL + 0` on empty input.
   - **Fork set** ([S7](19-Phase-0-Spike-Results.md#s7-json-serialization-forks)):
     json-serialization and serialization need one `Uninit` commit each;
     faststreams, stew and results compile clean. Decode hooks cannot be
     `func`, and `Opt[T]` cannot tell absent from `null`.
   - **Static archive** ([S8](19-Phase-0-Spike-Results.md#s8-static-archive)):
     `ld -r` plus `objcopy --keep-global-symbols` localises every
     non-`jmap_*` symbol, thread-local storage and the lazy initialiser
     included; `-fPIC` is mandatory; the shared library links from the
     same localised object. A version script's `jmap_*` glob also exports
     internal `jmap__*` names.

## 9. Verification and proof (D19, D32)

Every phase adds its own tests; the proof phase completes the set.

| Instrument | What it proves |
|---|---|
| Canned C compliance suite (`ctests/`) under ASan+UBSan, zero suppressions | Contract behaviour of every function from C, for both products |
| Process-hygiene ctests | Signal dispositions identical before and after first use; nothing written to stderr and no `exit()`, deep recursion included, in release builds (debug builds run every check except the call-depth path, §6.6); loads beside a second Nim library (shared and static); no exported or global symbol outside the allowlist; `abort()` and the fatal callback on a forced fatal path |
| Budget ctests | Lying `Content-Length`, unbounded chunked bodies, deep nesting, giant strings, huge lists and allocation amplification (empty-object floods) all yield `JMAP_E_LIMIT`, with peak heap under the configured memory budget |
| Partial-failure ctests | One malformed entity in a list yields an item-level failure, with every other entity delivered |
| ThreadSanitizer ctest | Concurrent reads of one immutable session from several threads |
| Fuzzing (libFuzzer; Debian clang 19.1.7 with `libclang-rt-19-dev` and `llvm-19`, the latter for `llvm-ar` and `llvm-symbolizer`) | One fuzz target each: session, response envelope, every method result, problem details, EventSource stream, push payload decode and decrypt, URL template expansion. Seeded from `tests/testdata/captured/`. UBSan fails closed (`-fno-sanitize-recover=undefined`). Phase 2's 25 decode targets (session, envelope, problem details, method error, every method result the library decodes, and the scanner checked against the library's skipper) run with leak detection **on**, and all ran clean: the readers return through `var` parameters and the doors bind before `ok(…)`, so neither Nim #26094 nor #25919 is reached. The first run found undefined behaviour in our own door (`NULL + 0` on an empty body), since fixed. `just fuzz-ci` runs each target for a fixed seed and run count under a 10 s cap, and fails a target that stops short of its run count; a planted crash must abort first. *Amended (owner ruling):* it is not part of `just ci` and runs on no push, PR or merge; it runs by its recipe or by the on-request `.github/workflows/fuzz.yml`. A later target that reaches the leaking paths (doc 19 S6) runs crash-only (`-detect_leaks=0` and `ASAN_OPTIONS=detect_leaks=0`, because the flag alone leaves ASan's exit-time leak check on) until the compiler carries both fixes, with restoring it a tracked item. `just fuzz <target> <seconds>` runs one target for as long as asked, by hand or through the same workflow |
| Live conformance | Every method and endpoint against Stalwart, James and Cyrus, with deviations recorded rather than hidden. PushSubscription delivery is tested against a `push-receiver` compose service (HTTPS, compose profile `push`) and a James image overlay that trusts the test CA and sets `webpush.prevent.server.side.request.forgery=false`, in the throwaway test container only. The push suite runs locally (`just test-integration` with the profile), not in CI, and is built in a later phase. Stalwart v0.15.5 cannot deliver here (it refuses `http://` push URLs and trusts no private CA), so its delivery is recorded as untestable and its create, `/get`, `expires` and key acceptance are tested instead (doc 19 S5) |
| Header compile matrix | C99, C11, C17, C23 and C++11, C++17, C++20, under `-pedantic -Werror`, for both products' config headers |
| ABI gates | The symbol allowlist (shared and static); a libabigail `abidiff` against the previous tag (libabigail added to the devcontainer); H18–H20 against the generated header, plus a compile-only 32-bit H20 run; H21 version agreement |
| C bench (`examples/jmap-c-cli`, rewritten) | Every function used at least once; its friction recorded as findings |
| C++ bench | The wrapper used end to end |
| Reference daemon (`examples/jmap-sync-daemon`, C, linked against the core product) | The event-loop path. It drives composite exchanges with libcurl-multi and `poll`, keeps a mail store in sync through EventSource push, downloads attachments, sends with replies and attachments, and shuts down gracefully on SIGTERM. This is the P29 bench for embedded- and Kubernetes-shaped programs |
| Nim test taxonomy | `unit/`, `serde/`, `property/`, `compliance/`, `protocol/`, `stress/` and `integration/`, ported to typed decoding, the sans-I/O core and the driver |

All new fast gates go into `just ci` and `.github/workflows/ci.yml`. *Amended (owner ruling):* slow tests, fuzzing and the live integration suite are not part of `just ci` and run on no push, PR or merge; each has its own `just` recipe and its own on-request (`workflow_dispatch`) workflow.

## 10. Phases

Each phase:
- gets its own implementation plan, written when the phase starts
- runs on its own branch and merges by its own PR, with `just ci` green
- regenerates whatever snapshots it changes, with their tags

| Phase | Content | Closes | Exit criteria |
|---|---|---|---|
| 0. Spikes | S1–S8 (§11) | — | A written result for each; this spec amended wherever a spike changes a decision |
| 1. Runtime and binary hygiene | Lazy init, the renamed entry point, `noSignalHandler`, fatal callback + `abort()`, no stderr, allocator hooks. The build pipeline (`ld -r` and `objcopy` over a Nim static archive, shared library linked from the same object, version script, SONAME), the static archive and the binary gates over both, version 0.2.0 and the H21 version lint, the symbol-allowlist gate and hygiene ctests. `jmap_init` and `jmap_cleanup` are removed from the current ABI | F1, F2, F9; part of F3 and F4 | Hygiene ctests green on the shared library and the archive; allowlist and archive gates in CI |
| 2. Typed decoding | The `nim-json-serialization` fork set pinned and locked, `vendor/` gone. The decode half of L2 rewritten onto it, with UTF-8 validation, memory accounting, per-entity partial failure and deferred invocation decoding. *Amended:* the Nim API changes the rulings require (`RawJson` for kept unknown values, `WireMap` and `WireSet` for decoded maps and sets, item-failure lists on the result types, `Limits` on the client, the public `fromJson` and `ParseProc` gone); `jeLimit` and `JMAP_E_LIMIT = 9` in the current C enum, brought forward from phase 3; a body that is not JSON is `jeProtocol`; the short decode fuzz run (`just fuzz-ci`; *amended:* on request, not in `just ci`). The old L5 fails a call whose result holds item failures | Part of F6 and F7; D37, D38 | The full Nim suite green; budget and partial-failure tests; decode fuzz targets |
| 3. Core and driver | The sans-I/O core (immutable session, request, exchange, response, composite exchanges), errors and statuses, `jmap_str_t`, budgets, auth and cleartext policy. The libcurl driver with deadlines, cancellation, typed configuration and trace events. `std/httpclient`, `Transport` and `JmapClient` retired, and the Nim API and tests ported. The old L5 and its ctests retire at the start of this phase; H18–H20 are suspended, as a tracked item, until phase 4. The whole-library audits for `exit`, stderr, environment reads and `dlopen`, which phase 1 does not have, are written here | F3, F4, F5, F7, F8, F11 (Nim side) | The Nim suite and live integration green on the new core; core fuzz targets; the whole-library audits for `exit`, stderr, environment reads and `dlopen` return an empty result |
| 4. Generator and C surface | Spec tables, the generator, and generated exports and header for everything in phase 3 plus the full existing RFC 8621 method surface. Both products (phase 1 builds the existing single library and its archive) and their static archives, and a fully static executable (`gcc -static`) linking either. H18–H20 restored on the generated header. New ctests and the header compile matrix | F5, F6, F10 (minus Blob and Push), F11, F12, F13, F14 | C suite green under the sanitizers; gates green; static-archive gate green; the fully static executable links and runs |
| 5. Blob and Push | Upload, download and Blob/copy. Email/import and Email/parse end to end. Attachments both ways. The EventSource parser and the driver's listen. PushSubscription with RFC 8291 through the crypto interface and the BearSSL default. Autodiscovery. Nim and C | The rest of F10; G2 | RFC 8291 vectors pass; live conformance for the new methods |
| 6. C++17 wrapper | `jmap_client.hpp` and its tests | G7 | Wrapper suite green on C++17 and C++20 |
| 7. Proof | The rewritten C bench, the C++ bench and the reference daemon; the full live conformance matrix; the libabigail gate; pkg-config and CMake install; fuzzing in CI form | F15; G6 | Every row of §9 green; bench findings resolved or recorded |
| 8. Docs | Doc 14 amendments; doc 17 rewritten; docs 00 and 04 brought current; CLAUDE.md updated; a C quickstart; deviations recorded | — | No document describes a retired surface |

## 11. Spikes (phase 0)

| Spike | Question | Blocks | Result (doc 19) |
|---|---|---|---|
| S1 | How do we route every Nim runtime allocation through caller hooks under `-d:useMalloc` (forced-include redirect, runtime patch, or another mechanism)? Can libcurl's allocations be routed the same way when jmap initialises libcurl first? | The allocator hook (D9) | Yes, by a forced-include redirect; libcurl's allocations follow only when jmap initialises libcurl first ([S1a](19-Phase-0-Spike-Results.md#s1a-allocator-redirect)). Both fatal hooks work; the debug call-depth exit does not reach them ([S1b](19-Phase-0-Spike-Results.md#s1b-fatal-paths-and-signals)) |
| S2 | libcurl from Nim: cancellation latency through the progress callback, total deadlines including DNS, streaming read/write callbacks, `CURLOPT_NOSIGNAL`, and the full list of per-handle options that isolate libcurl from the environment | The driver (D10, D20, D36) | Deadlines yes, with `CURLOPT_QUICK_EXIT`; the progress callback is too slow, a multi loop meets the bound ([S2a](19-Phase-0-Spike-Results.md#s2a-deadlines-and-cancellation)). Streaming yes; isolation needs `CURLOPT_NOPROXY ""` ([S2b](19-Phase-0-Spike-Results.md#s2b-streams-and-environment)) |
| S3 | Generator architecture: a Nim macro versus a separate generator program over the spec tables, judged on nimalyzer compliance, compile time and diagnostics | Phase 4 | A separate generator program ([S3](19-Phase-0-Spike-Results.md#s3-generator-architecture)) |
| S4 | RFC 8291 decryption with nim-bearssl against the RFC's test vectors. Does nim-bearssl, as a pinned nimble dependency, compile cleanly under the battery? Does `nimble lock` capture its BearSSL submodule? | Push crypto (D4, D34) | Yes, yes, partly: v0.3.1, no fork; the submodule is pinned by its gitlink only ([S4](19-Phase-0-Spike-Results.md#s4-rfc-8291-on-bearssl)) |
| S5 | A live PushSubscription test: an HTTPS receiver reachable from the server containers, and which servers implement §7.2 and RFC 8291 encryption | Push conformance | James only, after test-only changes; Stalwart cannot trust a private CA; Cyrus has none ([S5](19-Phase-0-Spike-Results.md#s5-live-push-delivery)) |
| S6 | libFuzzer over Nim-generated C, with clang in the devcontainer and `-fsanitize=fuzzer-no-link` on the Nim objects | The fuzz gate | Works; leak detection cannot pass on Nim 2.2.14 ([S6](19-Phase-0-Spike-Results.md#s6-libfuzzer-over-nim)) |
| S7 | The fork set for `nim-json-serialization` and its transitive dependencies under the full battery: which packages need patches, what the minimal upstreamable patches are, and how the vendored `nim-results` shadows upstream `results` inside `nimble.lock` | Phase 2 (D37) | Two one-commit forks; shadowing works only by `config.nims` order ([S7](19-Phase-0-Spike-Results.md#s7-json-serialization-forks)) |
| S8 | Static archive recipe: `ld -r` plus symbol localisation over Nim objects, with thread-local storage, the lazy initialiser and the BearSSL sources; linking beside another static Nim library | D41 | Yes: `ld -r` plus `objcopy --keep-global-symbols`, `-fPIC` mandatory ([S8](19-Phase-0-Spike-Results.md#s8-static-archive)) |

## 12. Principle and policy amendments

These are recorded as dated amendments in the documents named, following doc
14's rule that trade-offs are made consciously and written down.

- **Doc 14 P22.** The headline is no longer a blocking `dispatch`. The core
  is sans-I/O, and a blocking driver is the easy path on top. Async stays
  framework-free.
- **Doc 14 P10 and P11.** Documented, set-once, process-wide exceptions:
  - the init once-flag
  - the allocator hooks
  - the fatal callback
  - the crypto override, if the phase-5 plan chooses global over
    per-session
- **Doc 14 P24.**
  - `jmap_cancel_t` is the one cross-thread mutable object.
  - Immutable sessions are the one shared-for-reading object.
- **Doc 14 decision 10 and P6.** The one-shots are composite exchanges in
  the core and part of the generated surface.
- **Doc 17.** Rewritten in phase 8 to describe the new ABI. This document is
  authoritative until then.
- **CLAUDE.md:**
  - the header is generated, not hand-curated
  - the dependency list is as in §5, with the fork-pin policy (D34, D37):
    `nim-results` becomes a locked fork and `vendor/` is dropped, so
    "Dependencies" changes when phase 2 carries that out
  - the func-only rule for L1–L3 gains the reader-module exception of
    §5 (readers are `proc` under `{.push raises: [].}` in `read_*.nim`
    modules, reached only through the three pure doors, held by H23).
    Not changed in phase 0; carried out in phase 2, with the serde
    conventions, `JMAP_E_LIMIT` and the new recipes
  - the C ABI section is rewritten for two products and the static archive
  - the snapshot-lock table gains the allowlist and H21
- **`docs/TODO/l5-c-abi-deferred-items.md`.** Mark the items this design
  closes (D1, E1, E11, E12, E14 and others) and re-triage the rest against
  it.

## 13. Traceability: finding → resolution → verification

| Finding | Resolution | Verified by | Phase |
|---|---|---|---|
| F1 | `--nimMainPrefix` + version script + lazy init; a localised static archive | ctests loading beside a second Nim library, shared and static (both forms from phase 1) | 1, 4 |
| F2 | `-d:noSignalHandler`; `CURLOPT_NOSIGNAL` | ctest comparing signal dispositions | 1, 3 |
| F3 | Budgets with a memory ceiling on requested octets (§6.6); fatal callback + `abort()`; no stderr; no `dlopen` | Budget and fatal-path ctests | 1, 2, 3 |
| F4 | Version script, SONAMEs, allowlist gate, libcurl as `DT_NEEDED` in the driver product only, pkg-config and CMake | Allowlist gate; `readelf` check | 1, 3, 4, 7 |
| F5 | Fine-grained statuses; object diagnostics with HTTP status and Retry-After | ctests per status | 3, 4 |
| F6 | `jmap_str_t`; strict UTF-8 validation of every string the readers keep | NUL and invalid-UTF-8 ctests; fuzzing | 2, 4 |
| F7 | Sans-I/O + driver deadlines, cancellation and typed TLS/proxy config; streamed size and memory budgets | Driver tests; budget ctests | 2, 3 |
| F8 | Bearer and custom auth; credential rotation by session derivation; cleartext refusal | ctests; live tests | 3, 4 |
| F9 | Lazy init; doc 17 corrected | Race ctest | 1, 8 |
| F10 | Generated full coverage; the builder; Blob; Push | C bench; live conformance | 4, 5, 7 |
| F11 | The transport callback is gone; the core emits requests and the driver owns libcurl | Header; ctests | 3, 4 |
| F12 | One lifetime rule; D39 diagnostics | Generator lifetime classes; ctests | 4 |
| F13 | Builder diagnostic lists; typed setters | ctests | 4 |
| F14 | Header macros, version checks, naming rules, config header | Compile matrix; generator rules | 4 |
| F15 | Fuzz targets, libabigail, the allowlist, pkg-config and CMake | Gates in CI | 1, 7 |

## 14. Left to the builder

These are settled within the constraints above, in the phase plans:

- exact function and type names, under §7.1
- the final status list and its numbering (§6.4)
- default budget values: *settled for phase 2* (§6.6). Phase 3 defaults
  them from the session's caps. Under the phase 2 defaults the session
  decode costs 15 to 19 times its size in charged memory, against a
  budget of 4 × `maxResponseBytes`: a caller who lowers
  `maxResponseBytes` below about four or five times the session's size
  without raising `maxMemoryBytes` has the session refused with `jeLimit`
  (§15)
- the type-level encoding of exchange states in Nim
- per-session versus global crypto override (preferring per-session)
- the generator's input format
- the driver's reconnect backoff constants
- the reference daemon's storage format
- whether request encoding moves from `std/json` to the forked library's
  writer
- the representation of item-level decode failures (§6.5), within D38:
  *settled in phase 2*, a `failures` list of `ItemFailure` on each result
  type that carries entity records; phase 4 decides how C reads it

## 15. Risks accepted

- **Size.** This rebuilds L2's decode half, L4 and L5, and grows the C
  surface roughly five- to ninefold. Phasing keeps every merge reviewable,
  and the generator keeps the surface consistent.
- **Forks.** `nim-json-serialization` and `nim-serialization` (confirmed,
  doc 19 S7), `nim-faststreams` (created in phase 2, for the UBSan fix of
  §9) and `nim-results` (§5) are carried as forks until the owner
  upstreams the fixes (`docs/TODO/upstream-reports.md`). *Amended for
  phase 2:* a fork's `jmap-client/battery` branch may carry more than one
  commit, one per separately upstreamable change, and the pin names the
  branch head (json-serialization carries two). The patches are kept
  minimal and upstreamable. Upstream's own in-tree suppressions
  (`{.noSideEffect.}:` blocks, `warning[…]: off` pushes) are left in the
  forks, which patch only what the battery trips; so suppressions exist
  in the dependency closure, out of the battery's reach.
- **Allocator hooks.** S1 found a robust mechanism (the forced-include
  redirect; doc 19 S1a), so D9's fallback is not taken.
- **Push conformance.** Server support for PushSubscription and RFC 8291
  varies. Servers without support are recorded as deviations, and the
  decryption path is proven by the RFC vectors regardless. Stalwart's
  delivery is recorded as untestable in this environment (§9).
- **Debug-build exit path.** Debug builds keep Nim's stack traces, so a
  call depth of 2,000 still writes to stderr and calls `exit(1)` there
  (§2.3, §6.6).
- **Fuzzing without leak detection.** Until the compiler carries the
  fixes for Nim #26094 and #25919, a fuzz target that reaches the leaking
  paths cannot see leaks (§9). *Amended for phase 2:* the decode targets
  do not reach them and run with leak detection on.
- **Session memory under a lowered size cap** *(phase 2)*. The session
  decode charges 15 to 19 times its size (a 1,313-octet session charges
  20,071 octets), mostly for its account and capability maps, charged by
  capacity. The derived budget of 4 × `maxResponseBytes` therefore
  refuses a session with `jeLimit` once `maxResponseBytes` is set below
  about four or five times the session's size. The defaults are far from
  it. Accepted as a known consequence for callers who lower the cap:
  they raise `maxMemoryBytes` with it. Phase 3 derives budgets from the
  session's own caps.
- **`jmap_send` and item failures** *(phase 2)*. `jmap_send` never reads
  the implicit Email/set `onSuccess` response, so an item failure there
  is unseen; tracked for phase 4 in
  `docs/TODO/l5-c-abi-deferred-items.md`.
- **Warnings off in compiled-in C.** jmap's own C and BearSSL's C build
  with `-w` (§5).
- **`_t` suffix.** POSIX reserves it. Accepted for collision-free naming
  (D17).
- **libcurl process-wide behaviour.** Documented, not prevented, in the
  driver product (D36). The core product is unaffected.
- **Suspended C gates during phase 3.** Accepted under D12; restoring them is
  a phase-4 exit criterion.
