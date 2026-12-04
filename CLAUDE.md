# jmap-client

Cross-platform JMAP (RFC 8620/8621) client library in Nim. Designed for FFI use from C/C++


## CRITICAL: Git Commit Message Format

Git Commit messages MUST be modeled after the Linux kernel.

The subject line should use the subsystem/component: short description format, stay under 75 characters, and use imperative mood ("fix" not "fixed" or "fixes").

The body should be wrapped at ~75 columns, explain why the change is needed (not just what it does), and be separated from the subject by a blank line.

The following 3 lines MUST be included at the end of EVERY git message body:

Co-developed-by: Aryan Ameri <github@aryan.ameri.coffee>
Signed-off-by: Aryan Ameri <github@aryan.ameri.coffee>
Assisted-by: Claude:claude-5-fable

No other AI/LLM attribution in any other format should appear in the git message.

## Development Principles

**IMPORTANT**: All code MUST adhere to the following principles:

**Domain Modeling**
- Domain-Driven Design: code reads like the spec.
- Newtype everything that has meaning.
- Make illegal states unrepresentable.
- Make state transitions explicit in the type. Not `User` with a `status` field — three types or a sum type.
- One source of truth per fact. If two fields can disagree, one shouldn't exist.
- Booleans are a code smell.

**Boundaries**
- Functional core, imperative shell. Push effects to the edge; keep the middle pure.
- Parse once at the boundary; trust forever in the interior.
- Constructors are privileges, not rights. Smart constructors only; raw constructors private.
- Immutability by default. Mutation should be explicitly justified and local.
- Total functions. Defined for every input of the declared type.

**Signatures**
- Errors are part of the API. Name variants, never collapse to strings.
- Railway-oriented: errors flow through `Result`, not exceptions.
- Return types are documentation the compiler checks. Prefer rich return types over rich docstrings.
- Constructors that can fail return `Result`; constructors that can't, don't.
- Postel's law: accept the most general type, return the most specific.

**API ergonomics**
- Make the right thing easy and the wrong thing hard.
- DRY — but duplicated appearance is not duplicated knowledge.

## Development Environment

You are running in the  devcontainer. Tooling is managed by `mise.toml` - single source of truth.

MCP server keys go in a gitignored `.env` copied from `.env.example`; agent configs reference them by name and never hold the key.

## Search

Prefer the Kagi MCP server over an agent's built-in web tools: use its
`kagi_search_fetch` tool for web search (`mcp__kagi__kagi_search_fetch` in
Claude Code, instead of `WebSearch`) and `kagi_extract` to read a page
(instead of `WebFetch`). Fall back to the built-ins if Kagi errors or is
unavailable, for example when `.env` has no `KAGI_API_KEY`.

When search results will need reading anyway (docs, API reference, error
explanations), pass `extract_count: 2` (3 max) to `kagi_search_fetch` so page
markdown returns inline instead of a follow-up `kagi_extract` call.

For language, library, framework, or error-message searches, pass
`lens_id: "15"` (Programming). Omit it for general or news queries — it cannot
be combined with `include_domains`, `exclude_domains`, `time_relative`, or
`file_type`.

## Commands

- `just` - Show all available commands
- `just setup` - Install project dependencies (and, inside the devcontainer, agents and MCP config)
- `just doctor` - Check the dev environment: required tools fail, optional agents warn
- `just test-devcontainer` - Run the devcontainer script tests
- `just build` / `just build-release` - Build the library through `scripts/build_library.sh` into `bin/debug` / `bin/release`: `libjmap_client.so.0.2` (with the `libjmap_client.so` development symlink), `libjmap_client.a` and `allowlist.txt`
- `just test` - Run fast suite (skips slow files in `tests/testament_skip.txt`); agents should use this for validation and leave `just test-full` (runs everything) for the user.
- `just test-full` - Every test, the skip-listed slow files and the live suite included, sharded by server; needs live servers (`just jmap-up`). A dedicated recipe, not part of `just ci`; its halves run on request through the slow-tests and integration workflows
- `just test-file <path>` - Run a single testament file
- `just test-slow-decode` - Run the skip-listed slow decode tests (`tbulk_decode`, `tmem_no_leak`). A dedicated recipe with an on-request workflow (`.github/workflows/slow-tests.yml`); not part of `just ci`
- `just fuzz-build` - Build every libFuzzer target of `fuzz/targets.nim` into `tmp/fuzz/bin/` (`scripts/build_fuzz.sh`; clang-19, `libclang-rt-19-dev` and `llvm-19` from apt), under ASan and UBSan, UBSan failing closed
- `just fuzz-ci` - Build, check that a planted crash aborts, then run every decode target from the captured fixtures with a fixed seed and run count, leak detection on, under a 10 s cap; a target that stops short of its run count fails. A dedicated recipe with an on-request workflow (`.github/workflows/fuzz.yml`, its default); not part of `just ci`
- `just fuzz <target> <seconds>` - Fuzz one target for as long as asked, from a corpus kept in `tmp/fuzz/campaign/<target>/`. A dedicated recipe; `.github/workflows/fuzz.yml` runs it on request when given a target and seconds; not part of `just ci`
- `just test-c [flavour]` - Build, then compile and run every `ctests/t*.c` under ASan/UBSan. `flavour` is `debug` (default) or `release`; every recipe below that lists `[flavour]` takes the same argument
- `just test-c-unit` - Run the C unit test of the runtime file alone (`ctests/unit/`), with the Nim entry points stubbed
- `just test-c-hygiene [flavour]` - Run `ctests/hygiene/` against the shipped library: first-call race, cleanup, setter rules, allocator hooks under threads, out-of-memory, signals and stderr; each control build must fail
- `just test-c-hooks [flavour]` - Run the canned suite again under pointer-tracking allocator hooks
- `just test-c-flavour [flavour]` - Build the test flavour (`libjmap_client_test`, from `tests/mcabi_testlib.nim`, never shipped) and run `ctests/flavour/` against it
- `just test-c-links [flavour]` - Run `ctests/links/`: beside a second Nim library (shared and static, both link orders), inside a plug-in, and hygiene in a static link
- `just build-otherlib [flavour]` - Build the unrelated Nim library the link tests need
- `just lint-binary [flavour]` - Binary gates over the shared library and the archive (`scripts/binary_gates.sh`): exports equal the header's functions, SONAME, `DT_NEEDED` (`tests/wire_contract/dt-needed.txt`), no allocator escapes, no foreign frees, and in release no call-depth check
- `just lint-version` - H21: the nimble version, header macros, `jmap_version()`, SONAME and version node agree
- `just lint-banned-imports` - H22: no module under `src/` imports a standard module that hands Nim a libc-allocated buffer
- `just lint-reader-modules` - H23: a reader module (`read_*.nim`) is imported only by another reader module or one of the three doors; nothing under `src/` casts `noSideEffect` away; readers, doors and the scanner hold no cast and no `std/json`; no `parseJson` or tree `fromJson` under `src/`
- `just lint-one-results` - H24: a probe importing every decode dependency compiles exactly one `results.nim`, the one `nimble.lock` pins
- `just lint-runtime-define` - A consumer's own `--app:lib` around `import jmap_client` builds without the runtime file; `-d:jmcRuntime` outside a library build is an error
- `just build-c-bench` - Build `examples/jmap-c-cli` against `include/jmap_client.h` alone
- `just fmt` - Format all source files with nph
- `just fmt-check` - Verify formatting
- `just lint` - Run lint checks
- `just analyse` - Run nimalyzer static analysis
- `just check` - Every quality gate except reuse, build and tests
- `just ci` - Full pipeline (mirrors `.github/workflows/ci.yml`): reuse, `lint-nim-version`, fmt-check, the lint battery (`lint`, `lint-isolated`, `lint-style`, `lint-defect-audits`, the boundary lints, the H13/H15/H16/H17 snapshot locks), analyse, `build` and `build-release`, `test-c-unit`, `lint-binary` (both flavours), H21, the H18/H19/H20 C-header gates, `lint-runtime-define`, H22, H23, H24, then `test-c`, `test-c-hygiene`, `test-c-hooks`, `test-c-flavour` and `test-c-links` (each in both flavours), `build-c-bench`, `test`. Fast gates and tests only: slow tests, fuzzing and the live integration suite are not part of it. Requires a C toolchain and GNU binutils (`ld`, `objcopy`, `ar`, `nm`, `readelf`), not just Nim.
- `just stalwart-up` / `stalwart-down` / `stalwart-reset` — Stalwart only
- `just james-up` / `james-down` / `james-reset` — Apache James only
- `just cyrus-up` / `cyrus-down` / `cyrus-reset` — Cyrus IMAP only
- `just jmap-up` / `jmap-down` / `jmap-reset` / `jmap-status` — every configured target (Stalwart, James, Cyrus)
- `just test-integration` — Run live integration tests against every configured JMAP target (requires `just jmap-up`, or per-server variants). A dedicated recipe with an on-request workflow (`.github/workflows/integration.yml`, which starts the servers itself); not part of `just ci`
- `just capture-fixtures` — Capture wire fixtures from every configured target
- `just clean` - Remove build artifacts
- `just docs` - Generate HTML documentation

## Dependencies

`jmap_client.nimble` requires each fork by URL and full commit, the head
of its `jmap-client/battery` branch; nimble resolves the rest by name.
`nimble.lock` is committed; `nimble install -d` then `nimble setup`
restores it and writes the git-ignored `nimble.paths` that `config.nims`
includes. `nim-results` gives `Result[T, E]`, `Opt[T]` and the `?`
operator; the other packages are the JSON decoder and what it needs.
All other imports are from Nim's standard library.

| Package | Source | Pin |
|---|---|---|
| nim-json-serialization | `aryonoco/`, branch `jmap-client/battery` | `f9b0b11`: upstream v0.5.0, `Uninit` fixes, the `rawControlChars` and `leadingZeros` reader flags |
| nim-serialization | `aryonoco/`, same branch | `e3f2831`: upstream v0.5.5, `Uninit` fixes |
| nim-faststreams | `aryonoco/`, same branch | `393c6d7`: upstream 0.6.0, no `NULL + 0` on empty input |
| nim-results | `aryonoco/`, same branch | `7aee79c`: upstream 0.5.1, the `strictCaseObjects` case-wraps and the pure defect-value probe |
| nim-stew, nim-unittest2 | status-im, unmodified | as the lock resolves |

A branch may carry more than one commit, one per separately upstreamable
change; the pin names its head (json-serialization carries two: the
`Uninit` fixes, then the two flags). A dependency that trips the compiler
battery is fixed in its fork, never filtered or suppressed here. `just
lint-one-results` (H24) fails if any other copy of `results` shadows the
fork. What the owner may report upstream, the fork patches and the
library defects the decoder works around, is listed in
`docs/TODO/upstream-reports.md`.

## Compiler Flags

Defined in `jmap_client.nimble` and `config.nims`: `--mm:arc`, `strictDefs`, `threads:on`, `floatChecks:on`, `styleCheck:error`. Various `warningAsError`.
Never loosen compiler or analyzer's settings.

## Nim Reference

Access the Nim source code at /.nim-reference
- Standard Library: at /.nim-reference/lib
- Official Nim docs: /.nim-reference/doc

## Important Directories

- `docs/design/` — Architecture and design specifications
- `docs/rfcs/` — Authoritative text of various RFCs related to the project.
  Consult freely to validate your understanding of what an RFC actually stipulates.

- `src/jmap_client.nim` — Library entry point and sole public re-export hub (C ABI exports land here per A10)
- `src/jmap_client/internal/types.nim` — Re-exports all Layer 1 modules (internal hub; re-exported from `src/jmap_client.nim`)
- L1 modules under `src/jmap_client/internal/types/` (`validation`,
  `primitives`, `identifiers`, `collation`, `submission_atoms`,
  `capabilities`, `account_capability_schemas`, `methods_enum`,
  `session`, `envelope`, `framework`, `errors`, `field_echo`,
  `credential`, `session_endpoint`, `limits`, `raw_json`,
  `wire_containers`; `utf8` and `span` stay internal) — re-exported via
  `src/jmap_client/internal/types.nim` and surfaced to consumers
  through `src/jmap_client.nim`. See `docs/design/01-layer-1-design.md`
  for per-module symbol inventory.
- `src/jmap_client/internal/serialisation/` — Layer 2 serde modules (no public hub; in-tree callers import leaves directly under H10): the `serde_*.nim` encoders, the `read_*.nim` reader modules beside them, the structural scanner `scan.nim`, and `decode.nim`, the generic decode doors
- `src/jmap_client/internal/protocol/decode_methods.nim`, `src/jmap_client/internal/mail/decode_mail.nim` — The other two decode doors: each re-exports the doors with the readers of its layer, because a generic finds an entity's reader in the scope that instantiates it
- `src/jmap_client/internal/protocol.nim` — Re-exports the Layer 3 protocol surface (builders, dispatch, methods, entity)
- `src/jmap_client/internal/jmc_runtime.c` (with `jmc_runtime.h` and the forced include `jmc_redirect.h`) — The runtime file: allocator table and trampolines, fatal handler, `pthread_once` start and the Unstarted/Started/Finalised lifecycle. Written in C because it must work before the Nim runtime exists. Compiled only under `-d:jmcRuntime`
- `src/jmap_client/internal/runtime.nim` — Nim binding of the runtime file, the installer of Nim's `outOfMemHook` and `unhandledExceptionHook`, `libcFree`; stubs without `-d:jmcRuntime`. Not a top-level module
- `src/jmap_client/internal/transport.nim` — Pluggable HTTP transport interface (Layer 4; re-exported from `src/jmap_client.nim`)
- `src/jmap_client/internal/client.nim` — JMAP client handle (Layer 4; re-exported from `src/jmap_client.nim`)
- `src/jmap_client/internal/one_shot.nim` — Build-dispatch-extract one-shot helpers (Layer 4; re-exported from `src/jmap_client.nim`)
- `src/jmap_client/internal/mail/` — RFC 8621 JMAP Mail entities, including `combinators.nim` (the per-entity pipeline combinators, always-on — re-exported from `src/jmap_client.nim`)
- `src/jmap_client/internal/{push,websocket}.nim` — Type stubs for RFC 8620 §7 Push and RFC 8887 WebSocket; types re-exported from root, no separate public module paths (A10c per P5 + P23)
- `tests/` — Test modules (categories: `unit/`, `serde/`, `property/`, `compliance/`, `stress/`, `protocol/`, `integration/`, `wire_contract/`, `compile/`, `lint/`, `memory/`)
- `tests/memory/` — The decoder's memory-bound tests, built with `-d:useMalloc` over the counting allocator `tests/mmemshim.c`, linked in by `--wrap`: peak requested octets stay within the peak charge plus 4,096, and `tmem_no_leak` (skip-listed, run by `test-slow-decode`) leaves nothing live on any prefix or corrupted octet of a body
- `fuzz/` — The libFuzzer decode targets (`targets.nim`, one exported entry per target) and their C harness; built by `scripts/build_fuzz.sh` into `tmp/fuzz/`, never into the shipped library
- `tests/wire_contract/` — Checked-in snapshots (see Snapshot Locks), and `dt-needed.txt`, the expected `DT_NEEDED` list per `uname -m` that `lint-binary` reads
- `include/jmap_client.h` — The hand-curated C header; the C API's source of truth
- `ctests/` — Plain-C ABI tests. Deliberately outside `tests/`: testament's `all` mode asserts on a category with no `.nim` files. The canned compliance suite `t*.c` runs under `just test-c`; the sub-directories each have a recipe: `support/` (shared harnesses, the second Nim library `otherlib.nim`), `unit/` (`test-c-unit`), `hygiene/` (`test-c-hygiene`, `test-c-hooks`), `flavour/` (`test-c-flavour`, against the test flavour) and `links/` (`test-c-links`)
- `scripts/build_library.sh`, `scripts/binary_gates.sh` — The one library build pipeline and the binary gates over its output
- `.github/workflows/` — `ci.yml` (push and PR, mirrors `just ci`) and the on-request `slow-tests.yml`, `fuzz.yml` and `integration.yml`; `.github/actions/setup/` is the Nim toolchain setup they share
- `bin/debug/`, `bin/release/` — Build outputs (git-ignored), one directory per flavour; the test flavour and the second library build into `test/` and `other/` beneath them
- `examples/jmap-cli` (Nim) and `examples/jmap-c-cli` (C) — Consumer benches, compiled against the public surface only
- `docs/design/14-Nim-API-Principles.md`, `docs/design/17-L5-FFI-Principles.md` — Where the A/P/D ledger numbers cited in justfile and code comments are defined
- `docs/TODO/` — Registers of deferred work

## Coding Conventions

- Use `const` and `let` bindings; `var` only when absolutely necessary and only locally
- Error handling via Railway-Oriented Programming (nim-results):
  - Smart constructors return `Result[T, ValidationError]` — no exceptions
  - Transport/request/protocol failures use `Result[T, JmapError]` (`JmapResult[T]` alias) — `JmapError` is the flat 9-arm consumer-facing error rail; `jeLimit` is a configured `Limits` value exceeded
  - Method errors (`MethodError`) and set errors (`SetError`) are data within successful responses, and so is an entity record that did not decode: an `ItemFailure` in the result's `failures` list. Never drop that list
  - All error types are plain objects carried on the Result error rail
  - The `?` operator provides early-return error propagation
- Use `Opt[T]` from nim-results for optional fields (not `std/options`); prefer `for val in opt:` over `if opt.isSome: opt.get()`
- Prefer expression-oriented style: if/case/block as expressions
- Prefer `collect` (std/sugar) for building new collections; `allIt`/`anyIt` for predicates
- **`func` is mandatory in L1–L3** (types, serde, protocol) — no `proc` permitted, with one exception. `{.push raises: [], noSideEffect.}` at the top of each L1–L3 module enforces purity at compile time. Callback parameters use `{.noSideEffect, raises: [].}` on the proc type; `mixin` resolves pure at instantiation. `proc` only allowed in L4 (IO/transport), L5 (C ABI exports) and the reader modules
- **The reader-module exception** — the typed decoder's readers are `proc` under `{.push raises: [].}`, because faststreams' stream procs are not `noSideEffect`. They live only in `read_*.nim` modules, and a reader module is imported only by another reader module or by one of three pure doors: `serialisation/decode.nim`, `protocol/decode_methods.nim`, `mail/decode_mail.nim`. The doors compile as `func` because nim-serialization's `decode` wraps the read in its own effect block; never cast effects away to reach a reader. A reader module imports and re-exports every reader module whose readers it reaches only through a generic. H23 (`just lint-reader-modules`) holds all of it
- **Push pragmas on every source module** — L1–L3: `{.push raises: [], noSideEffect.}` (totality + purity); reader modules, L4–L5: `{.push raises: [].}`
- **Serde conventions** — Encoders are `toJson` over `std/json`, for what the client sends only; nothing under `src/` parses JSON into a tree. Decoders are `readValue(r: var JmapReader, v: var T)` overloads in the `read_*.nim` module beside each `serde_*.nim`: they return through the `var` parameter, never `result` (Nim #25919); charge capacity before every allocation; read an optional member that is absent, `null` or of the wrong JSON kind as none; and call the type's smart constructor, a refusal becoming a violation at that path. A door binds the decoded value with `let` before `ok(…)` (Nim #26094). Test support renders `%*` literals to text and decodes through a door (`tests/mdecode.nim`)
- **`{.experimental: "strictCaseObjects".}` in src/ only** — every `.nim` file under `src/` MUST have this pragma immediately after its `{.push raises: ...}`. Tests/ are exempt. See `nim-type-safety.md` for details.

## C ABI

- Every export lives in `src/jmap_client.nim` as `{.exportc: "jmap_name", dynlib, cdecl, raises: [].}`; nothing else in the tree exports to C
- `include/jmap_client.h` is hand-curated, not generated. Changing an export means editing it by hand, then passing H18 (`lint-c-header`, inventory both ways), H19 (`lint-c-header-snapshot`) and H20 (`lint-c-header-types`, cross-checks declarations against `nim c --header` output)
- Error model follows SQLite: a `jmap_status` ordinal returned per call, `recordError(handle, err)` filling a per-handle slot that `jmap_errmsg` (borrowed message) and `jmap_errtype` (wire error type) read back. `jmap_strerror` is static and handle-free. No thread-local last-error state
- `JMAP_E_LIMIT = 9` is `jeLimit`: a response passed one of the client's `Limits`. A body that is not JSON is `JMAP_E_PROTOCOL`. C cannot read item failures yet, so an export whose result holds any fails with `JMAP_E_PROTOCOL`, writes no out parameter, and `jmap_errmsg` names the count and the first failure
- There is no init call. The first call to any function that starts the runtime starts it, once and thread-safely (`pthread_once`), by sealing the allocator table, installing the fatal hooks and running the renamed `NimMain` (`--nimMainPrefix:jmc`). Five functions never start it: `jmap_version`, `jmap_strerror`, `jmap_global_set_allocator`, `jmap_global_set_fatal_handler` and `jmap_global_cleanup`. Every other export begins with `guardStarted(absent)` or `guardStartedVoid()`, a `jmap_status` export with exactly `guardStarted(asCint(jsMisuse))`, and H18 checks it. After `jmap_global_cleanup()` the runtime is never restarted: statuses answer `JMAP_E_MISUSE`, accessors their absent value, `_free` nothing
- The runtime file (`jmc_runtime.c`) routes every C allocation in the library through the host's allocator (`jmap_global_set_allocator`, which must precede the first starting call) by a forced include. Fatal conditions end in the host's fatal callback and `abort()`, never `exit()` or stderr in release builds. `-d:noSignalHandler`: the library owns no signal disposition. Never import a standard module that hands Nim a buffer libc allocated (H22)
- The library is built by `scripts/build_library.sh`, not by a bare `nim c`: Nim builds a static archive, `ld -r` and `objcopy --keep-global-symbols` localise everything but the header's functions, and both `libjmap_client.a` and the shared library `libjmap_client.so.0.2` (version node `JMAP_0.2`) come from that one object, into `bin/debug` and `bin/release`. `lint-binary` gates the result
- `docs/design/17-L5-FFI-Principles.md` is authoritative for the C ABI and supersedes `.claude/rules/nim-ffi-boundary.md` and `docs/design/00-architecture.md` §5 where they disagree, except that `docs/design/18-C-ABI-Uplift-Design.md` (§6.6, §6.7, as amended) supersedes it on library start-up, cleanup and the allocator: doc 17 still describes the removed init call and its latch

## Comments

- Comments should explain _why_, never _what_. The _what_ belongs in the types.
- Comments and docstrings: British English spelling

## Licensing

Every new file needs an inline SPDX header (a `BSD-2-Clause` licence identifier plus a copyright line) or a matching annotation in `REUSE.toml`, or `just reuse` — the first step of `just ci` — fails. `ctests/`, `include/` and `examples/` match no `REUSE.toml` path glob and rely entirely on inline headers. REUSE scans this file too, so never spell a literal SPDX tag out in prose here — it gets parsed as a real one.

## Nim Coding Rules

Detailed Nim patterns are in `.claude/rules/`:
- `nim-conventions.md` — error handling, immutability, expression style, naming
- `nim-type-safety.md` — distinct types, case objects, enums, smart constructors
- `nim-functional-core.md` — L1–L3 FP idioms: safe stdlib primitives, sum-type ADTs, `withValue`, set algebra, translation boundaries
- `nim-ffi-boundary.md` — C ABI exports, type mapping, memory ownership, error projection

## Static Analysis

- Never suppress or relax nimalyzer rules (e.g. `ruleOff: "complexity"`). Always restructure code to comply. To reduce complexity decompose into sub-helpers, extract field-group comparisons, use generics for shared logic.

## Snapshot Locks

Five gates compare live output against a checked-in snapshot under
`tests/wire_contract/` and fail closed on drift. Never hand-edit a
snapshot — regenerate it, review the diff, and tag the PR.

| Snapshot | Lint | Regenerate | PR tag |
|---|---|---|---|
| `module-paths.txt` | H13 `lint-module-paths` | `just freeze-module-paths` | `[MODULE-PATH-CHANGE]` |
| `error-messages.txt` | H15 `lint-error-messages` | `just freeze-error-messages` | `[ERR-MSG-CHANGE]` |
| `public-api.txt` | H16 `lint-public-api` | `just freeze-api` | `[API-CHANGE]` |
| `type-shapes.txt` | H17 `lint-type-shapes` | `just freeze-type-shapes` | `[TYPE-SHAPE-CHANGE]` |
| `c-header.txt` | H19 `lint-c-header-snapshot` | `just snapshot-c-header` | `[C-ABI-CHANGE]` |

## Workflow

- Run `just ci` before committing — the full gate list above, including the C-header gates and the C compliance suite
- Only `just ci`'s fast gates run on push and PR (`.github/workflows/ci.yml`). Slow tests, fuzzing and the live integration suite each run only through their own recipe and their own `workflow_dispatch` workflow; never add them to `just ci` or to a push, PR or merge trigger
- The four compile-time defect audits are skip-listed from `just test` (each needs its own compile). They run only via `just lint-defect-audits`. An audit that never compiles is silent, not green.
- Use nph for formatting
