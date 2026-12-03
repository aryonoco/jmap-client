# C ABI Uplift Phase 2 (Typed Decoding) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the receive path's `std/json` tree with a typed reader
of our own over the lexer of the forked `nim-json-serialization`, so that
a response is decoded under a memory budget, one bad entity costs one
entity, and no string that is not valid UTF-8 reaches the application.

**Architecture:** A reader type (`JmapReader`) registered as its own
nim-serialization format drives the library's lexer and carries the
limits, the remaining budget and the path. Reader procs live in `read_*`
modules and are reached only through pure door modules, whose generic
`decodeBody` and `decodeSlice` compile as `func` because
nim-serialization's `decode` wraps the read. A scanner of our own
delimits values, so a method result is decoded lazily from a slice of the
body and each entity record by a fresh reader over its own slice. The
port is a strangler: type changes land first on today's decoder, readers
land beside it type by type with their tests moved across, then dispatch
and the client cut over and the tree decoders are deleted.

**Tech Stack:** Nim 2.2.14 (ARC, `strictDefs`, `strictCaseObjects`);
forks of nim-json-serialization, nim-serialization, nim-faststreams and
nim-results pinned by commit in `nimble.lock`; testament; clang 19 with
libFuzzer, ASan and UBSan for the fuzz targets; `just`; GitHub Actions on
x86-64, devcontainer on aarch64.

**Spec:** `docs/superpowers/specs/2026-12-03-c-abi-uplift-phase-2-design.md`.
Read it in full before starting. Umbrella:
`docs/design/18-C-ABI-Uplift-Design.md` (§5, §6.4–§6.6, §8, §9).
Measured groundwork: `docs/design/19-Phase-0-Spike-Results.md` (S6, S7,
rulings D-03, D-04, D-17, D-18) and the phase 2 probe report,
`tmp/spikes/p2-decode/RESULTS.md` (git-ignored until Task 21 commits it
as doc 20). The probe's code under `tmp/spikes/p2-decode/` is throwaway:
read it for how a thing was done, and write the production code fresh.

## Global Constraints

**Settings**
- Nim 2.2.14 under the `config.nims` battery. Never loosen a compiler,
  analyser or lint setting. Never add a nimalyzer `ruleOff`; decompose
  the reader instead. A dependency that trips the battery is fixed in
  its fork.
- L1–L3 modules keep `{.push raises: [], noSideEffect.}` and `func`.
  The one exception is a reader module (`read_*.nim`): `proc` under
  `{.push raises: [].}`. Every `src/` module keeps
  `{.experimental: "strictCaseObjects".}`.
- Phase 2 adds no cast of `noSideEffect` or of `raises` anywhere under
  `src/`. Reader modules, door modules and the scanner contain no cast
  at all, no `{.noSideEffect.}:` block and no import of `std/json`.
- No tool from outside apt or mise. Anything installed is mirrored in
  `.devcontainer/`.

**Rules the spec fixes**
- Leak rule (Nim #26094, #25919): a reader proc returns its value
  through a `var` parameter, never through `result`. A door binds the
  decoded value with `let` before `ok(…)`.
- A reader reads the wire pieces, then calls the type's existing smart
  constructor. No constructor's signature changes. A refusal becomes a
  violation at that path.
- The reader charges capacity, not length, and always before the
  allocation. Lists are counted and strings measured by the scanner,
  then allocated once.
- Reader flags are exactly `allowUnknownFields`, `trailingComma`,
  `allowComments`, `leadingFraction` and the two new fork flags. The
  library's default flag set is never passed.
- An `Opt[T]` member that is absent, `null` or of the wrong JSON kind
  reads as none, silently, everywhere. A value of the right kind that is
  wrong inside is a violation.
- Default limits: `maxResponseBytes` 50,000,000; `maxDepth` 300;
  `maxStringBytes` = `maxResponseBytes`; `maxListLength` 1,000,000;
  `maxMemoryBytes` 4 × `maxResponseBytes`. `maxDepth` may not exceed
  880. There is no "unlimited" value.
- The memory budget excludes the body, the allocator's overhead and a
  fixed allowance of 4,096 octets per decode call.
- Per-entity failure covers entity records only: `list` of every `/get`
  and of SearchSnippet/get, the created and updated echoes of `/set`,
  the created echoes of `/copy` and Email/import, `parsed` of
  Email/parse. A malformed element of a bare id list fails the method
  call.
- `JMAP_E_LIMIT = 9`. The C surface gains nothing else.
- Fuzz runs in `just ci` and CI use a fixed seed and run count and a
  hard cap of 10 s per target.

**Gates**
- Every gate fails closed and carries no exemption list.
- Snapshots under `tests/wire_contract/` are regenerated, never
  hand-edited. Each task that regenerates one names the tag in its
  commit body: `[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`,
  `[ERR-MSG-CHANGE]`, `[MODULE-PATH-CHANGE]`, `[C-ABI-CHANGE]`.
- Every new test, gate and fuzz run is a `just` recipe (or a testament
  file under `just test`), a step of `just ci`, and a step of
  `.github/workflows/ci.yml`.

**Seen to fail first (spec §7.4)**
- Every test and gate is run and seen to fail before the change that
  makes it pass. Save the failing output to
  `tmp/phase-2-evidence/<task>-<name>.txt` (git-ignored) and put the
  one-line result in the commit body.
- Where the tree cannot show the failure, use a deliberately broken
  local build. Never commit it, and never add a switch for it to a
  production file.

**Housekeeping**
- Work on the branch `phase-2/typed-decoding`. Its first commit adds
  this plan and the spec. The spec sits under `docs/superpowers/specs/`,
  which `.gitignore` excludes, so it needs `git add -f`.
- New files carry the inline SPDX header and copyright line used by
  their neighbours. Nim is formatted with `nph`.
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
- Commit at the end of each task. Do not push the branch and do not open
  the pull request until the owner asks.

**Stop and ask the owner** (always through the question tool, with the
context and each option's pros and cons) **when**
- a fork is to be created under the owner's GitHub account, or anything
  is to be pushed to a fork (Task 1). No pull request or issue is opened
  on a third-party repository, ever.
- the scanner cannot advance the lexer's stream past an unknown member
  (Task 8). The fallback changes behaviour and is the owner's call.
- the real decoder is slower than today's `std/json` path (Task 15).
- a default limit refuses a captured fixture or the 45 MB email list
  (Tasks 11, 13).
- a dependency brings a symbol the binary gates ban and its fork cannot
  be made to avoid it.
- a step would need a loosened setting, an exemption list, or a tool
  from neither apt nor mise.

## Decisions this plan makes

Spec §10 leaves these to the builder. They are fixed here so every task
uses the same names.

| Item | Decision |
|---|---|
| Format and reader | `JmapJson`, `JmapReader`, in `serialisation/read_core.nim` |
| What `decode` forwards to the reader's `init` | `ReadContext` (limits, budget in octets, base offset of a slice) |
| Carrier | `Decoded[T]`: `value`, `charged`, `peakCharged` |
| Doors | `decodeBody`, `decodeSlice`, `decodeSliceWithin`, `decodeResponse` in `serialisation/decode.nim` |
| Scanner | `serialisation/scan.nim`: `valueEnd`, `countItems`, `stringLen` |
| Span | `Span` (`a`, `b`: `[a, b)`), in `types/span.nim`; not re-exported by the hub |
| UTF-8 validator | `isStrictUtf8`, in `types/utf8.nim` |
| Limits | `Limits`, `LimitKind`, `parseLimits`, `defaultLimits`, in `types/limits.nim` |
| Containers | `WireMap[K, V]`, `WireSet[T]`, in `types/wire_containers.nim` |
| Raw text | `RawJson`, in `types/raw_json.nim` |
| JSON kind enum | `JsonKind`: `jkNull`, `jkBool`, `jkInteger`, `jkNumber`, `jkString`, `jkArray`, `jkObject`, in `serialisation/serde.nim`. A number token without fraction or exponent is `jkInteger` |
| New violation kinds | `svkInvalidUtf8`, `svkSyntax`, `svkTrailingData`, `svkLimit` (fields `limit: LimitKind`, `configured: int`). `svkNilNode` and `svkDepthExceeded` go when the tree decoders go (Task 18) |
| Item failure | `ItemFailure` in `serialisation/serde.nim`; the field on each result type is `failures*: seq[ItemFailure]` |
| Decode error | `DecodeError`: `violation: SerdeViolation`, `offset: int`. It is a limit overrun exactly when `violation.kind == svkLimit` |
| `jeLimit` payload | `LimitFault`: `limit: LimitKind`, `configured: int`, `path: JsonPath`, `offset: Opt[int]` |
| Transport size-cap kind | `tekResponseTooLarge`, with `limitBytes: int` |
| C status | `JMAP_E_LIMIT = 9`; `jmap_strerror` text `"limit exceeded"` |
| The two fork flags | `rawControlChars`, `leadingZeros` |
| Fork branch | `jmap-client/battery` on every fork |
| Lints | H23 `lint-reader-modules`; H24 `lint-one-results` |
| Test-support decode helper | `tests/mdecode.nim`: `fromWire`, `fromWireText`, `dispatchedFrom` |
| Test-support encoders and sent-type decoders | `tests/mwire_encode.nim`, `tests/mwire_sent.nim` |
| Counting allocator | `tests/mmemshim.c`, `tests/mmemshim.nim`; memory tests are testament files under `tests/memory/` with `matrix: "-d:useMalloc"` |
| Fuzz layout | `fuzz/targets.nim` (one static library, one `fuzz_<name>` entry per target), `fuzz/harness.c`, `scripts/build_fuzz.sh`; working corpora under `tmp/fuzz/` |
| Fuzz run in CI | per target: seeds replayed, then `-seed=1 -runs=20000`, the whole run killed at 10 s |
| Evidence | `tmp/phase-2-evidence/` |
| Local fork clones | `tmp/forks/<name>/` |

**Four calls that depart from the spec's wording or fill its
silence.** The spec file is amended to match in the commit that adds
this plan.

1. **Three door modules, not one.** The spec (§5.2) has one entry module
   as the only importer of reader modules. The core (`serialisation/`,
   `protocol/`) never imports `mail/` today, and a generic builder in
   the core resolves an entity's reader in the scope of the module that
   instantiates it. So the generic doors are defined once, in
   `serialisation/decode.nim`, and two further pure modules re-export
   them with the readers of their layer: `protocol/decode_methods.nim`
   and `mail/decode_mail.nim`. A reader module is imported only by
   another reader module or by one of the three. Measured while
   planning (below).
2. **Item failures live in the result type only.** The spec (§5.2) puts
   a failure list in the reader and in `Decoded[T]`, and (§5.9) on each
   result type. With a fresh reader per entity the list is built by the
   pure function that walks the spans, so the reader never holds one,
   and one fact has one home.
3. **Decoders of two sent-only types leave `src/`.** The spec (§5.2)
   turns every `fromJson` into a reader. `Request` and the request-side
   `Invocation` hold `JsonNode` arguments, and nothing the decoder
   returns may reach a `std/json` value. Their tree decoders move to
   test support, where the tests that inspect a built request use them.
4. **A member with a wire default follows the optional rule.** The
   spec (§5.4) states the rule for `Opt[T]` members. Some members the
   wire may omit are held with a default instead (an identity's `name`,
   a body value's two flags). Absent, `null` or of the wrong kind, they
   read as that default: one rule for every member the wire may omit.

**Measured while planning** (2026-12-03, aarch64):

- The probe reruns clean: `tmp/spikes/p2-decode/run.sh`, 157 PASS,
  0 FAIL.
- Reader scope (`tmp/spikes/p2-decode/sc_*.nim`). A generic `func` in a
  core module that stores a `{.noSideEffect, raises: [].}` closure
  calling `decodeBody[T]` compiles and decodes when the instantiating
  module imports a door that re-exports the reader module. It does not
  compile when the caller imports the generic door alone
  (`type mismatch`), and a door that imports a reader module without
  re-exporting it does not compile either (`UnusedImport`).
- The owner's forks today: `nim-json-serialization` and
  `nim-serialization` each have `jmap-client/battery` (`49fa64d`,
  `e3f2831`); `nim-results` has `strictcaseobjects-compat` (`abf14c9`)
  and no `jmap-client/battery`; `nim-faststreams` is not forked.
- CI installs no apt package today. The fuzz step is its first.

## File Structure

| Path | Responsibility |
|---|---|
| `jmap_client.nimble`, `nimble.lock` | Fork pins by URL and commit; the lock |
| `src/jmap_client/internal/types/utf8.nim` | Strict RFC 3629 validator |
| `src/jmap_client/internal/types/limits.nim` | `Limits`, its constructor, `LimitKind` |
| `src/jmap_client/internal/types/span.nim` | `Span` |
| `src/jmap_client/internal/types/raw_json.nim` | `RawJson` |
| `src/jmap_client/internal/types/wire_containers.nim` | `WireMap`, `WireSet` |
| `src/jmap_client/internal/serialisation/serde.nim` | `JsonKind`, `SerdeViolation`, `ItemFailure`, `DecodeError` |
| `src/jmap_client/internal/serialisation/scan.nim` | The structural scanner |
| `src/jmap_client/internal/serialisation/read_core.nim` | The format, the reader, charging, the path, readers of built-in shapes |
| `src/jmap_client/internal/serialisation/read_{primitives,framework,field_echo,errors,session,envelope}.nim` | Readers of the core types, one module beside each `serde_*` |
| `src/jmap_client/internal/serialisation/decode.nim` | The generic doors; re-exports the core readers |
| `src/jmap_client/internal/protocol/read_methods.nim` | Readers of the method-result shapes |
| `src/jmap_client/internal/protocol/decode_methods.nim` | `decodeMethod` and the per-entity assembly; re-exports `decode` and `read_methods` |
| `src/jmap_client/internal/mail/read_*.nim` | Readers of the mail types, one module beside each `serde_*` that decodes today, plus `read_mail_methods.nim` |
| `src/jmap_client/internal/mail/decode_mail.nim` | Mail's `decodeMethod` overloads; re-exports `decode_methods` and every mail reader |
| `src/jmap_client/internal/protocol/dispatch.nim` | Handles store a slice decoder; `get` decodes lazily |
| `src/jmap_client/internal/transport/classify.nim`, `client.nim` | Size cap for every transport; session, envelope and problem details through the doors |
| `src/jmap_client.nim`, `include/jmap_client.h` | `JMAP_E_LIMIT`; an export whose result has item failures fails |
| `tests/mdecode.nim`, `tests/mwire_encode.nim`, `tests/mwire_sent.nim`, `tests/mbulk.nim` | Test support: decode helper, encoders of receive-only types, tree decoders of sent-only types, bulk realistic input |
| `tests/mmemshim.c`, `tests/mmemshim.nim`, `tests/memory/` | Counting allocator and the tests that need it |
| `tests/lint/h23_reader_modules.nim` | The reader-module lint |
| `fuzz/`, `scripts/build_fuzz.sh` | Fuzz targets, harness and build |
| `docs/design/20-Phase-2-Probe-Results.md` | The probe's report, committed |

## Review Focus

Conditions the spec implies but its test tables do not exercise. Each
has a test in the task named.

1. **A body that is empty, only whitespace, or only a byte-order mark;
   a slice that is empty or out of range.** Expected: an error value,
   never a Defect. Pinned in `tread_entry.nim` (Task 8, Step 1).
2. **A map or set left at its zero value** (`default(WireMap[K, V])`),
   which is what a `strictDefs` record holds before the reader fills
   it. Expected: it is the empty container; `len` is 0, `get` is none,
   iteration yields nothing. Pinned in `twire_containers.nim` (Task 3,
   Step 1).
3. **The same key in `created` twice, or in both `created` and
   `notCreated`.** Expected: the entry appears once; within one map the
   last on the wire wins, and a key in both ends as the error, as
   today. Pinned in `tpartial_failure.nim` (Task 15, Step 1).
4. **A hundred thousand bad entities.** The failure list is itself
   memory. Expected: the call fails with `jeLimit` when the list would
   pass the budget; it never grows unbounded. Pinned in
   `tpartial_failure.nim` (Task 15, Step 1).
5. **`dr.get(handle)` called twice on one response.** The body is kept
   and nothing is consumed. Expected: two equal results. Pinned in
   `tdeferred.nim` (Task 16, Step 1).
6. **A custom `Transport` hands back a body over the cap.** Today only
   the built-in transport checks. Expected: `jeLimit`, naming
   `maxResponseBytes` and its configured value. Pinned in
   `tsize_cap.nim` (Task 6, Step 1).

---

### Task 1: The dependency set, the lock, and `vendor/` gone

Spec §5.1, goal G1. Nothing under `src/` uses the new packages yet;
this task only makes them resolvable and makes `results` come from the
fork.

**Files:**
- Create: `nimble.lock`, `tests/lint/h24_deps_probe.nim`
- Modify: `jmap_client.nimble`, `config.nims`, `justfile`,
  `.github/workflows/ci.yml`, `REUSE.toml`,
  `examples/jmap-cli/nim.cfg`, `examples/jmap-cli/README.md`,
  `scripts/api_oracle.nim`, `tests/lint/th10_internal_boundary.nim`,
  `CLAUDE.md` ("Dependencies")
- Delete: `vendor/`
- Outside the repository: local clones under `tmp/forks/`

**Interfaces:**
- Produces: the packages `results`, `serialization`,
  `json_serialization`, `faststreams`, `stew` importable under the
  repository's `config.nims`; `JsonReaderFlag.rawControlChars` and
  `JsonReaderFlag.leadingZeros` in the fork; the recipe
  `just lint-one-results`.

- [ ] **Step 1: Write the gate, and see it fail.**
  `tests/lint/h24_deps_probe.nim` imports `results`, `serialization`,
  `json_serialization` and `faststreams/inputs` and uses one symbol of
  each. Recipe `lint-one-results` compiles it with
  `nim c --compileOnly --processing:filenames --listFullPaths:on`,
  keeps the lines matching `/results\.nim`, drops those under
  `/json_serialization/pkg/`, and passes only if exactly one line is
  left and its path lies inside the nimble package directory
  (`nimble path results`). It uses `set -euo pipefail` and `test -s`.

  Run: `just lint-one-results`
  Expected: FAIL (the probe does not compile: no `serialization`).

- [ ] **Step 2: Prepare the fork commits locally,** in `tmp/forks/`.
  - `nim-json-serialization`, from `49fa64d`: one commit adding
    `rawControlChars` (a string may hold raw U+0001 to U+001F) and
    `leadingZeros` (a number's integer part may start with zeros) to
    `JsonReaderFlag`, both off in every default set, with tests for
    each flag on and off. Raw U+0000 stays refused.
  - `nim-faststreams`, from the commit the S7 lock names: one commit
    removing the `NULL + 0` on empty input (doc 19, S6, "UBSan").
  - `nim-results`, from upstream 0.5.1: one commit carrying the
    patches in `vendor/nim-results`. If `strictcaseobjects-compat`
    (`abf14c9`) is already exactly that, the new branch points at it.
  - `nim-serialization`: `e3f2831`, untouched.

- [ ] **Step 3: Run upstream's suites on the patched trees.**
  For json-serialization: its own test task in the four `--threads` ×
  `--mm` combinations of doc 19 S7, with the two flags off.
  Expected: the same result as S7 recorded for `49fa64d`, plus the new
  flag tests passing. Save to
  `tmp/phase-2-evidence/01-upstream-suites.txt`.

- [ ] **Step 4: Stop and ask the owner** before any of these, in one
  question: create the fork `aryonoco/nim-faststreams`; push
  `jmap-client/battery` to the json-serialization, faststreams and
  results forks. Proceed only on a yes. Record the four commit ids.

- [ ] **Step 5: Pin and lock.** In `jmap_client.nimble`, replace the
  vendoring comment with one `requires` per fork, by URL and full
  commit id; `nim-stew` and `nim-unittest2` resolve by name. Generate
  `nimble.lock` (doc 19 S7, "The lock"). Remove the
  `vendor/nim-results` path switch and its comment from `config.nims`.

- [ ] **Step 6: Delete `vendor/` and every reference to it:** the four
  `--path:vendor/nim-results` flags and the `lint-style` filter in the
  `justfile`; the `REUSE.toml` annotation;
  `examples/jmap-cli/nim.cfg` and its README line; the provenance
  match in `scripts/api_oracle.nim`; the `vendor` skip in
  `th10_internal_boundary.nim`. `lint-style` must pass with no filter:
  a style diagnostic from a dependency is fixed in its fork.

- [ ] **Step 7: Wire the gate.** Add `lint-one-results` to the `ci`
  recipe after `lint-banned-imports`, and as a step of `ci.yml`.

- [ ] **Step 8: Prove the lock restores cold.**

  Run: `NIMBLE_DIR="$(mktemp -d)" nimble install -d --accept && just lint-one-results`
  Expected: PASS, one `results.nim`, from the fork.

- [ ] **Step 9: Update `CLAUDE.md` "Dependencies"** to the table of
  spec §5.1, and add `lint-one-results` to "Commands".

- [ ] **Step 10: Run the full gate.**

  Run: `just ci`
  Expected: green; H16 and H17 snapshots unchanged.

- [ ] **Step 11: Commit** — `nimble: pin the decode dependencies and drop vendor/`

---

### Task 2: Strict UTF-8, `Limits`, `Span`, `RawJson`

Four small L1 pieces with no dependency on the new packages. Spec §5.4,
§5.5, §5.10, §5.12.

**Files:**
- Create: `src/jmap_client/internal/types/{utf8,limits,span,raw_json}.nim`
- Modify: `src/jmap_client/internal/types.nim` (re-export `limits` and
  `raw_json`, the latter `except parseRawJson`; `utf8` and `span` are
  not re-exported)
- Test: `tests/unit/tutf8.nim`, `tests/unit/tlimits.nim`,
  `tests/unit/traw_json.nim`, `tests/property/tprop_utf8.nim`

**Interfaces:**
- Produces:

  ```nim
  # utf8.nim
  func isStrictUtf8*(s: openArray[char]): bool

  # limits.nim
  type LimitKind* = enum
    lkResponseBytes = "maxResponseBytes"
    lkDepth = "maxDepth"
    lkStringBytes = "maxStringBytes"
    lkListLength = "maxListLength"
    lkMemoryBytes = "maxMemoryBytes"
  type Limits* = object # sealed; one accessor per field, named as the enum's strings
  func parseLimits*(
    maxResponseBytes = 50_000_000,
    maxDepth = 300,
    maxListLength = 1_000_000,
    maxStringBytes = Opt.none(int), # none: maxResponseBytes
    maxMemoryBytes = Opt.none(int), # none: 4 × maxResponseBytes
  ): Result[Limits, ValidationError]
  func defaultLimits*(): Limits
  func value*(l: Limits, k: LimitKind): int
  const maxDepthCeiling* = 880

  # span.nim
  type Span* = object
    a*, b*: int ## octets [a, b) of one JSON value

  # raw_json.nim
  type RawJson* = object # sealed
  func parseRawJson*(text: sink string): Result[RawJson, ValidationError]
    ## refuses text that is not strict UTF-8; checks nothing else
  func text*(r: RawJson): lent string
  func `$`*(r: RawJson): string
  func `==`*(a, b: RawJson): bool # octet equality
  ```

- [ ] **Step 1: Write the failing tests.**

  `tutf8.nim`, one block per row; the whole table is the test:

  | Octets | `isStrictUtf8` |
  |---|---|
  | `""`, `"abc"`, `"\xC3\xA9"`, `"\xE2\x82\xAC"`, `"\xF0\x9F\x98\x80"`, `"\x00"` | true |
  | `"\xF4\x8F\xBF\xBF"` (U+10FFFF) | true |
  | `"\xED\xA0\x80"`, `"\xED\xBF\xBF"` (encoded surrogates) | false |
  | `"\xC0\x80"`, `"\xC1\xBF"`, `"\xE0\x80\x80"`, `"\xE0\x9F\xBF"`, `"\xF0\x80\x80\x80"`, `"\xF0\x8F\xBF\xBF"` (overlong) | false |
  | `"\xF4\x90\x80\x80"`, `"\xF5\x80\x80\x80"` (above U+10FFFF) | false |
  | `"\x80"`, `"a\xBF"` (lone continuation) | false |
  | `"\xC3"`, `"\xE2\x82"`, `"\xF0\x9F\x98"` (truncated) | false |
  | `"\xFE"`, `"\xFF"` | false |

  The same file asserts the control of spec §7.4:
  `std/unicode.validateUtf8("\xED\xA0\x80") == -1` (the standard
  library accepts an encoded surrogate), so the table would not pass
  against it.

  `tprop_utf8.nim`: for random octet strings, `isStrictUtf8(s)` equals
  a reference written in the test as a decode loop over code points
  that refuses surrogates, overlong forms and values above U+10FFFF.

  `tlimits.nim`:

  ```nim
  block defaults:
    let l = defaultLimits()
    doAssert l.maxResponseBytes == 50_000_000
    doAssert l.maxDepth == 300
    doAssert l.maxStringBytes == 50_000_000
    doAssert l.maxListLength == 1_000_000
    doAssert l.maxMemoryBytes == 200_000_000
    doAssert l.value(lkDepth) == 300
  block derivedFollowTheCap:
    let l = parseLimits(maxResponseBytes = 1000).get()
    doAssert l.maxStringBytes == 1000 and l.maxMemoryBytes == 4000
  block noUnlimited:
    doAssert parseLimits(maxResponseBytes = 0).isErr
    doAssert parseLimits(maxDepth = 0).isErr
    doAssert parseLimits(maxListLength = 0).isErr
    doAssert parseLimits(maxStringBytes = Opt.some(0)).isErr
    doAssert parseLimits(maxMemoryBytes = Opt.some(-1)).isErr
  block stackRule:
    doAssert parseLimits(maxDepth = 880).isOk
    doAssert parseLimits(maxDepth = 881).isErr
    doAssert 2 * maxDepthCeiling + 25 <= 2000 - 200
  block noOverflow:
    doAssert parseLimits(maxResponseBytes = int.high).isErr # 4 × cap must fit
  ```

  `traw_json.nim`: `parseRawJson("{\"a\":1,}")` is ok and its `text`
  is those octets unchanged (not checked to be JSON);
  `parseRawJson("\xED\xA0\x80")` is an error.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/unit/tutf8.nim` (and the other three)
  Expected: FAIL, the modules do not exist.

- [ ] **Step 3: Implement the four modules.** `Limits` and `RawJson`
  follow the tree's sealed-object pattern (private `raw*` fields,
  accessors, constructor returning `Result`). `isStrictUtf8` is a
  byte-class loop with no table allocation.

- [ ] **Step 4: Run the tests, then the snapshot locks**

  Run: `just test-file` on each of the four, then `just freeze-api freeze-type-shapes` and review the diff
  Expected: PASS; the diff adds `Limits`, `LimitKind`, `parseLimits`,
  `defaultLimits`, `maxDepthCeiling`, `RawJson`, `text` and nothing else.

- [ ] **Step 5: Commit** — `types: add strict UTF-8, Limits, Span and RawJson`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`)

---

### Task 3: `WireMap` and `WireSet`

Spec §5.6. Two immutable containers whose every allocation size our
code computes.

**Files:**
- Create: `src/jmap_client/internal/types/wire_containers.nim`
- Modify: `src/jmap_client/internal/types.nim` (re-export, `except` the
  two decoder-side constructors and the two size functions)
- Test: `tests/unit/twire_containers.nim`,
  `tests/property/tprop_wire_containers.nim`

**Interfaces:**
- Produces:

  ```nim
  type WireMap*[K, V] = object # sealed
  type WireSet*[T] = object # sealed

  func toWireMap*[K, V](pairs: openArray[(K, V)]): WireMap[K, V]
  func len*[K, V](m: WireMap[K, V]): int
  func contains*[K, V](m: WireMap[K, V], key: K): bool
  func get*[K, V](m: WireMap[K, V], key: K): Opt[V]
  iterator pairs*[K, V](m: WireMap[K, V]): (K, V)
  iterator keys*[K, V](m: WireMap[K, V]): K
  iterator values*[K, V](m: WireMap[K, V]): V
  func `==`*[K, V](a, b: WireMap[K, V]): bool # as maps: order does not count
  func `$`*[K, V](m: WireMap[K, V]): string

  func toWireSet*[T](items: openArray[T]): WireSet[T]
  func len*[T](s: WireSet[T]): int
  func contains*[T](s: WireSet[T], item: T): bool
  iterator items*[T](s: WireSet[T]): T
  func `==`*[T](a, b: WireSet[T]): bool
  func `$`*[T](s: WireSet[T]): string

  # For the decoder only (filtered from the hub):
  func wireMapOctets*(K, V: typedesc, count: int): int
    ## exactly what `wireMapFromOwned` requests for `count` entries, with
    ## the 8-octet capacity word of each of its allocations
  func wireMapFromOwned*[K, V](entries: sink seq[(K, V)]): WireMap[K, V]
    ## takes the sequence as allocated; compacts repeats in place
  func wireSetOctets*(T: typedesc, count: int): int
  func wireSetFromOwned*[T](items: sink seq[T]): WireSet[T]
  ```

  `K` and `T` need `hash` and `==`. A repeated key keeps the position
  of its first occurrence and the value of its last, which is what
  `std/json` does today. Entries sit in one sequence in wire order; the
  index is one further sequence whose length is a function of `count`
  alone. An empty container allocates nothing.

- [ ] **Step 1: Write the failing tests.**

  `twire_containers.nim`:

  ```nim
  block basics:
    let m = toWireMap({"b": 2, "a": 1, "c": 3})
    doAssert m.len == 3
    doAssert m.get("a") == Opt.some(1)
    doAssert m.get("z").isNone
    doAssert "c" in m and "z" notin m
    var order: seq[string] = @[]
    for k, _ in m.pairs: order.add k
    doAssert order == @["b", "a", "c"] # wire order, not sorted
  block repeatedKeyFirstPositionLastValue:
    let m = toWireMap({"a": 1, "b": 2, "a": 9})
    doAssert m.len == 2 and m.get("a") == Opt.some(9)
    var order: seq[string] = @[]
    for k in m.keys: order.add k
    doAssert order == @["a", "b"]
  block zeroValueIsEmpty: # Review Focus 2
    let m = default(WireMap[string, int])
    doAssert m.len == 0 and m.get("a").isNone and "a" notin m
    for _ in m.pairs: doAssert false
    doAssert m == toWireMap(newSeq[(string, int)]())
    let s = default(WireSet[string])
    doAssert s.len == 0 and "a" notin s
  block equalityIgnoresOrder:
    doAssert toWireMap({"a": 1, "b": 2}) == toWireMap({"b": 2, "a": 1})
    doAssert toWireMap({"a": 1}) != toWireMap({"a": 2})
  block lookupIsNotLinear:
    var pairs: seq[(int, int)] = @[]
    for i in 0 ..< 50_000: pairs.add (i, i * 2)
    let m = toWireMap(pairs)
    for i in 0 ..< 50_000: doAssert m.get(i) == Opt.some(i * 2)
    doAssert m.get(50_000).isNone
  block ownedConstructorAgrees:
    doAssert wireMapFromOwned(@[("a", 1), ("b", 2), ("a", 9)]) ==
      toWireMap({"a": 9, "b": 2})
  block sets:
    let s = toWireSet(["x", "y", "x"])
    doAssert s.len == 2 and "x" in s and "q" notin s
    doAssert s == toWireSet(["y", "x"])
  ```

  The 50,000-entry block must finish in well under a second in a debug
  build; a linear lookup would not.

  `tprop_wire_containers.nim`: for random lists of pairs with repeated
  keys, a `WireMap` agrees with a `std/tables.Table` built by
  assigning the pairs in order: same `len`, same `get` for every key
  present and for absent keys; and its key order equals the order of
  first occurrence.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/unit/twire_containers.nim`
  Expected: FAIL, the module does not exist.

- [ ] **Step 3: Implement.** No operation raises: every index access
  is by a checked loop bound or `Opt`. The octet functions are pure
  arithmetic and are held to the allocator by the gate of Task 9.

- [ ] **Step 4: Run the tests and the locks**

  Run: both test files; `just analyse`; `just freeze-api freeze-type-shapes`
  Expected: PASS; the diff adds the two types and the public
  operations above, and none of the four decoder-side functions.

- [ ] **Step 5: Commit** — `types: add WireMap and WireSet`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`)

---

### Task 4: Decoder-filled maps and sets become `WireMap` and `WireSet`

Spec §5.6, on today's decoder. The tree decoders keep working: each
builds its `Table` or `HashSet` as now and converts at the end. That
conversion is interim code which Tasks 10 to 15 replace.

**Files:**
- Modify (types):
  `types/session.nim` (`Session.accounts`, `Session.primaryAccounts`,
  `UriTemplate`'s variable set), `types/capabilities.nim`
  (`collationAlgorithms`), `types/account_capability_schemas.nim`
  (`emailQuerySortOptions`), `types/envelope.nim` (`Response`'s
  `createdIds` only; `Request`'s stays a `Table`),
  `types/submission_atoms.nim` (the extension map),
  `protocol/methods.nim` (`createResults`, `updateResults`,
  `destroyResults` on `SetResponse`; `createResults` on `CopyResponse`;
  the six iterators over them), `protocol/dispatch.nim`
  (`createdIds(dr)`), `mail/email.nim` (`bodyValues`,
  `requestedHeaders`, `requestedHeadersAll` on the three email shapes;
  `EmailImportResponse.createResults`), `mail/mail_methods.nim`
  (`parsed`), `mail/keyword.nim` (`KeywordSet`), `mail/mailbox.nim`
  (`MailboxIdSet` and its sibling), `mail/submission_status.nim`
  (`DeliveryStatusMap`), `mail/submission_param.nim`
  (`SubmissionParams`)
- Modify (their decoders and readers of those fields): the matching
  `serde_*` modules, `protocol/preflight.nim`, `one_shot.nim`
  (`readCreatedId`), `src/jmap_client.nim` (`ensureCaches`)
- Create: `tests/mwire_shims.nim`, `tests/unit/twire_fields.nim`
- Modify: `tests/massertions.nim`, `tests/mfixtures.nim`,
  `tests/integration/live/mlive.nim` (re-export the shims), and the
  tests the compiler names

**Interfaces:**
- Consumes: Task 3.
- Produces: every field above typed `WireMap[…]` or `WireSet[…]` with
  the key and value types it has today. Maps the application builds to
  send (`create`, the update sets, blueprint headers) stay
  `std/tables`. The public constructors of `KeywordSet`,
  `MailboxIdSet`, `SubmissionParams` and `DeliveryStatusMap` keep their
  signatures.
- Produces: `tests/mwire_shims.nim`: templates `[]`, `withValue`,
  `getOrDefault`, `hasKey` and `card` over `get`, `contains` and `len`,
  so test call sites keep their shape.

- [ ] **Step 1: Write the failing test** `tests/unit/twire_fields.nim`

  ```nim
  doAssert default(Session).accounts is WireMap[AccountId, Account]
  doAssert default(Session).primaryAccounts is WireMap[string, AccountId]
  doAssert default(CoreCapabilities).collationAlgorithms is WireSet[CollationAlgorithm]
  doAssert default(SetResponse[MailboxCreatedItem, PartialMailbox]).createResults is
    WireMap[CreationId, Result[MailboxCreatedItem, SetError]]
  doAssert default(SetResponse[MailboxCreatedItem, PartialMailbox]).updateResults is
    WireMap[Id, Result[Opt[PartialMailbox], SetError]]
  doAssert default(SetResponse[MailboxCreatedItem, PartialMailbox]).destroyResults is
    WireMap[Id, Result[void, SetError]]
  doAssert default(Email).bodyValues is WireMap[PartId, EmailBodyValue]
  doAssert default(Email).requestedHeaders is Opt[WireMap[HeaderPropertyKey, HeaderValue]]
  doAssert default(EmailParseResponse).parsed is WireMap[BlobId, ParsedEmail]
  ```

  One line per field in the Files list. Where a type cannot be
  default-constructed, assert on `typeof` of the accessor instead.
  A second block decodes `makeSetResponseJson()` from `mfixtures` and
  checks that the created entries come back in wire order.

- [ ] **Step 2: Run it and see it fail**

  Run: `just test-file tests/unit/twire_fields.nim`
  Expected: FAIL, `Table[...]` is not `WireMap[...]`.

- [ ] **Step 3: Change the types and convert in the decoders.** Each
  tree decoder ends with `toWireMap` or `toWireSet`. Fix the three
  `src/` consumers. `KeywordSet` and its siblings keep any accessor
  that returned the underlying `HashSet` by returning a `WireSet`.

- [ ] **Step 4: Add the shims and make the suite compile.** Re-export
  `mwire_shims` from `massertions`, `mfixtures` and `mlive`. Fix what
  the compiler still names. Then compile what `just test` skips:

  Run: `for f in tests/integration/live/*.nim $(grep -v '^#' tests/testament_skip.txt | grep -v /live/); do nim check --hints:off "$f" || exit 1; done`
  Expected: no error.

- [ ] **Step 5: Run the suite and regenerate the locks**

  Run: `just test`, then `just test-file` on each skip-listed file under `tests/serde`, `tests/protocol`, `tests/stress` and `tests/property`; `just build && just test-c`; `just build-c-bench`; `just freeze-api freeze-type-shapes`
  Expected: green; the snapshot diff shows only the fields above
  changing type.

- [ ] **Step 6: Commit** — `types: hold decoded maps and sets in WireMap and WireSet`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`)

---

### Task 5: `RawJson` replaces `JsonNode` on what is received

Spec §5.10, on today's decoder. Interim: the tree decoder renders the
node (`$node`), so the text is normalised, not the server's octets.
Tasks 10 and 11 make it exact.

**Files:**
- Modify: `types/errors.nim` (`extras` on `RequestError`, `MethodError`,
  `SetError`, and every constructor that takes it),
  `types/capabilities.nim` and `types/account_capability_schemas.nim`
  (the raw-data arms; both `asRawData`), `protocol/builder.nim`
  (`addEcho`, `addCapabilityInvocation` return
  `ResponseHandle[RawJson]`), `protocol/methods.nim` (the `JsonNode`
  identity decoder becomes one for `RawJson`),
  `serialisation/serde_errors.nim`, `serialisation/serde_session.nim`,
  `serialisation/serde_helpers.nim` (`collectExtras`)
- Delete from `src/`: `toJson` of `RequestError`, `MethodError`,
  `SetError`, `SetResponse`, `CopyResponse` (with the three
  `emitSplit*` helpers), `ServerCapability`, `AccountCapabilityEntry`,
  `Account`, `Session`
- Create: `tests/mwire_encode.nim` (those encoders, building wire text
  for the tests), `tests/unit/traw_fields.nim`
- Modify: `tests/mtransport.nim` (`makeDefaultSessionJson`,
  `makeSessionJsonWithCoreCaps`), `tests/massertions.nim` (re-export),
  the tests the compiler names

**Interfaces:**
- Consumes: Task 2 (`RawJson`, `parseRawJson`).
- Produces: `extras*: Opt[RawJson]`; `asRawData(…): Opt[RawJson]`;
  `ResponseHandle[RawJson]` from the two raw builders; their arguments
  stay `JsonNode`. A capability arm that had no data holds the text
  `{}`.
- Produces: `tests/mwire_encode.nim` exports `toJson` for the nine
  types above with today's output, embedding a `RawJson` by parsing its
  text.

- [ ] **Step 1: Write the failing test** `tests/unit/traw_fields.nim`

  ```nim
  doAssert default(MethodError).extras is Opt[RawJson]
  doAssert default(RequestError).extras is Opt[RawJson]
  doAssert default(SetError).extras is Opt[RawJson]
  block extrasKeepUnknownMembers:
    let e = MethodError
      .fromJson(%*{"type": "serverFail", "x-vendor": {"a": [1, 2]}, "n": 7})
      .get()
    doAssert parseJson(e.extras.get().text) == %*{"x-vendor": {"a": [1, 2]}, "n": 7}
  block noExtrasIsNone:
    doAssert MethodError.fromJson(%*{"type": "serverFail"}).get().extras.isNone
  block vendorCapabilityKeepsItsData:
    let cap = ServerCapability
      .fromJson("https://vendor.example/ext", %*{"limit": 5})
      .get()
    doAssert parseJson(cap.asRawData().get().text) == %*{"limit": 5}
  ```

  Adjust the two decode calls to the signatures those functions have
  today.

- [ ] **Step 2: Run it and see it fail**

  Run: `just test-file tests/unit/traw_fields.nim`
  Expected: FAIL, `Opt[JsonNode]` is not `Opt[RawJson]`.

- [ ] **Step 3: Change the types; move the nine encoders to test
  support.** Confirm nothing under `src/` called them:
  `just lint` must pass with them gone.

- [ ] **Step 4: Port the tests.** A test that read `extras` or
  `asRawData` as a tree parses `.text`. A round-trip test of a moved
  encoder imports `mwire_encode`. Compile the skip-listed and live
  files as in Task 4, Step 4.

- [ ] **Step 5: Run the gates**

  Run: `just test`; the skip-listed files of `tests/serde`, `tests/stress`, `tests/property`, `tests/unit` by `just test-file`; `just lint-typed-builder-jsonnode`; `just freeze-api freeze-type-shapes`
  Expected: green; the diff removes the nine `toJson` rows that were
  public and retypes the fields above.

- [ ] **Step 6: Commit** — `types: keep unrecognised data as RawJson, not JsonNode`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`)

---

### Task 6: Limit errors, the violation kinds, `JMAP_E_LIMIT`, the size cap

Spec §5.5 ("The size cap has two checks"), §5.11.

**Files:**
- Modify: `serialisation/serde.nim`, `serialisation/serde_helpers.nim`,
  `serialisation/serde_diagnostics.nim`, `types/errors.nim`,
  `protocol/jmap_error.nim`, `protocol.nim` (hub filter),
  `transport.nim`, `transport/classify.nim`, `client.nim`,
  `src/jmap_client.nim`, `include/jmap_client.h`
- Test: `tests/unit/tsize_cap.nim`, `tests/unit/tlimit_error.nim`, one
  assertion block in an existing `ctests/t*.c`

**Interfaces:**
- Consumes: Task 2 (`Limits`, `LimitKind`).
- Produces, in `serde.nim`:

  ```nim
  type JsonKind* = enum
    jkNull = "null", jkBool = "boolean", jkInteger = "integer",
    jkNumber = "number", jkString = "string", jkArray = "array",
    jkObject = "object"
  # SerdeViolation: svkWrongKind and svkNilNode name JsonKind; new arms:
  #   svkInvalidUtf8, svkTrailingData        (no fields)
  #   svkSyntax       syntaxDetail*: string
  #   svkLimit        limit*: LimitKind; configured*: int
  type ItemPositionKind* = enum ipIndex, ipKey
  type ItemFailure* = object
    id*: Opt[Id] ## the entity's id, when it could be recovered
    violation*: SerdeViolation ## its path starts at the method result
    case positionKind*: ItemPositionKind
    of ipIndex: index*: int
    of ipKey: key*: string
  type DecodeError* = object
    violation*: SerdeViolation
    offset*: int ## octet offset in the whole body; -1 when unknown
  ```

- Produces, elsewhere:

  ```nim
  # types/errors.nim
  #   TransportErrorKind gains tekResponseTooLarge, with limitBytes*: int
  # protocol/jmap_error.nim
  type LimitFault* = object
    limit*: LimitKind
    configured*: int
    path*: JsonPath ## empty when not inside a body
    offset*: Opt[int]
  #   JmapErrorKind gains jeLimit, arm `limit*: LimitFault`
  func jmapLimit*(fault: LimitFault): JmapError
  func toJmapError*(e: DecodeError): JmapError
  func toJmapError*(e: DecodeError, callId: MethodCallId): JmapError
    ## svkLimit → jeLimit; anything else → jeProtocol(protocolDecode(…))
  # toJmapError(TransportError): tekResponseTooLarge → jeLimit
  # client.nim
  proc initJmapClient*(endpoint, credential, transport; limits = defaultLimits())
  proc initJmapClient*(endpoint, credential; limits = defaultLimits())
    ## the second builds its transport with maxResponseBytes = the limits' cap
  func limits*(client: JmapClient): Limits
  ```

  `ItemFailure`, `ItemPositionKind`, `LimitFault`, `JsonKind` are
  public wherever `SerdeViolation` is public today; `jmapLimit`,
  `toJmapError(DecodeError…)` and `DecodeError` are filtered from the
  hub.
- Produces, in C: `JMAP_E_LIMIT = 9, /* a configured limit was exceeded */`
  after `JMAP_E_SET` in `jmap_status`; `jmap_strerror(JMAP_E_LIMIT)`
  is `"limit exceeded"`.

- [ ] **Step 1: Write the failing tests.**

  `tsize_cap.nim` (Review Focus 6), with a transport built by
  `newTransport` that returns a 200 `application/json` body of a given
  length:

  ```nim
  block customTransportAtTheCapPasses:
    # limits.maxResponseBytes = 1000; session body padded to exactly 1000 octets
    doAssert client.fetchSession().isOk
  block customTransportOverTheCap:
    # the same body with one more octet of padding
    let e = client.fetchSession().error()
    doAssert e.kind == jeLimit
    doAssert e.limit.limit == lkResponseBytes and e.limit.configured == 1000
  block builtInTransportKindMapsToLimit:
    let te = sizeLimitExceeded("response body", 1001, 1000)
    doAssert te.kind == tekResponseTooLarge and te.limitBytes == 1000
    doAssert toJmapError(te).kind == jeLimit
  block theSmallerCapWins:
    # transport cap 500, limits cap 1000, body 600 octets: refused by the transport
    doAssert client.fetchSession().error().limit.configured == 500
  ```

  `tlimit_error.nim`:

  ```nim
  block limitViolationBecomesJeLimit:
    let de = DecodeError(
      violation: SerdeViolation(
        kind: svkLimit, path: emptyJsonPath() / "list" / 3,
        limit: lkStringBytes, configured: 10),
      offset: 42)
    let e = toJmapError(de)
    doAssert e.kind == jeLimit and e.limit.limit == lkStringBytes
    doAssert e.limit.configured == 10 and e.limit.offset == Opt.some(42)
    doAssert $e.limit.path == "/list/3"
  block otherViolationsStayProtocol:
    let de = DecodeError(
      violation: SerdeViolation(kind: svkInvalidUtf8, path: emptyJsonPath()),
      offset: 0)
    doAssert toJmapError(de).kind == jeProtocol
  block wrongKindNamesOurOwnKinds:
    let v = Id.fromJson(%*42).error()
    doAssert v.kind == svkWrongKind
    doAssert v.expectedKind == jkString and v.actualKind == jkInteger
  ```

  C: in an existing canned test, `assert(JMAP_E_LIMIT == 9)` and
  `assert(strcmp(jmap_strerror(JMAP_E_LIMIT), "limit exceeded") == 0)`.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/unit/tsize_cap.nim`; `just test-file tests/unit/tlimit_error.nim`
  Expected: FAIL to compile (`jeLimit` undeclared).

- [ ] **Step 3: Implement the Nim side.** The tree helpers map
  `JsonNodeKind` to `JsonKind` (`JInt` to `jkInteger`, `JFloat` to
  `jkNumber`). The classifier's two entry points take the client's
  `Limits` and refuse a body longer than `maxResponseBytes` before
  parsing it. The built-in transport keeps its parameter and its early
  check, and zero still means no cap there. Every `case` over
  `JmapErrorKind`, `TransportErrorKind` and `SerdeViolationKind` gains
  its arm; the compiler lists them.

- [ ] **Step 4: Implement the C side.** `jsLimit = 9`, `statusOf`,
  `statusText`; edit `include/jmap_client.h` by hand, and its status
  prose.

- [ ] **Step 5: Run the gates and regenerate**

  Run: `just test`; `just lint-c-header lint-c-header-types`; `just snapshot-c-header`; `just freeze-api freeze-type-shapes freeze-error-messages`; `just build && just test-c`
  Expected: green. H15's diff gains the `jeLimit` and
  `tekResponseTooLarge` messages and the reworded wrong-kind message.

- [ ] **Step 6: Commit** — `errors: add the limit arm, JMAP_E_LIMIT and our own JSON kinds`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`, `[ERR-MSG-CHANGE]`,
  `[C-ABI-CHANGE]`)

---

### Task 7: The structural scanner

Spec §5.7. Pure L2, no library underneath, no allocation, no recursion.

**Files:**
- Create: `src/jmap_client/internal/serialisation/scan.nim`
- Test: `tests/serde/tscan.nim`, `tests/serde/tscan_differential.nim`

**Interfaces:**
- Consumes: `Span` (Task 2).
- Produces:

  ```nim
  func valueEnd*(s: openArray[char], start: int): Opt[int]
    ## One past the last octet of the value that starts at or after `start`
    ## (white space and comments before it are skipped). None when the
    ## input ends inside the value, or holds no value.
  func valueSpan*(s: openArray[char], start: int): Opt[Span]
    ## The same value as [a, b), with `a` at its first octet.
  func countItems*(s: openArray[char], start: int): Opt[int]
    ## Elements of the array, or members of the object, at `start`.
  func stringLen*(s: openArray[char], start: int): Opt[int]
    ## Octets between the quotes of the string at `start`, escapes uncounted.
  ```

  The scanner tracks string boundaries, backslashes, `//` and `/* */`
  comments, and one bracket depth counter. It does not check escapes,
  numbers or literals and does not match bracket kinds.

- [ ] **Step 1: Write the failing tests.**

  `tscan.nim`, a table of `(input, start, expected end)`:

  | Input | `valueEnd(s, 0)` |
  |---|---|
  | `"abc"` (with quotes) followed by `,1` | 5 |
  | `"a]\"}"` (a string holding a bracket, an escaped quote, a brace) | its closing quote + 1 |
  | `"a\\"` (a string ending in an escaped backslash) then `]` | 5 |
  | `[1,[2,{"k":"]"}],3] x` | index of the last `]` + 1 |
  | `{"a":/* ] " */1}` | 16 |
  | `[1 // ]` + newline + `]` | index of the last `]` + 1 |
  | `  \n 12.5e3,` | 9 |
  | `true}` | 4 |
  | `[1,2` , `"abc` , `{"a":` , `/* x` , `` (empty), `   ` | none |

  and for counting: `countItems("[]", 0) == 0`; `"[1,[2,3],\"a,b\"]"`
  is 3; `{"a":1,"b":{"c":2}}` is 2; `[1,2,]` (trailing comma) is 2;
  `[/* , */1]` is 1; `countItems("12", 0)` is none.
  `stringLen("\"a\\nb\"", 0) == 4`.

  A block builds an unknown value nested 1,000 arrays deep and checks
  `valueEnd` returns its length; a second, 1,000,000 deep, also
  returns (no recursion).

  `tscan_differential.nim`: for every file under
  `tests/testdata/captured/`, walk the document with
  `json_serialization`'s lexer, and at the start of every value at
  every depth compare `valueEnd` with the offset the library reaches
  after skipping that value. They must agree on all of them. Print the
  number of values compared; it must be above 10,000.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/serde/tscan.nim`
  Expected: FAIL, the module does not exist.

- [ ] **Step 3: Implement.** One loop with a small state enum (in a
  value, in a string, after a backslash, in a line comment, in a block
  comment). Index access only through the loop bound.

- [ ] **Step 4: Run the tests and the analyser**

  Run: both files; `just analyse`
  Expected: PASS.

- [ ] **Step 5: Commit** — `serialisation: add the structural scanner`

---

### Task 8: The reader core, the door, and the reader-module lint

Spec §5.2 to §5.4, §5.7 ("Unknown members"), and the purity and lint
rows of §7.2. This task proves the one thing the probe did not run:
skipping an unknown member by advancing the lexer's stream.

**Files:**
- Create: `src/jmap_client/internal/serialisation/read_core.nim`,
  `src/jmap_client/internal/serialisation/decode.nim`,
  `tests/mdecode.nim`, `tests/lint/h23_reader_modules.nim`
- Test: `tests/serde/tread_entry.nim`, `tread_grammar.nim`,
  `tread_numbers.nim`, `tread_strings.nim`, `tread_optionals.nim`,
  `tread_unknown.nim`; `tests/compile/treject_reader_from_func.nim`,
  `tests/compile/treject_decode_without_door.nim`
- Modify: `justfile` (`lint-reader-modules`, `ci`),
  `.github/workflows/ci.yml`, `tests/massertions.nim` and
  `tests/serde/captured/mloader.nim` (re-export `mdecode`; add
  `loadCapturedText(name): string`)

**Interfaces:**
- Consumes: Tasks 1, 2, 3, 6, 7.
- Produces, in `read_core.nim` (`{.push raises: [].}`; every reader
  proc carries `raises: [IOError, JmapReadError]`):

  ```nim
  type
    JmapReader* = object # the library's JsonLexer, the limits, the budget, the path buffer
    JmapReadError* = object of SerializationError
      violation*: SerdeViolation
      offset*: int
    ReadContext* = object
      limits*: Limits
      budget*: int ## octets this call may still charge; zero is legal
      baseOffset*: int ## added to offsets when the input is a slice
    Decoded*[T] = object
      value*: T
      charged*: int ## charged and still held when the decode ended
      peakCharged*: int
  serializationFormat JmapJson
  JmapJson.setReader JmapReader
  proc init*(T: type JmapReader, stream: InputStream, ctx: ReadContext): T

  # failing: each builds the violation at the current path and raises
  proc failWrongKind*(r: var JmapReader, expected: JsonKind) {.noreturn.}
  proc failMissing*(r: var JmapReader, member: string) {.noreturn.}
  proc failInner*(r: var JmapReader, e: ValidationError) {.noreturn.}
  proc failWith*(r: var JmapReader, v: SerdeViolation) {.noreturn.} # path is overwritten
  # budget
  proc charge*(r: var JmapReader, octets: int)
  proc refund*(r: var JmapReader, octets: int)
  # the path: pushed before `body`, popped after
  template withMember*(r: var JmapReader, name: string, body: untyped)
  template withIndex*(r: var JmapReader, index: int, body: untyped)
  # looking and walking
  proc kind*(r: var JmapReader): JsonKind
  proc countAhead*(r: var JmapReader): int ## items of the container at the cursor, by the scanner
  template forMembers*(r: var JmapReader, key: untyped, body: untyped)
    ## `key` is a string valid until the next member; `body` must read or skip the value
  template forElements*(r: var JmapReader, index: untyped, body: untyped)
  proc skipValue*(r: var JmapReader)
  # reading
  proc readValue*(r: var JmapReader, v: var string)
  proc readValue*(r: var JmapReader, v: var bool)
  proc readValue*(r: var JmapReader, v: var int64)
  proc readValue*(r: var JmapReader, v: var Span)
  proc readValue*(r: var JmapReader, v: var RawJson)
  proc readValue*[T](r: var JmapReader, v: var seq[T])
  proc readValue*[T](r: var JmapReader, v: var Opt[T])
  proc readValue*[K, V](r: var JmapReader, v: var WireMap[K, V])
  proc readValue*[T](r: var JmapReader, v: var WireSet[T])
  proc readValue*[T](r: var JmapReader, v: var Decoded[T])
  proc readRecord*[T: object](r: var JmapReader, v: var T)
    ## for a plain record whose member names are its wire names
  # what an optional expects; one overload per readable type
  template expectedKind*(T: type string): JsonKind
  ```

  A map key is read by `proc readKey*(r: var JmapReader, raw: string,
  v: var K)`, resolved for `K`; `read_core` supplies it for `string`.
  `readValue` for `Opt[T]` reads none when the next value is `null` or
  its kind is not `expectedKind(T)`, and skips it.
- Produces, in `decode.nim` (`{.push raises: [], noSideEffect.}`):

  ```nim
  func decodeBody*[T](body: openArray[char], limits: Limits): Result[Decoded[T], DecodeError]
  func decodeSlice*[T](body: openArray[char], span: Span, limits: Limits): Result[Decoded[T], DecodeError]
  func decodeSliceWithin*[T](body: openArray[char], span: Span, limits: Limits, budget: int): Result[Decoded[T], DecodeError]
    ## as decodeSlice, with `budget` octets in place of maxMemoryBytes
  ```

  `decode.nim` imports `read_core` and re-exports it. A byte-order mark
  before the value is stripped by the door. After the value the door
  requires the end of input.
- Produces, in `tests/mdecode.nim`:

  ```nim
  proc fromWire*[T](_: typedesc[T], node: JsonNode, path = emptyJsonPath()): Result[T, SerdeViolation]
    ## renders the literal, decodes it under defaultLimits(), prefixes `path`
  proc fromWireText*[T](_: typedesc[T], text: string, limits = defaultLimits()): Result[T, DecodeError]
  ```

- Produces: `just lint-reader-modules` (H23), which fails when
  - a module named `read_*.nim` under `src/` is imported by a module
    that is neither `read_*.nim` nor one of the three doors;
  - `cast(noSideEffect` or a `{.noSideEffect.}:` block appears anywhere
    under `src/`;
  - a reader module, a door or `scan.nim` contains `cast(` or imports
    `std/json`;
  - a reader module does not start with `{.push raises: [].}`, or a
    door with `{.push raises: [], noSideEffect.}`;
  - `parseJson` appears under `src/` outside the files listed in the
    lint as not yet cut over (`transport/classify.nim` until Task 17;
    the list must be empty by Task 18).

- [ ] **Step 1: Write the failing tests.** Test records are declared
  in the test files, with their readers; tests are not under the lint.

  `tread_entry.nim` (Review Focus 1):

  ```nim
  block emptyAndBlankBodies:
    for body in ["", "   \n", "\xEF\xBB\xBF", "\xEF\xBB\xBF  "]:
      let r = seq[string].fromWireText(body)
      doAssert r.isErr and r.error().violation.kind == svkSyntax
  block bomIsStripped:
    doAssert seq[string].fromWireText("\xEF\xBB\xBF[\"a\"]").get() == @["a"]
  block trailingData:
    for body in ["[] x", "[][]", "1 2"]:
      doAssert seq[int64].fromWireText(body).error().violation.kind == svkTrailingData
  block trailingWhiteSpaceAndCommentAreFine:
    doAssert seq[int64].fromWireText("[1] \n // done\n").isOk
  block badSpans:
    let body = "[1,2]"
    for sp in [Span(a: 0, b: 0), Span(a: 3, b: 2), Span(a: -1, b: 2), Span(a: 0, b: 99)]:
      doAssert decodeSlice[seq[int64]](body, sp, defaultLimits()).isErr
  block sliceOffsetsAreInTheWholeBody:
    let body = """{"pad":"xxxxxxxx","v":[1,"no"]}"""
    let sp = valueSpan(body, body.find("[")).get()
    let e = decodeSlice[seq[int64]](body, sp, defaultLimits()).error()
    doAssert e.offset >= sp.a + 3 and $e.violation.path == "/1"
  ```

  `tread_grammar.nim`: every row of spec §5.3, each with its twin.
  Decode target `Rec = object a: int64; s: Opt[string]`:

  | Body | Outcome |
  |---|---|
  | `{"a":1,}` ; `{"a":1/* c */}` ; `{"a":1}//c` ; `{"a":01}` ; `{"a":1,"s":"x<U+0001>y"}` | ok |
  | `[.5]` into `seq[RawJson]` | ok |
  | `{"a":1,"a":2}` | ok, `a == 2` |
  | `{"a":1,"zz":{"deep":[1,{"x":null}]}}` | ok (unknown member) |
  | `{"a":1,"s":5}` | ok, `s` is none |
  | `{"a":+1}` ; `{"a":NaN}` ; `{'a':1}` ; `{"a":1}}` | error |
  | `{"a":1,"s":"<0xFF>"}` | error, `svkInvalidUtf8`, path `/s` |
  | `{"a":1,"s":"\udc00"}` ; `{"a":1,"s":"\ud800A"}` | error, `svkInvalidUtf8` |
  | `{"a":1,"s":"😀"}` | ok, `s` is U+1F600 |
  | `{"a":1,"s":"<raw U+0000>"}` | error |
  | `{"a":1,"s":"\u0000"}` | ok, `s.len == 1` |

  `tread_numbers.nim`, target `seq[int64]`: `[1e2]` and `[1.0]` are
  `svkWrongKind` with `expectedKind == jkInteger` and
  `actualKind == jkNumber`; `[01]` is `@[1]`; `[-0]` is `@[0]`;
  `[9007199254740993]` is ok with that value; `[9223372036854775808]`
  and a 40-digit number are errors, not Defects.

  `tread_strings.nim`: a member name that is not valid UTF-8 is
  refused; a `RawJson` member holding `{"k":[1,2,],/*c*/"z":.5}` comes
  back octet for octet; a `RawJson` holding invalid UTF-8 is refused.

  `tread_optionals.nim`, for `Opt[string]`, `Opt[int64]`, `Opt[bool]`,
  `Opt[seq[string]]`, `Opt[Rec]` and `Opt[WireMap[string, string]]`:
  absent, `null` and each wrong kind read as none; a right kind that
  is wrong inside (`"l":[1]` for `Opt[seq[string]]`) is an error whose
  path names the element.

  `tread_unknown.nim`: an unknown member is skipped whatever it holds:
  nested 1,000 deep (above `maxDepth`); a 2,000,000-octet string
  (above a `maxStringBytes` of 1,000); an array of 5,000 elements
  (above a `maxListLength` of 10); invalid UTF-8; an ill-formed
  escape. Each decodes ok with the known members intact.

  `treject_reader_from_func.nim`: a `func` that calls
  `readValue(r, s)` directly. `treject_decode_without_door.nim`: a
  `func` that builds a `JmapReader` over a memory stream and reads,
  without `JmapJson.decode`. Both carry
  `errormsg: "side effects"` in their testament header.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/serde/tread_entry.nim`
  Expected: FAIL, `mdecode` does not exist.

- [ ] **Step 3: Implement `read_core.nim` and `decode.nim`.**
  - The flag set is the constant
    `{allowUnknownFields, trailingComma, allowComments, leadingFraction, rawControlChars, leadingZeros}`.
  - `skipValue` asks the scanner for the value's end and advances the
    lexer's stream to it (`faststreams`' `advance` and `pos`), then
    lets the lexer resynchronise. **If this cannot be made to work,
    stop and ask the owner:** the fallback is the library's skipper
    limited to `maxDepth`, under which unknown data nested deeper than
    `maxDepth` is refused where today it is accepted.
  - Integers are read from the lexer's token by the reader, not by the
    library's typed read.
  - Strings and lists are sized by the scanner, charged, then allocated
    once. A string is validated before it is kept.
  - The path is one buffer; a `JsonPath` is built only in the `fail*`
    procs.
  - The door catches `JmapReadError` and `SerializationError` and
    nothing wider, and binds with `let` before `ok`.

- [ ] **Step 4: See the grammar table fail against the library's
  defaults.** Locally replace the flag constant with the library's
  default set, run `tread_grammar.nim`, save the failure to
  `tmp/phase-2-evidence/08-grammar-default-flags.txt`, and revert.

- [ ] **Step 5: Write the lint and see it fail on a planted import.**
  Add `import ./read_core` to `serialisation/serde.nim` locally.

  Run: `just lint-reader-modules`
  Expected: FAIL naming `serde.nim`. Revert; expected PASS. Add the
  recipe to `ci` and to `ci.yml`.

- [ ] **Step 6: Early warning for the binary gates.** Locally add an
  import of `decode` and one `decodeBody[seq[string]]` call to
  `client.nim`.

  Run: `just build build-release && just lint-binary debug && just lint-binary release && just lint-banned-imports`
  Expected: PASS. Save the output to
  `tmp/phase-2-evidence/08-binary-gates.txt`, then revert. A banned
  symbol here is fixed in the dependency's fork (ask first) or avoided,
  never allow-listed.

- [ ] **Step 7: Run everything**

  Run: the eight new test files; `just test`; `just analyse`; `just lint-isolated lint-style`
  Expected: PASS.

- [ ] **Step 8: Commit** — `serialisation: add the typed reader, its door and lint H23`

---

### Task 9: Limits enforced, and the memory bound proved

Spec §5.5, §5.12, and the Limits, Memory bound and Depth rows of §7.2.

**Files:**
- Create: `tests/mmemshim.c`, `tests/mmemshim.nim`,
  `tests/memory/tmem_constants.nim`, `tests/memory/tmem_bound.nim`,
  `tests/memory/tmem_scanner.nim`, `tests/serde/tread_limits.nim`,
  `tests/serde/tread_depth.nim`
- Modify: `serialisation/read_core.nim` (whatever the gate finds)

**Interfaces:**
- Consumes: Task 8.
- Produces: `tests/mmemshim.nim`: `shimPeak(): int`, `shimLive(): int`,
  `shimMark()` over a counting allocator linked in front of libc by
  `--wrap` (the probe's method: read `tmp/spikes/p2-decode/memshim.c`
  and its control test, then write ours). The module is a compile
  error without `-d:useMalloc`. Every file under `tests/memory/`
  carries `matrix: "-d:useMalloc"` in its testament header.
- Produces: a helper in `tests/memory/`, used by later tasks:

  ```nim
  template assertBounded*(T: typedesc, body: string, limits: Limits)
    ## decodes `body` as T three times and asserts the three rows below
  ```

- [ ] **Step 1: Write the failing tests.**

  `tmem_constants.nim`: by the shim, `newSeqOfCap[byte](100)` requests
  exactly 108 octets and `newStringOfCap(100)` exactly 109. These are
  the two constants of Nim's the reader restates; the test fails
  closed when either changes.

  `tmem_bound.nim`, for each of: a list of 100,000 zeros as
  `seq[int64]`; a list of 100,000 `{}` as `seq[Empty]`; a list of
  20,000 two-entry objects as `seq[WireMap[string, string]]`; a list
  of 20,000 strings of mixed length with escapes as `seq[string]`:

  | Row | Assertion |
  |---|---|
  | Bound | peak requested (shim) ≤ `peakCharged` + 4,096 |
  | Refusal | with `maxMemoryBytes` at half of `peakCharged`, the decode is an error with `svkLimit`, `lkMemoryBytes`, and the shim's peak never passed that budget + 4,096 |
  | Exactness | with `maxMemoryBytes` equal to `peakCharged` the decode is ok; with one octet less it is the same `svkLimit` error |

  Plus: `wireMapOctets(string, string, n)` equals what the shim sees
  `wireMapFromOwned` request, for `n` in 0, 1, 2, 3, 64, 65, 1000.

  `tmem_scanner.nim`: `valueEnd`, `countItems` and `stringLen` over a
  1 MB fixture request nothing (the shim's call count does not move).

  `tread_limits.nim`, each at the limit (ok) and one over:

  | Limit | Input | One over, outside an entity |
  |---|---|---|
  | `maxStringBytes` = 8 | `["12345678"]` / nine octets | `svkLimit`, `lkStringBytes`, configured 8, path `/0` |
  | `maxListLength` = 3 | `[1,2,3]` / four | `svkLimit`, `lkListLength`, path `` |
  | `maxListLength` = 3 | an object with three members into a `WireMap` / four | the same |
  | `maxDepth` = 4 | four nested lists into `seq[seq[seq[seq[int64]]]]` / a value five deep into a recursive `Tree` | `svkLimit`, `lkDepth` |

  and `toJmapError` of each is `jeLimit`.

  A replaced duplicate is refunded: `Decoded.charged` after decoding
  `{"s":"<1,000 octets>","s":"b"}` equals `charged` after decoding
  `{"s":"b"}`.

  `tread_depth.nim`: with `maxDepth` = 880 (the ceiling), a `Tree`
  (`kids: seq[Tree]`) nested 880 deep decodes in a debug build with
  no stack overflow; 881 deep is `svkLimit`, `lkDepth`.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/memory/tmem_bound.nim`
  Expected: FAIL (no shim; then whichever rows the reader misses).

- [ ] **Step 3: See the bound fail against length charging.** Locally
  make `readValue` for `seq[T]` charge `len * sizeof(T)` after
  appending instead of capacity first. Run `tmem_bound.nim`, save the
  failure to `tmp/phase-2-evidence/09-length-charging.txt`, revert.

- [ ] **Step 4: Make every row pass.** Fix the reader, never the
  allowance and never the test.

- [ ] **Step 5: Run the suite**

  Run: `just test`; `just analyse`
  Expected: PASS, with `tests/memory/` among the categories run.

- [ ] **Step 6: Commit** — `serialisation: enforce the limits and prove the memory bound`

---

## The reader port recipe (Tasks 10 to 14)

Tasks 10 to 14 each move a group of types from the tree decoder to
readers. They share these steps; each task lists only its modules, its
types and what is particular to it. The tree decoder of a ported type
stays in `src/` until Task 18, because other tree decoders and dispatch
still call it.

- [ ] **R1: Move the group's tests onto the new path, and see them
  fail.** In every test file that decodes one of the task's types,
  replace `T.fromJson(node)` and `T.fromJson(node, path)` with
  `T.fromWire(…)`, and each named entry point (`emailFromJson(n)` and
  its like) with `T.fromWire(n)`. Find them with
  `grep -rlE '\b(T1|T2|…)\.fromJson\(' tests/`.

  Run: `just test-file <one of them>`
  Expected: FAIL to compile, no `readValue` for the type.

- [ ] **R2: Add the group to the differential test**
  `tests/serde/tdifferential.nim` (created in Task 10, deleted in
  Task 18): for every captured fixture and every `mfixtures` literal
  that decodes as one of the task's types, the tree decoder and
  `fromWire` give equal values, with raw text compared as parsed JSON.
  Where the two differ by design (an optional of the wrong kind), the
  test names the case and asserts the new outcome.

- [ ] **R3: Write the readers,** one
  `proc readValue*(r: var JmapReader, v: var T)` per type, and its
  `expectedKind`; a `readKey` for each type used as a map key. Rules:
  - Read the wire pieces, then call the type's existing smart
    constructor; a refusal goes to `failInner`.
  - Charge, before the call, a bound for anything the constructor
    allocates on its own (a lower-cased copy, a set of variables, the
    rejected value inside a `ValidationError`).
  - A required member that never appeared goes to `failMissing`.
  - A member the wire may omit reads as none, or as the default the
    type holds, when it is absent, `null` or of the wrong JSON kind.
    This covers `Opt[T]` members and members the tree decoder already
    defaults. A right kind that is wrong inside is a violation.
  - Whatever the tree decoder forgives today, the reader forgives: an
    unknown enum value in its catch-all arm, a server quirk named in a
    comment beside the decoder. Read the tree decoder for these before
    writing the reader.
  - Return through `v`. Decompose until nimalyzer passes.
  - Import the reader module from its door, and re-export it there.

- [ ] **R4: Make the group's tests pass,** changing a test only for
  one of these reasons, and noting each change:
  - a violation's kind or path differs: assert the new one;
  - a wrong-kind optional now reads as none: flip the assertion and add
    the test's file, name and old and new outcome to
    `tmp/phase-2-evidence/optional-flips.md` (Task 22 puts the list in
    the pull request);
  - a test parsed text with `parseJson` and then decoded: it calls
    `fromWireText`, and where it accepted either outcome ("parses or
    raises") it now asserts the one outcome spec §5.3 gives.

- [ ] **R5: Run the gates**

  Run: `just test`; `just test-file` on each skip-listed file the task touched; `just lint-reader-modules analyse lint-isolated`; the `nim check` loop of Task 4, Step 4
  Expected: PASS.

- [ ] **R6: Commit.**

---

### Task 10: Core readers: primitives, framework, field echo, errors

**Files:**
- Create: `serialisation/read_primitives.nim`, `read_framework.nim`,
  `read_field_echo.nim`, `read_errors.nim`, `read_envelope.nim`;
  `tests/serde/tdifferential.nim`, `tests/serde/tread_three_state.nim`,
  `tests/serde/tread_extras.nim`
- Modify: `serialisation/decode.nim` (import and re-export the five),
  `tests/mserde_fixtures.nim` (a reader for the `int` condition), the
  group's tests

**Types:** the identifier and scalar types of `serde_primitives`
(every distinct string and integer type, the dates, `MaxChanges`);
`AddedItem`, `Comparator`, `FilterOperator`, `Filter[C]` (its condition
read by `readValue` resolved for `C`); `FieldEcho[T]`, `NoCreate`;
`RequestError`, `MethodError`, `SetError` with their variant payloads;
`ResultReference` and `Referencable[T]` (today's `fromJsonField`).

**Interfaces:**
- Consumes: Task 8.
- Produces: `readValue` and `expectedKind` for each type above, visible
  to any module that imports `serialisation/decode`.
- Produces: `extras` as the server's own octets. For each unknown
  member, in wire order, the octets from the opening quote of its name
  to the end of its value; the pieces joined by `,` inside `{` and `}`;
  none when there is no unknown member.

- [ ] **Step 1: Write the tests particular to this task.**

  `tread_extras.nim`:

  ```nim
  block extrasAreTheServersOctets:
    let e = MethodError
      .fromWireText("""{"type":"serverFail", "x" : {"a":[1,2,]},/*c*/"n":07}""")
      .get()
    doAssert e.extras.get().text == """{"x" : {"a":[1,2,]},"n":07}"""
  block noUnknownMembersNoExtras:
    doAssert MethodError.fromWireText("""{"type":"serverFail"}""").get().extras.isNone
  block extrasAreCharged:
    let big = """{"type":"serverFail","x":"""" & 'a'.repeat(10_000) & """"}"""
    let lim = parseLimits(maxMemoryBytes = Opt.some(5_000)).get()
    let e = MethodError.fromWireText(big, lim).error()
    doAssert e.violation.kind == svkLimit and e.violation.limit == lkMemoryBytes
  ```

  `tread_three_state.nim`, for a record with one `FieldEcho[string]`
  member: absent, `null` and `"x"` give three different states; `5`
  (a wrong kind) gives the absent state.

- [ ] **Steps 2 to 7: the recipe, R1 to R6.** Commit as
  `serialisation: read the core types with the typed reader`.

---

### Task 11: Session readers

**Files:**
- Create: `serialisation/read_session.nim`,
  `tests/memory/tmem_entities.nim`
- Modify: `serialisation/decode.nim`, the session tests,
  `tests/serde/captured/` session replays (feed `loadCapturedText`)

**Types:** `CoreCapabilities`, `ServerCapability`,
`AccountCapabilityEntry`, `MailAccountCapabilities`,
`SubmissionAccountCapabilities`, `Account`, `UriTemplate`, `Session`.

**Interfaces:**
- Consumes: Tasks 8, 9, 10.
- Produces: `decodeBody[Session]`; `asRawData` holding the octets of
  the capability's value as sent.

- [ ] **Step 1: Write the tests particular to this task.**
  - `asRawData().get().text` for a vendor capability sent as
    `{ "limit" : 5, }` is exactly that text.
  - `tmem_entities.nim`: `assertBounded(Session, text, defaultLimits())`
    for each captured session of the three servers. This is the gate
    that catches a smart constructor whose allocation was not charged
    (`UriTemplate`'s variable set is one).
  - Every captured session decodes under `defaultLimits()`. **If one
    does not, stop and ask the owner.**

- [ ] **Steps 2 to 7: the recipe.** Commit as
  `serialisation: read the session with the typed reader`.

---

### Task 12: Mail readers: mailbox, thread, identity, vacation, addresses, headers, keywords, snippets

**Files:**
- Create: `mail/read_addresses.nim`, `read_headers.nim`,
  `read_keyword.nim`, `read_mailbox.nim`, `read_thread.nim`,
  `read_identity.nim`, `read_vacation.nim`, `read_snippet.nim`;
  `mail/decode_mail.nim`
- Modify: `tests/mdecode.nim` (import `mail/decode_mail` in place of
  `serialisation/decode`), the group's tests

**Types:** `EmailAddress`, `EmailAddressGroup`; `EmailHeader` and the
header value forms; `KeywordSet`; `Mailbox`, `PartialMailbox`,
`MailboxCreatedItem`, `MailboxRights`, `MailboxRole`, `MailboxIdSet`;
`Thread`, `PartialThread`; `Identity`, `PartialIdentity`,
`IdentityCreatedItem`; `VacationResponse`, `PartialVacationResponse`;
`SearchSnippet`.

**Interfaces:**
- Consumes: Tasks 8, 10.
- Produces: `mail/decode_mail.nim`, under the L2 header, holding no
  code yet: it imports `serialisation/decode` and the eight reader
  modules and re-exports them all. Task 15 puts
  `protocol/decode_methods` beneath it.

- [ ] **Step 1: Write the test particular to this task:** on
  `PartialMailbox` and `PartialIdentity`, every optional member given
  each wrong kind in turn reads as none, and the three-state members
  stay three states.

- [ ] **Steps 2 to 7: the recipe.** Commit as
  `mail: read mailboxes, threads, identities and vacation with the typed reader`.

---

### Task 13: Mail readers: body parts and emails

**Files:**
- Create: `mail/read_body.nim`, `mail/read_email.nim`,
  `tests/mbulk.nim`, `tests/stress/tbulk_decode.nim` (added to
  `tests/testament_skip.txt` as slow)
- Modify: `mail/decode_mail.nim`, `tests/memory/tmem_entities.nim`,
  the group's tests

**Types:** `EmailBodyPart`, `EmailBodyValue`; `Email`, `PartialEmail`,
`ParsedEmail`, `EmailCreatedItem`; `EmailComparator`.

**Interfaces:**
- Consumes: Tasks 8, 9, 10, 12.
- Produces: `tests/mbulk.nim`:
  `proc realisticEmailsJson*(count: int, seed = 1): string`, a JSON
  array of emails with addresses, keywords, mailbox ids, headers and a
  body structure (read the probe's generator in
  `tmp/spikes/p2-decode/t_perf.nim` for the shape, then write ours).

- [ ] **Step 1: Write the tests particular to this task.**
  - The body-part cap stays where it is: 128 nested parts decode, 129
    do not, and the 128 fit under `maxDepth` = 300.
  - `tmem_entities.nim`:
    `assertBounded(seq[Email], realisticEmailsJson(2_000), defaultLimits())`.
  - `tbulk_decode.nim`: `realisticEmailsJson(n)` with `n` chosen so the
    text is between 44 and 46 MB decodes as `seq[Email]` under
    `defaultLimits()`. **If it does not, stop and ask the owner;** do
    not change a default alone.

- [ ] **Steps 2 to 7: the recipe.** `serde/mail/tserde_email.nim`,
  `tserde_email_adversarial.nim` and `stress/tadversarial_mail_f.nim`
  are skip-listed and hold most of this group's flips: run each by
  `just test-file`. Commit as
  `mail: read emails and body parts with the typed reader`.

---

### Task 14: Mail readers: submission

**Files:**
- Create: `mail/read_submission_envelope.nim`,
  `mail/read_submission_status.nim`, `mail/read_email_submission.nim`
- Modify: `mail/decode_mail.nim`, the group's tests

**Types:** `Envelope`, `NonEmptyRcptList`, `ReversePath`,
`SubmissionAddress`, `SubmissionParams`; `DeliveryStatus`,
`DeliveryStatusMap`, `ParsedDeliveredState`, `ParsedDisplayedState`,
`UndoStatus`; `AnyEmailSubmission`, `PartialEmailSubmission`,
`EmailSubmissionCreatedItem`.

**Interfaces:**
- Consumes: Tasks 8, 10, 12, 13.

- [ ] **Step 1: Write the test particular to this task:** the three
  `UndoStatus` shapes of `AnyEmailSubmission` each decode to their own
  arm, and an unknown `undoStatus` value is the violation it is today.

- [ ] **Steps 2 to 7: the recipe.**
  `stress/tadversarial_mail_g.nim` and `property/tprop_mail_g.nim` are
  skip-listed: run each by `just test-file`. Commit as
  `mail: read submissions with the typed reader`.

---

### Task 15: Method results and per-entity failure

Spec §5.9, §7.6. Every reader the method results need now exists. This
task adds the results' own shapes, the pure code that decodes each
entity from its own slice, and the measurement that decides whether the
mechanism stays.

**Files:**
- Create: `protocol/read_methods.nim`, `protocol/decode_methods.nim`,
  `mail/read_mail_methods.nim`
- Modify: `protocol/methods.nim` and `mail/email.nim`,
  `mail/mail_methods.nim` (the `failures` field; the tree decoders set
  it empty), `mail/decode_mail.nim`, `one_shot.nim`
  (`readCreatedId`), `tests/mdecode.nim`, `tests/mtest_entity.nim`
  (a reader for `TestWidget`)
- Test: `tests/serde/tpartial_failure.nim`,
  `tests/memory/tmem_methods.nim`, a block in `tests/unit/tone_shot.nim`

**Interfaces:**
- Consumes: Tasks 6, 8 to 14.
- Produces: `failures*: seq[ItemFailure]` on `GetResponse[T]`,
  `SetResponse[T, U]`, `CopyResponse[T]`, `EmailImportResponse`,
  `EmailParseResponse`, `SearchSnippetGetResponse`.
- Produces, in `protocol/decode_methods.nim` (L3 header; imports and
  re-exports `serialisation/decode` and `read_methods`):

  ```nim
  func decodeMethod*[T](_: typedesc[GetResponse[T]], body: string, span: Span,
      limits: Limits): Result[GetResponse[T], DecodeError]
  func decodeMethod*[T, U](_: typedesc[SetResponse[T, U]], body: string, span: Span,
      limits: Limits): Result[SetResponse[T, U], DecodeError]
  func decodeMethod*[T](_: typedesc[CopyResponse[T]], body: string, span: Span,
      limits: Limits): Result[CopyResponse[T], DecodeError]
  func decodeMethod*[R](_: typedesc[R], body: string, span: Span,
      limits: Limits): Result[R, DecodeError]
    ## every other result: one reader over the slice

  type KeyedSpan* = object
    key*: string
    span*: Span
  func decodeEntityList*[T](body: string, spans: openArray[Span], at: JsonPath,
      limits: Limits, budget: var int, failures: var seq[ItemFailure]
  ): Result[seq[T], DecodeError]
  func decodeEntityMap*[T](body: string, entries: openArray[KeyedSpan], at: JsonPath,
      limits: Limits, budget: var int, failures: var seq[ItemFailure]
  ): Result[seq[(string, T)], DecodeError]
  ```

- Produces, in `mail/decode_mail.nim`: `decodeMethod` for
  `EmailImportResponse`, `EmailParseResponse` and
  `SearchSnippetGetResponse`, by the same two helpers; the module now
  imports and re-exports `protocol/decode_methods`.
- Produces: `fromWire` in `tests/mdecode.nim` decodes through
  `decodeMethod` over the whole text, so every result type takes the
  path dispatch will take.

**How it works.** A first read of the slice takes the result's plain
members and, for each entity container, only the spans of its elements
(`readValue` for `Span`). The helper then allocates the output once,
charged first, and decodes each span with `decodeSliceWithin` under
what is left of the budget.

| What the per-entity decode returns | Outcome |
|---|---|
| ok | the entity is added; its `charged` comes off the budget |
| `svkLimit` with `lkMemoryBytes` | the call fails with that error |
| any other error | an `ItemFailure`: position, the id from a second lenient read of that slice (a string `id` member wherever it sits; none if that read fails), and the violation with `at` and the position put before its path. Its octets are charged; if they do not fit, the call fails with `lkMemoryBytes` |

A body that ends inside an entity never reaches the helper: the first
read cannot delimit the entity and fails the call.

Calls this task makes where the spec is silent:
- `created[cid]` and a `list` element that are not objects are item
  failures. `updated[id]` that is `null` or not an object reads as
  none, the "confirmed, no echo" outcome, by the optional rule.
- A key of `created`, `updated` or `parsed` that its smart constructor
  refuses fails the call, as a bare id does.
- `created` is merged before `notCreated`, as today, so a key in both
  ends as the error. Within one map the last entry wins.
- `notCreated`, `notUpdated` and `notDestroyed` hold `SetError`s, not
  entity records: a malformed one fails the call.

- [ ] **Step 1: Write the failing tests.**

  `tpartial_failure.nim`. Bodies are built as text, three entities
  each, the fault in the second. Run every row twice: for the `list`
  of `GetResponse[Mailbox]` (position `ipIndex`, index 1, path
  starting `/list/1`) and for `created` of
  `SetResponse[MailboxCreatedItem, PartialMailbox]` (position `ipKey`,
  key `c2`, path starting `/created/c2`).

  | Fault in the second entity | Expected |
  |---|---|
  | `"name": 5` | one failure, `svkWrongKind`, path ends `/name`; entities 1 and 3 delivered and nothing else |
  | no `name` member | `svkMissingField` |
  | a raw `0xFF` in `name`; `"name":"\udc00"` | `svkInvalidUtf8` |
  | `name` longer than `maxStringBytes`; nesting deeper than `maxDepth`; a list longer than `maxListLength` | `svkLimit` with that limit, as an item failure; the call is ok |
  | `"totalEmails": -1` | `svkFieldParserFailed` |
  | `"name": @@@` | `svkSyntax`; entity 3 still delivered |
  | the body cut off inside entity 2 | the call fails; no result |
  | `maxMemoryBytes` too small for entity 2 | the call fails, `svkLimit`, `lkMemoryBytes` |

  Id recovery, on the `list`: with the fault in a member before `id`,
  and with it after `id`, the failure's `id` is `mb2`; with
  `"id": 5` it is none; with the entity `[1,2]` it is none.

  ```nim
  block bareIdListsFailTheCall:
    doAssert GetResponse[Mailbox].fromWireText(
      """{"accountId":"a","state":"s","list":[],"notFound":["x",5]}""").isErr
  block updatedWrongKindIsNoEcho:
    let r = SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(
      """{"accountId":"a","newState":"s","updated":{"m1":null,"m2":7}}""").get()
    doAssert r.updateResults.get(parseIdFromServer("m2").get()).get().get().isNone
    doAssert r.failures.len == 0
  block sameKeyTwiceLastWins: # Review Focus 3
    # created: {"c1": <mailbox A>, "c1": <mailbox B>}
    doAssert r.createResults.len == 1 # and it holds B
  block keyInCreatedAndNotCreated: # Review Focus 3
    # created: {"c1": <mailbox>}, notCreated: {"c1": {"type":"forbidden"}}
    doAssert r.createResults.len == 1 and r.createResults.get(c1).get().isErr
  block manyBadEntities: # Review Focus 4
    # a list of 100,000 `{"id":5}`
    doAssert okUnderDefaults.failures.len == 100_000 and okUnderDefaults.list.len == 0
    # the same body with maxMemoryBytes = 1_000_000
    doAssert small.error().violation.limit == lkMemoryBytes
  ```

  `tmem_methods.nim`: an Email/get body of 2,000 realistic emails with
  every tenth broken. For each `maxMemoryBytes` in a sweep of eight
  values from one sixteenth of the body's length to eight times it:
  the shim's peak is at most that budget + 4,096, whether the call
  passes or is refused.

  `tone_shot.nim`: a canned Email/set whose created echo is malformed
  makes `sendPlainText` fail with `jeProtocol` carrying that
  violation, not report a missing creation.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/serde/tpartial_failure.nim`
  Expected: FAIL to compile (`failures` undeclared).

- [ ] **Step 3: Implement.** Port the remaining result types by the
  recipe's R1 to R4: `ChangesResponse[T]`, `QueryResponse[T]`,
  `QueryChangesResponse[T]`, `MailboxChangesResponse` and the echo's
  `RawJson` through the catch-all; the six entity-bearing types
  through the helpers. `reconcileNotFound` keeps its rule.
  `protocol/tmethods.nim`, `tmail_builders.nim` (skip-listed) and
  `tmail_methods*.nim` move to `fromWire` here.

- [ ] **Step 4: See the table fail against one shared lexer.** Locally
  make `decodeEntityList` read its entities with one reader over the
  whole list. Run `tpartial_failure.nim`; the `@@@` row must fail.
  Save to `tmp/phase-2-evidence/15-shared-lexer.txt`, revert.

- [ ] **Step 5: Measure the cost** (spec §7.6). A throwaway program
  under `tmp/phase-2-evidence/bench/`, release build, on an Email/get
  body of 100,000 realistic emails, with limits raised to admit it.
  Median of five runs each of: (a) `parseJson` then
  `GetResponse[Email].fromJson`, today's path; (b)
  `decodeMethod(GetResponse[Email], …)`; (c) `decodeBody[seq[Email]]`
  over the bare list. Record the three times, (b)/(c), (b)/(a) and the
  peak heap of (a) and (b) in `tmp/phase-2-evidence/15-cost.md`.
  **If (b) is slower than (a), stop and ask the owner.**

- [ ] **Step 6: Run the gates**

  Run: `just test`; the skip-listed files touched; `just lint-reader-modules analyse`; `just freeze-api freeze-type-shapes`; the `nim check` loop
  Expected: PASS; the diff adds one `failures` field on each of the
  six types and nothing else.

- [ ] **Step 7: Commit** — `protocol: decode method results entity by entity`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`)

---

### Task 16: The envelope, deferred decoding, and the dispatch cut-over

Spec §5.8. From this task a response's arguments are never a tree: the
envelope keeps the body and one span per invocation, and
`dr.get(handle)` decodes the slice.

**Files:**
- Modify: `types/envelope.nim`, `serialisation/read_envelope.nim`,
  `serialisation/decode.nim`, `protocol/dispatch.nim`,
  `protocol/builder.nim`, `protocol/entity.nim`, `protocol.nim` (hub
  filter), `mail/mail_builders.nim`, `mail/mail_methods.nim`,
  `mail/submission_builders.nim`, `mail/combinators.nim`,
  `mail/mail_entities.nim`, `transport/classify.nim`
  (`parseJmapResponse`), `client.nim`, `tests/mdecode.nim`
- Test: `tests/protocol/tdeferred.nim`,
  `tests/memory/tmem_deferred.nim`; the tests under `tests/protocol/`,
  `tests/unit/` and `tests/serde/` that build a `Response`

**Interfaces:**
- Consumes: Tasks 6, 8, 10, 15.
- Produces, in `types/envelope.nim`:

  ```nim
  type ResponseInvocation* = object # sealed: the name as sent, the call id, the span of its arguments
  func rawName*(inv: ResponseInvocation): string
  func methodCallId*(inv: ResponseInvocation): MethodCallId
  # Response keeps its name; it now holds the body (moved in), a
  # seq[ResponseInvocation], Opt[WireMap[CreationId, Id]] and the session state.
  func argumentsText*(r: Response, index: int): string
    ## a copy of one invocation's arguments, for tests and debugging; filtered from the hub
  ```

  The request side keeps `Invocation` with `JsonNode` arguments. No
  offset is readable outside the leaf modules.
- Produces, in `serialisation/decode.nim`:

  ```nim
  func decodeResponse*(body: sink string, limits: Limits): Result[Response, DecodeError]
  ```

- Produces, in `protocol/dispatch.nim`:

  ```nim
  type SliceDecoder*[T] = proc(body: string, span: Span, limits: Limits): Result[T, DecodeError]
    {.noSideEffect, raises: [].}
  func initDispatchedResponse*(response: sink Response, builderId: BuilderId,
      limits: Limits): DispatchedResponse
  func createdIds*(dr: DispatchedResponse): Opt[WireMap[CreationId, Id]]
  ```

  `initResponseHandle` and `initNameBoundHandle` declare
  `mixin decodeMethod` and store a `SliceDecoder[T]` that calls
  `decodeMethod(T, body, span, limits)`. Both `get` overloads and
  `getBoth` keep their signatures. `ParseProc` is deleted.
  `SliceDecoder` is filtered from the hub.
- Produces: `registerExtractableEntity(T)` fails to compile unless
  `decodeMethod(GetResponse[T], "", Span(a: 0, b: 0), defaultLimits())`
  compiles at the registration site.
- Produces, in `tests/mdecode.nim`:

  ```nim
  proc dispatchedFrom*(node: JsonNode, builderId: BuilderId,
      limits = defaultLimits()): DispatchedResponse
  proc argumentsNode*(r: Response, index: int): JsonNode # parses argumentsText
  ```

**Behaviour.**
- The envelope reader checks each invocation is an array of exactly
  three (name string, arguments, call id string), that the arguments
  value starts as an object, and records its span by the scanner. It
  reads `sessionState` and `createdIds` (wrong kind: none; a value that
  is not a string: a violation).
- `get` finds the invocation by call id. A name of `"error"` decodes
  the slice as `MethodError`; a failure there is
  `protocolMalformedError`, as today. Otherwise the handle's decoder
  runs, and a `DecodeError` goes through `toJmapError(e, callId)`.
- `parseJmapResponse` decodes the body with `decodeResponse`. If that
  fails because `methodResponses` is missing, it tries the body as
  `RequestError` and, if that decodes, answers `jeRequest`, as today.
  A body that is not JSON is `jeProtocol` from here on.
- A builder site in `mail/` imports `mail/decode_mail`; one in
  `protocol/` imports `protocol/decode_methods`.

- [ ] **Step 1: Write the failing tests.**

  `tdeferred.nim`, each from body text through `decodeResponse`,
  `initDispatchedResponse` and a handle from a real builder:

  ```nim
  block spansSurviveSpacingAndBrackets:
    # {"methodResponses":[ [ "Mailbox/get" ,
    #   {"accountId":"a","state":"s","list":[{"id":"m]1\"","name":"x[{", …}],"notFound":[]}
    #   , "c0" ] ],"sessionState":"ss"}
    doAssert string(got.list[0].id) == "m]1\"" and got.list[0].name == "x[{"
  block argumentsAreNotDecodedUntilAsked:
    # the second invocation's arguments are {"accountId":5}
    doAssert decodeResponse(body, defaultLimits()).isOk
    doAssert dr.get(firstHandle).isOk
    let e = dr.get(secondHandle).error()
    doAssert e.kind == jeProtocol and e.protocol.decodeCallId == Opt.some(secondCallId)
    doAssert $e.protocol.violation.path == "/accountId"
  block getTwiceIsTheSame: # Review Focus 5
    doAssert dr.get(h).get().value == dr.get(h).get().value
  block errorInvocation:
    # ["error", {"type":"unknownMethod"}, "c0"]
    doAssert dr.get(h).get().kind == mokMethodError
  block envelopeShape:
    for bad in ["""{"methodResponses":[["a",{}]],"sessionState":"s"}""",
                """{"methodResponses":[["a","x","c"]],"sessionState":"s"}""",
                """{"methodResponses":[["a",{},5]],"sessionState":"s"}""",
                """{"sessionState":"s"}"""]:
      doAssert decodeResponse(bad, defaultLimits()).isErr
  block createdIdsOptionalRule:
    # "createdIds": [1,2]  → none;  "createdIds": {"k":5} → error at /createdIds/k
  block limitInsideAMethodResult:
    # maxListLength = 2 and an `ids` list of three in a /query result
    doAssert dr.get(queryHandle).error().kind == jeLimit
  block notJsonIsProtocol:
    # a canned transport answering 200 application/json with "<html>"
    doAssert client.send(req).error().kind == jeProtocol
  block problemDetailsOn200:
    # {"type":"urn:ietf:params:jmap:error:limit","limit":"maxSizeRequest"}
    doAssert client.send(req).error().kind == jeRequest
  ```

  `tmem_deferred.nim`: `decodeResponse` over a body with one
  invocation whose arguments are 1 KB, and one whose arguments are
  1 MB, requests the same number of octets by the shim, apart from the
  body itself.

- [ ] **Step 2: Run them and see them fail**

  Run: `just test-file tests/protocol/tdeferred.nim`
  Expected: FAIL to compile (`decodeResponse` undeclared).

- [ ] **Step 3: Implement** the types, the envelope reader, the door,
  dispatch, the builder sites and the send path.

- [ ] **Step 4: Port the tests that build a `Response`.**
  `Response.fromJson(node)` followed by `initDispatchedResponse`
  becomes `dispatchedFrom(node, id)`; a test that read
  `methodResponses[i].arguments` as a tree reads `argumentsNode`.
  Tests of the request side are untouched.

- [ ] **Step 5: Run the gates**

  Run: `just test`; `just test-file` on `tests/unit/tclient.nim`, `tests/protocol/tmail_builders.nim` and the other skip-listed files touched; `just build build-release && just lint-binary debug && just lint-binary release && just lint-banned-imports`; `just test-c debug && just test-c release`; `just freeze-api freeze-type-shapes freeze-error-messages`; the `nim check` loop
  Expected: PASS. The library now links the new packages: the binary
  gates must pass with no list changed. The API diff drops `ParseProc`
  and retypes `createdIds`.

- [ ] **Step 6: Commit** — `protocol: decode method results lazily from the body`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`, `[ERR-MSG-CHANGE]`)

---

### Task 17: Session and problem details through the door

Spec §5.3 ("A body that is not JSON at all"), §5.5 ("Scope"). After
this task `parseJson` is gone from the transport classifier.

**Files:**
- Modify: `transport/classify.nim`, `client.nim`,
  `tests/lint/h23_reader_modules.nim` (empty the not-yet-cut-over
  list)
- Test: `tests/unit/tclassify_decode.nim`; `ctests/t04_accounts.c`,
  `ctests/t14_request_error.c` and any other canned test the change
  of status touches

**Interfaces:**
- Consumes: Tasks 6, 10, 11, 16.
- Produces: `classify.nim` with no import of `std/json` and neither of
  its two `cast(raises: …)` blocks. Its session entry point checks
  status, content type and the size cap and hands back the body; the
  client decodes it with `decodeBody[Session]`. Problem details on a
  4xx or 5xx are decoded with `decodeBody[RequestError]`.

- [ ] **Step 1: Write the failing test** `tclassify_decode.nim`

  | Canned answer | Expected |
  |---|---|
  | session, 200, `application/json`, body `<html>` | `jeProtocol`, `svkSyntax` |
  | session, 200, a valid session with one account whose `name` is invalid UTF-8 | `jeProtocol`, `svkInvalidUtf8` |
  | session, 200, a valid session, `maxMemoryBytes` = 100 | `jeLimit`, `lkMemoryBytes` |
  | API, 400, `application/problem+json`, a valid problem body | `jeRequest` |
  | API, 400, `application/problem+json`, body `<html>` | `jeTransport` with the HTTP status, as today |
  | API, 500, `text/html` | `jeTransport` with the HTTP status, as today |

- [ ] **Step 2: Run it and see it fail**

  Run: `just test-file tests/unit/tclassify_decode.nim`
  Expected: FAIL on the first row (today a transport error).

- [ ] **Step 3: Implement.** Empty the lint's list.

- [ ] **Step 4: Update the C tests** whose canned non-JSON body now
  answers `JMAP_E_PROTOCOL`. Change only assertions on that one case.

- [ ] **Step 5: Run the gates**

  Run: `just test`; `just test-file tests/unit/tclient.nim`; `just lint-reader-modules`; `just build && just test-c debug && just test-c release`; `just freeze-error-messages`
  Expected: PASS; `grep -rn parseJson src/` finds only comments, and
  Task 18 removes those.

- [ ] **Step 6: Commit** — `client: decode the session and problem details with the typed reader`
  (`[ERR-MSG-CHANGE]`)

---

### Task 18: Delete the tree decoders

Nothing under `src/` calls them now. Spec G2, §6.

**Files:**
- Delete from `src/`: every `fromJson`, `fromJsonImpl`, `fromJsonField`
  and `*FromJson` function; the tree-reading helpers of
  `serialisation/serde_helpers.nim` (`expectKind`, `fieldOfKind` and
  the `fieldJ*` family, `optField`, `optJsonField`, `expectLen`,
  `collectExtras`, `parseIdArray*`, `parseOptIdArray`,
  `collapseNullToEmptySeq`, `parseKeyedTable`); `svkNilNode` and
  `svkDepthExceeded`; the interim conversions of Tasks 4 and 5
- Create: `tests/mwire_sent.nim` (the tree decoders of `Request` and
  the request-side `Invocation`, moved, for the tests that inspect a
  built request)
- Delete: `tests/serde/tdifferential.nim`
- Modify: `protocol.nim`, `mail.nim` (the `except fromJson` filters),
  `tests/lint/h23_reader_modules.nim`,
  `tests/compile/tcompile_a1c_serialisation_hub_surface.nim`,
  `tests/compile/tcompile_a1d_mail_hub_surface.nim`, every `src/`
  comment that names a deleted function

**Interfaces:**
- Produces: `std/json` is imported under `src/` only where a request
  is built. H23 additionally fails when `parseJson` or a function named
  `fromJson` appears anywhere under `src/`.
- Produces: the two hub-surface compile tests assert that `readValue`,
  `JmapReader`, `decodeBody`, `decodeSlice`, `decodeMethod`,
  `decodeResponse` and `SliceDecoder` are not reachable through
  `import jmap_client`.

- [ ] **Step 1: Tighten the lint and the two compile tests, and see
  them fail**

  Run: `just lint-reader-modules`
  Expected: FAIL, listing the `fromJson` functions still under `src/`.

- [ ] **Step 2: Delete.** Follow the compiler: an unused import or a
  dead helper left behind is an error under the battery. Any test
  still calling a tree decoder of a received type was missed by its
  port task; port it now by the recipe's R4.

- [ ] **Step 3: Regenerate all five snapshots and read each diff**

  Run: `just freeze-module-paths freeze-error-messages freeze-api freeze-type-shapes snapshot-c-header`
  Expected: the seven public `fromJson` rows and the two violation
  kinds go; the C header snapshot is unchanged since Task 6.

- [ ] **Step 4: Run the full gate**

  Run: `just ci`; the `nim check` loop; `just test-file` on every skip-listed file outside `tests/integration/live/`
  Expected: green. `grep -rn 'parseJson' src/` prints nothing.

- [ ] **Step 5: Commit** — `serialisation: delete the tree decoders`
  (`[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`, `[ERR-MSG-CHANGE]`,
  `[MODULE-PATH-CHANGE]`)

---

### Task 19: The C layer and the examples lose nothing silently

Spec §6 (last paragraph), §8. The old L5 has no way to hand a C caller
an item failure, so a result that carries one fails the call.

**Files:**
- Modify: `src/jmap_client.nim`, `include/jmap_client.h` (prose only),
  `examples/jmap-cli/commands/*.nim`
- Test: `ctests/t15_item_failure.c`

**Interfaces:**
- Consumes: Task 15.
- Produces: every export that turns a `GetResponse`, a `SetResponse`
  or an `EmailSync` into a C result (`jmap_get_mailboxes`,
  `jmap_get_emails`, `jmap_sync_emails`, `jmap_query_emails`, the four
  email write calls, `jmap_get_vacation`, `jmap_send` and their
  siblings) returns `JMAP_E_PROTOCOL` when any `failures` list in it is
  non-empty. `jmap_errmsg` then reads
  `<n> item(s) could not be decoded; first at <path>: <message>`.
  One helper does this for all of them.
- Produces: each `jmap-cli` command that prints entities prints, to
  standard error, one line per item failure (its position, its id when
  known, its path and message) and exits non-zero after printing the
  entities that did decode.

- [ ] **Step 1: Write the failing test** `ctests/t15_item_failure.c`,
  on the canned transport of `ctests/canned.h`: an Email/get answer of
  three emails whose second has `"id": 5`.

  ```c
  assert(jmap_get_emails(c, acct, ids, 3, &out) == JMAP_E_PROTOCOL);
  assert(strstr(jmap_errmsg(c), "1 item(s) could not be decoded") != NULL);
  assert(strstr(jmap_errmsg(c), "/list/1") != NULL);
  ```

  and the same answer with all three sound returns `JMAP_OK` with
  three emails. Adjust the call to the header's signature.

- [ ] **Step 2: Run it and see it fail**

  Run: `just build && just test-c`
  Expected: FAIL: today's build returns `JMAP_OK` with two emails.

- [ ] **Step 3: Implement** the helper and call it in each export;
  state the rule in the header's prose beside `JMAP_E_PROTOCOL`.
  Update the CLI commands.

- [ ] **Step 4: Run the gates**

  Run: `just lint-c-header lint-c-header-snapshot lint-c-header-types`; `just test-c debug && just test-c release`; `just test-c-hooks debug`; `just build-c-bench`; `just test`
  Expected: PASS. If the header's prose changed the snapshot,
  regenerate it and tag the commit.

- [ ] **Step 5: Commit** — `cabi: fail a call whose result holds item failures`

---

### Task 20: No leak on malformed input, and the fuzz targets

Spec §7.2 ("No leak"), §7.3.

**Files:**
- Create: `tests/memory/tmem_no_leak.nim` (skip-listed as slow),
  `fuzz/targets.nim`, `fuzz/harness.c`, `scripts/build_fuzz.sh`
- Modify: `justfile` (`fuzz-build`, `fuzz-ci`, `fuzz`; `fuzz/harness.c`
  in `c_sources`; `ci`), `.github/workflows/ci.yml` (an apt step for
  `clang-19 libclang-rt-19-dev llvm-19`, then `just fuzz-ci`),
  `REUSE.toml` or inline headers for `fuzz/`, `.gitignore`
  (`tmp/fuzz/` if `tmp/` is not already ignored whole),
  `docs/TODO/` (the leak-detection item, if needed)

**Interfaces:**
- Consumes: Tasks 15 to 18.
- Produces: `fuzz/targets.nim`, one
  `proc fuzz_<name>(data: ptr UncheckedArray[byte], len: csize_t): cint {.exportc, cdecl, raises: [].}`
  per target, each decoding under `defaultLimits()` and returning 0.
  `fuzz/harness.c` is one `LLVMFuzzerTestOneInput` that calls the
  function named by `-DFUZZ_ENTRY=fuzz_<name>`.
  `scripts/build_fuzz.sh` builds the static library once by doc 19
  S6's recipe (clang 19, `-fsanitize=fuzzer-no-link,address,undefined`
  on the Nim objects, the fatal hooks ending in `abort()`), then links
  one small binary per target into `tmp/fuzz/bin/`.
- Produces: `just fuzz-build`; `just fuzz-ci`; `just fuzz <name> <seconds>`.

  | Target | Decodes |
  |---|---|
  | `session` | `decodeBody[Session]` |
  | `envelope` | `decodeResponse`, then every invocation's arguments as `RawJson` |
  | `problem` | `decodeBody[RequestError]` |
  | `method_error` | `decodeBody[MethodError]` |
  | `get_email`, `get_partial_email`, `get_mailbox`, `get_thread`, `get_identity`, `get_submission`, `get_vacation` | `decodeMethod(GetResponse[…])` |
  | `set_email`, `set_mailbox`, `set_identity`, `set_submission`, `set_vacation` | `decodeMethod` of each entity's set response type |
  | `copy_email`, `import_email`, `parse_email`, `snippets` | their four result types |
  | `changes`, `mailbox_changes`, `query`, `query_changes` | `ChangesResponse[Email]`, `MailboxChangesResponse`, `QueryResponse[Email]`, `QueryChangesResponse[Email]` |
  | `scanner` | when the library's skipper accepts the input as one value, `valueEnd` must return the same end; otherwise it must only return |
  | `planted` | a function in `fuzz/targets.nim` that indexes out of bounds on the four octets `JMAP` (the control) |

- [ ] **Step 1: Write the no-leak test.** For three small bodies
  (under 2 KB each: a session, an Email/get of two emails, a
  Mailbox/set with created and notCreated): every prefix of the body;
  and the body with each octet replaced in turn by each of `"`, `\`,
  `{`, `}`, `[`, `]`, `,`, `:`, `/`, `0x00`, `0x80`, `0xFF`. After each
  decode `shimLive()` is back at its mark. The process ending normally
  shows no Defect.

  Run: `just test-file tests/memory/tmem_no_leak.nim`
  Expected: PASS on a correct reader. To see it fail, locally make one
  reader return through `result` in a proc that then raises; save to
  `tmp/phase-2-evidence/20-leak-control.txt`; revert.

- [ ] **Step 2: Build the targets and see the control crash**

  Run: `just fuzz-build && tmp/fuzz/bin/fuzz_planted -seed=1 -max_total_time=10 -artifact_prefix=tmp/fuzz/`
  Expected: non-zero exit, `ERROR: libFuzzer: deadly signal`, and an
  `abort` frame in the stack. `fuzz-ci` runs this control first and
  fails if it does **not** crash.

- [ ] **Step 3: Write `fuzz-ci`.** For each target except `planted`:
  copy the seeds from `tests/testdata/captured/` into
  `tmp/fuzz/corpus/<name>/`, then run the target once over that
  corpus with
  `-seed=1 -runs=20000 -max_total_time=8 -rss_limit_mb=4096 -artifact_prefix=tmp/fuzz/`,
  the whole invocation under `timeout --signal=KILL 10`. libFuzzer
  replays the seeds first. The recipe fails on any non-zero exit, on a
  missing binary, and on a kill by the timeout. If the seeds and
  20,000 runs do not fit for some target on the CI runner, lower that
  target's count in the recipe; never raise the 10 s cap.

- [ ] **Step 4: Try leak detection.** Run every target once with
  `-detect_leaks=1`.
  - All clean: `fuzz-ci` keeps leak detection on.
  - Any leak that sits in the Nim runtime (#26094, #25919) and not in
    our readers: `fuzz-ci` runs with `-detect_leaks=0` and
    `ASAN_OPTIONS=detect_leaks=0`, as doc 19 D-03 ruled, and
    `docs/TODO/` gains the item "restore fuzz leak detection on a Nim
    with both fixes". A leak in our own code is a bug: fix it.

- [ ] **Step 5: Wire it.** `fuzz-ci` goes into `ci` after `test`; the
  apt step and `just fuzz-ci` go into `ci.yml`. If `clang-19` is not
  in the runner's apt archive, stop and ask the owner.

- [ ] **Step 6: Run the full gate**

  Run: `just ci`
  Expected: green, with every target reporting its run count.

- [ ] **Step 7: Commit** — `fuzz: add decode fuzz targets and the short CI run`

---

### Task 21: Documents

Spec §9. No code.

**Files:**
- Create: `docs/design/20-Phase-2-Probe-Results.md`,
  `docs/TODO/upstream-reports.md`
- Modify: `docs/design/18-C-ABI-Uplift-Design.md`,
  `docs/design/02-layer-2-design.md`, `AGENTS.md`,
  `CLAUDE.md`, `.claude/rules/nim-conventions.md`,
  `.claude/rules/nim-functional-core.md`,
  `.claude/skills/nim-json-serde/` (the skill's files),
  `examples/jmap-cli/README.md`

- [ ] **Step 1: Doc 20.** Copy `tmp/spikes/p2-decode/RESULTS.md` in as
  the probe's report, with a header saying when and where it was
  measured. Append three sections measured during the build: the
  reader-scope finding, the cost figures of
  `tmp/phase-2-evidence/15-cost.md`, and whether the scanner-driven
  skip of Task 8 worked.

- [ ] **Step 2: Doc 18,** each amendment of spec §9: §5
  (dependencies; the purity exception narrowed to the readers of one
  format, reached through three doors); §6.5 (the grammar, our UTF-8
  validator, trailing data, integers, raw text, how a bad entity is
  skipped); §6.6 (the budget, our containers, the stack rule); §8
  item 3 (the flag set, the corrected heap figures, the library
  defects); §10 (phase 2's API changes, `jeLimit`, `JMAP_E_LIMIT`, the
  CI fuzz run); §14 and §15 (item failures and default limits settled;
  a fork branch may carry several commits).

- [ ] **Step 3: Doc 02.** A dated note at its head: the decode half is
  superseded by phase 2; see doc 18 §6.5 and doc 20.

- [ ] **Step 4: `CLAUDE.md`.** "Dependencies" (finish what Task 1
  began); the reader-module exception to the `func`-only rule, the
  three doors and H23; the serde conventions (encoders are `toJson`
  over `std/json`; decoders are `readValue` in `read_*` modules);
  `JMAP_E_LIMIT` in "C ABI"; the new recipes (`lint-reader-modules`,
  `lint-one-results`, `fuzz-build`, `fuzz-ci`, `fuzz`) in "Commands"
  and in the `ci` line; `tests/memory/` and `fuzz/` in "Important
  Directories"; no mention of `vendor/`. Keep `AGENTS.md` identical
  where it mirrors `CLAUDE.md`.

- [ ] **Step 5: The rules and the skill.** Replace their `fromJson`
  patterns with the reader's: a `readValue` overload, `forMembers`,
  the optional rule, charging before allocating, returning through
  `var`.

- [ ] **Step 6: `docs/TODO/upstream-reports.md`.** What the owner may
  report upstream, each with its probe row: the exponent read as an
  integer; no end-of-input check; the surrogate handling; the two
  flags; the ten `Uninit` sites; the `NULL + 0` in faststreams.

- [ ] **Step 7: Check and commit**

  Run: `just reuse`; `just ci`
  Expected: green.
  Commit — `docs: record phase 2's decoder, probe results and amendments`

---

### Task 22: Full gate, evidence, hand-over

- [ ] **Step 1: Run the whole gate from a clean tree**

  Run: `just clean && just ci`
  Expected: green.

- [ ] **Step 2: Check the exit criteria of spec §11.**

  Run: `grep -rn parseJson src/ ; test ! -e vendor ; git ls-files --error-unmatch nimble.lock ; NIMBLE_DIR="$(mktemp -d)" nimble install -d --accept`
  Expected: the grep prints nothing; the other three succeed.

- [ ] **Step 3: Run the slow files once more,** each by
  `just test-file`: every skip-listed file outside
  `tests/integration/live/`, `tests/stress/tbulk_decode.nim` and
  `tests/memory/tmem_no_leak.nim`.

- [ ] **Step 4: Ask the owner to run** `just test-full` and, with the
  servers up, `just test-integration`. They are the owner's to run.
  Fix what they find, and re-run Step 1.

- [ ] **Step 5: Write the pull request text** to
  `tmp/phase-2-evidence/PR.md`:
  - the five tags, each with the commits that carry it;
  - the list of flipped optional tests
    (`tmp/phase-2-evidence/optional-flips.md`);
  - the measured cost against today's path;
  - each seen-to-fail result, one line each, from the evidence files;
  - the four calls that depart from the spec's wording or fill its
    silence, and the calls Task 15 made where it was silent;
  - the known gaps of spec §8, and whether the fuzz gate is crash-only.

- [ ] **Step 6: Report to the owner** and wait. Do not push and do not
  open the pull request until asked.
