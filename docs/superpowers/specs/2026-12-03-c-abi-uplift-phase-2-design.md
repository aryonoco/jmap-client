# C ABI uplift, phase 2: typed decoding — design

Date: 2026-12-03. Status: approved by the owner on 2026-12-03, then
amended while planning in four places, each marked "(plan)".

Umbrella: [`docs/design/18-C-ABI-Uplift-Design.md`](../../design/18-C-ABI-Uplift-Design.md)
(doc 18). Measured groundwork:
[`docs/design/19-Phase-0-Spike-Results.md`](../../design/19-Phase-0-Spike-Results.md)
(doc 19), sections S6 and S7, and the phase 2 decode probe of
2026-12-03 (`tmp/spikes/p2-decode/RESULTS.md`, git-ignored; phase 2
commits it as doc 20, §9). Where this document and doc 18 disagree, §9
lists the amendment to doc 18 that phase 2 carries.

## 1. Intent

Replace the way the library reads what servers send. Today every
response body becomes a `std/json` tree, and typed values are picked
out of the tree. After phase 2 a body is decoded straight into typed
values by a reader of our own, built on the lexer of the forked
`nim-json-serialization`.

The point is that a server, however hostile or however sloppy, can do
less damage and is forgiven more:

- it cannot make one decode use more memory than its budget;
- one malformed entity costs that entity, not the list it sits in;
- no string that is not valid UTF-8 reaches the application;
- everything a server sends today that the library accepts, it still
  accepts.

The project's rule holds throughout: **lenient in what is received,
precise in what is sent**. Phase 2 changes the receive side only.

Phase 2 closes part of findings F6 and F7 of doc 18 §3 and carries out
decisions D37 and D38. The sans-I/O core, the driver and the new C
surface are phases 3 and 4.

## 2. Goals, non-goals, anti-goals

### 2.1 Goals

- **G1.** The dependency set of doc 18 §5 is pinned by URL and commit,
  locked in a committed `nimble.lock`, and `vendor/` is gone.
- **G2.** No `std/json` tree exists on the receive path. `parseJson`
  appears nowhere under `src/`.
- **G3.** Every string the decoder keeps is valid UTF-8 by RFC 3629.
- **G4.** Each decode call has a memory budget that is a true upper
  bound on what the library requests from the allocator (§5.5).
- **G5.** One bad entity record is reported as an item failure, and
  every other entity is delivered (§5.9).
- **G6.** A method's arguments are decoded only when its typed result
  is asked for, from a slice of the body, without a copy (§5.8).
- **G7.** The parser accepts every input today's parser accepts (§5.3).
- **G8.** Decode fuzz targets exist, run briefly in `just ci` and in
  CI, and have a local recipe for long runs (§7.3).
- **G9.** Each of the above is held by a test or gate in `just ci` and
  in `.github/workflows/ci.yml`.

### 2.2 Non-goals

- The encode half. Requests are still built as `std/json` trees; doc 18
  §6.1 allows it and they are small and bounded.
- The transport. `std/httpclient`, `Transport` and `JmapClient` stay
  until phase 3. A body still arrives as one whole string.
- The sans-I/O core, sessions as doc 18 §6.3 defines them, and budgets
  defaulted from the session's caps. In phase 2 the limits are one
  value set on the client (§5.5).
- Any new C function. The C surface gains one status value (§5.11) and
  nothing else. C callers cannot read item failures until phase 4
  (§8).
- Upstream pull requests or issues on third-party repositories. The
  library defects the probe found are recorded for the owner (§9).
- Push, Blob and autodiscovery decoding (phase 5).

### 2.3 Anti-goals: phase 2 fails if any of these is true

- A server can make a decode call request more memory than its budget
  plus the fixed allowance of §5.5.
- A server that works with the library today has a response refused
  for its JSON syntax.
- An entity that fails to decode is dropped without a record.
- A string that is not valid UTF-8 is returned to the application.
- A compiler or analyser setting is loosened, or phase 2 adds a cast of
  `noSideEffect` or of `raises` anywhere under `src/`. The reader
  modules, the entry module and the scanner contain none at all.
- A `std/json` value is reachable from anything the decoder returns.

## 3. Constraints

- **Battery.** Nim 2.2.14 under the repository's `config.nims`; never
  loosened. A dependency that trips it is fixed in its fork.
- **Purity.** L1–L3 stay `func` under `{.push raises: [],
  noSideEffect.}`. The one exception is doc 19 ruling D-04: the
  reader's procs cannot be `func`, because faststreams' stream procs
  are not `noSideEffect`. They are `proc` under `{.push raises: [].}`,
  in dedicated reader modules, reached only through one pure entry
  module. That entry compiles as a `func` only because
  nim-serialization's `decode` wraps the read in its own
  `{.noSideEffect.}:` block (probe Q1: two controls show that a reader
  called any other way from a `func` does not compile).
- **Leak rule.** Nim 2.2.14 leaks a raising call's `result` (Nim #26094
  and #25919; doc 19 S6). Two rules follow. A reader proc returns its
  value through a `var` parameter, never through `result`. The entry
  binds the decoded value with `let` before `ok(…)`.
- **nimalyzer.** Never relaxed; readers are decomposed to comply.
- **Snapshot locks.** Regenerated, never hand-edited, with their tags
  (§6).
- **Forks.** Creating a fork under the owner's GitHub account and
  pushing to it are outward-facing: the plan asks the owner before
  each. No pull request or issue is opened upstream.
- **Evidence.** Every fact marked *measured* below is from the probe
  (Linux aarch64 only). The probe is throwaway code: nothing from
  `tmp/spikes/` is copied into `src/` unread.

## 4. Approaches

Each choice was put to the owner on 2026-12-03 with its alternatives.

| Choice | Chosen | Alternatives | Why |
|---|---|---|---|
| How the decoder is built | A reader type of our own, registered as its own nim-serialization format, driving the library's lexer | The library's `readValue` hooks on `JsonReader`; a fork patch adding a context slot | `JsonReader` has no slot for a budget, a path or a failure list, so its hooks can only take a compile-time budget. Our own format needs no fork patch and no cast (measured) |
| Unrecognised data | Raw JSON text | Keep `JsonNode` there; a JSON value type of our own | No tree on the receive path; counted exactly; the same thing phase 4 gives C as `jmap_str_t`; the API breaks once |
| JSON syntax | Everything today's parser accepts | Strict RFC 8259 (doc 18 §8 as it stood); the library's defaults | Lenient on receive. No server that works today stops working |
| The two inputs no library flag accepts | Two opt-in flags added to the fork | One flag; none | The same rule: raw control characters in strings and leading zeros are accepted today |
| What a limit overrun is | Its own arm, `jeLimit`, and `JMAP_E_LIMIT` in the current C enum, now | Nim only; a kind of protocol fault | The caller's action differs from "report the server bug", and this is the final name (doc 18 §6.4) |
| Reach of per-entity failure | Entity records only | Bare id lists too | A hole in `/query` or `/changes` ids would look like a complete answer |
| Meaning of the memory budget | An upper bound on requested octets, with maps and sets of our own | The same bound with `std/tables`' growth rule restated; a count by `sizeof` and length | The anti-goal is met, and no rule of `std/tables` is restated. The count by `sizeof` was exceeded 1.8× to 6.9× by the heap (measured) |
| Skipping a bad entity | A scan pass records each entity's span; a fresh reader decodes each | One pass with a rewind on failure | Only public, intended interfaces; a failed entity cannot leave state behind. With our own scanner it costs 1.62× the CPU of a plain typed decode, against today's 2.12× (measured; §7.6) |
| A lexical fault inside one entity | Costs that entity, by a scanner of our own | Fails the response (library skipper); a fork flag | One bad message must not make a list unreadable (D38) |
| An optional member of the wrong JSON kind | Reads as none, silently, for every optional member | Keep each field as it is today (some lenient, some strict); none plus a recorded note | Lenient on receive, as one rule. Today the rule differs field by field |
| Fuzzing in CI | A fixed-seed run of at most 10 s per target | Corpus replay only; local only | New gates go into `just ci` (doc 18 §9); longer runs get on-demand workflows later |

## 5. Design

Names in this section are working names unless §10 says otherwise.

### 5.1 Dependencies

`jmap_client.nimble` requires each fork by URL and commit; nimble
resolves the rest by name. `nimble.lock` is committed.

| Package | Source | Pin |
|---|---|---|
| nim-json-serialization | `aryonoco/`, branch `jmap-client/battery` | S7's commit `49fa64d` plus one new commit (below) |
| nim-serialization | `aryonoco/`, same branch | `e3f2831`, unchanged |
| nim-faststreams | new fork, same branch name | one commit: no `NULL + 0` on empty input (doc 19 D-17) |
| nim-results | the owner's existing fork `aryonoco/nim-results` | one commit: the patches now in `vendor/nim-results`, on upstream 0.5.1 |
| nim-stew, nim-unittest2 | status-im, unmodified | as the lock resolves |

- **The new json-serialization commit** adds two reader flags, both off
  by default, in upstream's own flag style. One accepts raw control
  characters U+0001 to U+001F inside strings. The other accepts leading
  zeros on a number's integer part. Upstream's suite must pass on the
  patched tree with the flags off, in the four `--threads` × `--mm`
  combinations of doc 19 S7, and the commit adds tests for both flags
  on.
- **A branch may carry more than one commit**, one per separately
  upstreamable change; the pin names the branch head. This amends
  doc 18 §15's "each fork pin is a single commit".
- **`vendor/` is deleted**, with its path switch in `config.nims`.
  A gate checks that exactly one `results.nim` is compiled, and that it
  comes from the fork (the form of doc 19 S7's gate, with the expected
  path changed).
- The probe's ten further `Uninit` sites (Q8) are in reader-level procs
  our reader never calls. They are not patched.

### 5.2 The reader

**One format, one reader.** `JmapJson` is a nim-serialization format
whose reader is `JmapReader`: an object holding the library's
`JsonLexer` and, beside it, the limits, the remaining budget, the
current path. It never uses the library's `JsonReader`. Item failures
are gathered by the pure code of §5.9, into the result type, and
nowhere else (plan).

**Entry.** One pure module, `serialisation/decode.nim`, under the L2
header, holds the only doors:

```nim
func decodeBody*[T](body: openArray[char], limits: Limits):
    Result[Decoded[T], DecodeError]
func decodeSlice*[T](body: openArray[char], span: Span, limits: Limits):
    Result[Decoded[T], DecodeError]
```

`Decoded[T]` carries the value and the octets charged. The limits get in because `decode` forwards its extra
arguments to the reader's `init`. A failure leaves the reader as one
exception type of ours, carrying the violation, the path and the byte
offset, and the entry turns it into a `DecodeError`.

**Reader modules.** Each `serde_*.nim` module is split. Its encoders
stay where they are, pure. Its decoders move to a reader module beside
it (`read_*.nim`), which starts with `{.push raises: [].}` and
`{.experimental: "strictCaseObjects".}`. A reader module is imported
only by another reader module or by a door. A lint holds that
rule, and holds that `src/` contains no `cast(noSideEffect)`,
no `{.noSideEffect.}:` block and no import of `std/json` in a reader
module or in a door.

**Three doors (plan).** The core never imports `mail/`, and a generic
builder resolves an entity's reader in the scope of the module that
instantiates it (measured: a door must re-export the reader module).
So the generic doors are defined once, in `decode.nim`, and two more
pure modules re-export them with the readers of their layer:
`protocol/decode_methods.nim` and `mail/decode_mail.nim`.

**One reader per type.** Each of today's `fromJson` functions (about
80) becomes a `readValue(r: var JmapReader, v: var T)` overload, with
one exception (plan): the decoders of `Request` and the request-side
`Invocation`, whose arguments are `JsonNode`, move to test support. The
entity-registration templates (`registerExtractableEntity` and its
siblings) probe for that overload where they probe for `fromJson`
today. They stay what they are: the way the library itself gains an
entity module, not an application's door.
Smart constructors keep their privilege: a reader reads the wire
pieces, then calls the type's existing constructor, and a refusal
becomes a violation at that path. Plain records whose member names are
their wire names may share one generic record reader.

**Path.** The path is one buffer, appended to on the way in and
truncated on the way out, so it costs nothing per step. It is turned
into a `JsonPath` only when a violation is built.

### 5.3 Accepted grammar

The reader passes `allowUnknownFields`, `trailingComma`,
`allowComments`, `leadingFraction` and the two new flags of §5.1. It
never passes the library's default flag set, so the grammar is ours
and a version bump cannot change it.

| Input | Today (`std/json`) | Phase 2 | How |
|---|---|---|---|
| Trailing comma; `/* */` and `//` comments; `.5` | accepted | accepted | library flags |
| Raw control character in a string (U+0001–U+001F) | accepted | accepted | new fork flag |
| Leading zeros (`01`) | accepted | accepted | new fork flag |
| UTF-8 byte-order mark before the value | accepted | accepted | stripped by the entry |
| Duplicate member names | last wins | last wins | the reader; the replaced value's charge is refunded |
| Unknown members | ignored | ignored, and never refused for what they hold | skipped by the scanner (§5.7) |
| An optional member of the wrong JSON kind | none for some fields, a failure for others | none | §5.4 |
| A body that is not JSON at all | a transport error | `jeProtocol` | doc 18 §6.4: one class of input, one status |
| Text after the top-level value; two values | rejected | rejected | the reader checks for the end of input, because the library does not |
| `+1`, `NaN`, single quotes, an empty body | rejected | rejected | — |
| Raw invalid UTF-8 in a string | accepted | **refused** | §5.4; doc 18 F6 |
| Ill-formed surrogate escapes (`\udc00`, `\ud800A`) | mixed | **refused** | §5.4 |

The last two rows are the only tightenings. Both were ruled in doc 18
(F6, D15), and with §5.9 they cost one entity, not the response.

### 5.4 Values

- **Strings.** Every string the decoder keeps is checked by a strict
  UTF-8 validator of our own (a pure L1 `func`): it refuses encoded
  surrogates, overlong forms and values above U+10FFFF.
  `std/unicode.validateUtf8` accepts all three (measured) and is not
  used. The check covers member values, map keys and raw JSON text.
  An escaped U+0000 is kept; Nim strings carry it.
- **Numbers.** The reader reads integers itself from the lexer's
  token. The library's typed reads are wrong for exponents: `1e2`
  gives the integer 1 (measured). An integer member whose number has a
  fraction or an exponent is a wrong-kind violation. The existing
  range checks (`UnsignedInt`, `Int`) apply through their smart
  constructors. No type under `src/` holds a float, so there is no
  float reader.
- **Optional members.** An `Opt[T]` member that is absent, `null`, or
  of the wrong JSON kind reads as none, silently. This is one rule for
  every optional member, on full records, on the `Partial*` types and
  on the envelope alike. It is more lenient than today, where optional
  dates, ids and integers on emails, every optional of a `Partial*`
  type, and `createdIds` fail on a wrong kind. One generic `Opt[T]`
  reader serves them all. A member the wire may omit that the type
  holds with a default, not an `Opt`, follows the same rule and reads
  as its default (plan).
- **One level deep.** The leniency is about the JSON kind only. A
  value of the right kind that is wrong inside (a string that is not a
  date, a list with a bad element) is a violation, and inside an
  entity it costs that entity (§5.9).
- **Three states.** Where RFC 8620 or RFC 8621 give `null` a meaning,
  the existing `FieldEcho[T]` (absent, null, value) is kept and gets a
  reader. A wrong kind there reads as absent. No second three-state
  type is added.
- **Open enums.** Unknown values land in the existing catch-all arms
  with their raw string.

### 5.5 Limits and the memory budget

**One value.** `Limits` is an L1 object built by a smart constructor.
Every field is a positive count; there is no "unlimited" value, and a
caller who wants none passes a large number.

| Field | Bounds | Proposed default | When exceeded |
|---|---|---|---|
| `maxResponseBytes` | the body | 50,000,000 (today's) | the response: `jeLimit` |
| `maxDepth` | JSON nesting levels of a typed value | 300 | inside an entity: item failure; elsewhere `jeLimit` |
| `maxStringBytes` | one string | `maxResponseBytes` | the same |
| `maxListLength` | elements of one array, members of one object | 1,000,000 | the same |
| `maxMemoryBytes` | one decode call (below) | 4 × `maxResponseBytes` | the call: `jeLimit` |

`maxDepth` counts JSON levels, not body parts. Today's body-part cap
of 128 parts is about 256 JSON levels and stays as it is; 300 leaves
room above it, so nothing nested that decodes today is refused.

The defaults are proposals; the builder confirms them against the 224
captured fixtures and a 45 MB list of the probe's realistic emails,
which must decode under them. The limits are set when the client is
built and copied into each dispatched response. They move to the
session in phase 3.

**The size cap has two checks until phase 3.** The classifier enforces
`maxResponseBytes` for every transport. The built-in transport keeps
its own `maxResponseBytes` parameter and its early check, with zero
still meaning no cap there. `TransportErrorKind` gains a kind for it,
which the client reports as `jeLimit`. `initJmapClient` passes the
limits' cap to the transport it builds, so the two agree unless the
application sets them apart; the smaller then wins (§8).

**What the memory budget means.** It is an upper bound on the octets
the library requests from the allocator on behalf of one decode call.
It excludes the body, the allocator's own overhead, and a fixed
allowance of 4,096 octets per call for the stream object and one
exception. The header and docs say exactly that.

**How it holds.** The reader charges capacity, not length, and always
before the allocation.

- **Lists.** The scanner (§5.7) counts the elements first; the list is
  allocated once at that size. Nothing grows.
- **Strings.** The scanner measures the string between its quotes; the
  decoded form is never longer. The string is allocated once at that
  size.
- **Maps and sets.** Ours (§5.6), allocated once from a counted size
  by our own rule.
- **Item failures, spans and raw text** are charged like anything
  else.
- **Smart constructors.** A constructor the reader calls may allocate
  on its own: a lower-cased copy of a keyword, the variable set of a
  URI template, the rejected value inside a `ValidationError`. The
  reader charges a bound for each before the call. No constructor's
  signature changes. Every constructor reachable from a reader is
  audited for this, and the gate of §7.2 runs on real `Email` and
  `Session` input so that a missed one fails it.
- **Refunds.** A replaced duplicate member and a failed entity's
  half-built value are refunded when freed.

Two constants of Nim's are restated: the 8-octet capacity word of a
seq or string payload, and a string's terminator. The gate of §7.2
fails closed if either changes.

**Scope in phase 2.** A decode call is one of: a session, a response
envelope, one `dr.get(handle)`, or a problem-details body. What a call
returns belongs to the caller; the budget bounds one call, not what
the application keeps. Phase 3 joins the calls of one exchange under
one budget.

### 5.6 Maps and sets of our own

Two L1 containers, immutable once built: a map and a set (working
names `WireMap[K, V]` and `WireSet[T]`).

- **Why.** `std/tables` allocates 64 slots for a one-entry map and
  grows by a rule of its own; two small maps per email were 83% of the
  heap on realistic input (measured). A container whose every
  allocation size is computed by our code needs no such rule restated.
- **Shape.** Built once from a counted run of pairs. Iteration is in
  wire order. Lookup by key is better than linear, because `/set`
  result maps can hold thousands of entries. `len`, `contains`,
  `get(k): Opt[V]`, and iterators over pairs, keys and values. No
  operation raises. A constructor from an `openArray` serves the
  application and the tests; a repeated key keeps the last value.
- **Where.** Every map or set the decoder fills:
  - `Session.accounts`, `Session.primaryAccounts`
  - `collationAlgorithms`, `emailQuerySortOptions`
  - the envelope's `createdIds`
  - `createResults`, `updateResults`, `destroyResults` on `/set`,
    `/copy` and Email/import results; `parsed` on Email/parse
  - `bodyValues`, `requestedHeaders`, `requestedHeadersAll` on the
    three email shapes
  - the insides of `KeywordSet`, `MailboxIdSet` and its sibling, the
    delivery-status map, the two submission-parameter maps, and a URI
    template's variable set
- **Where not.** Maps the application builds to send (`create`,
  update sets, blueprint headers) stay `std/tables`. They are the
  application's own data and no budget applies.

### 5.7 The structural scanner

A small pure L2 module over `openArray[char]`, with no library
underneath. From a position it answers three questions without
allocating and without recursion:

- where does this value end;
- how many elements has this array, or members this object;
- how long is this string between its quotes.

It tracks only string boundaries, backslashes, comments (the grammar
of §5.3 accepts them, and one may hold a quote or a bracket) and a
bracket depth. It does not check escapes, numbers or literals, and it
does not match bracket kinds. That is deliberate. Whatever it delimits
is either decoded by the real lexer, which checks everything, or is
not decoded at all. It fails only when the input ends inside a value.

**Unknown members** inside a typed value are skipped by the scanner:
the reader finds the value's end and advances the lexer's stream past
it (faststreams exports `advance` and `pos`). An unknown member is
therefore never refused, whatever its depth, length or content, and
skipping it uses no stack. The probe did not run this; the plan
proves it in its first reader task. If it cannot be made to work, the
fallback is the library's skipper limited to `maxDepth`, and the
owner is told, because unknown data nested deeper than that would
then be refused where today it is not.

### 5.8 The envelope and deferred decoding

- The envelope reader decodes `sessionState` and `createdIds`, and for
  each invocation its name and call id. It checks that the arguments
  value starts as an object and records its span, `[a, b)` in the
  body, by the scanner. Nothing is copied.
- A response keeps its body (moved in) and its spans. Spans are
  private to the response: no offset is visible outside it.
- `dr.get(handle)` finds the invocation and calls `decodeSlice`. An
  `"error"` invocation decodes as a `MethodError`, as today. Errors
  inside a slice report offsets in the whole body.
- The request side keeps `Invocation` with `JsonNode` arguments. The
  response side gets its own type; the two no longer share one.
  All of these are hub-internal already.
- The handle's stored resolver changes from "tree to value" to "slice
  to value". `ParseProc` leaves the public surface (§6).

### 5.9 Per-entity failure

**Where it applies.** Entity records:

- `list` of every `/get`, and of SearchSnippet/get
- the created and updated echoes of `/set`, and the created echoes of
  `/copy` and Email/import
- `parsed` of Email/parse

A malformed element of a bare id list (`ids`, `notFound`, the
`/changes` lists, `destroyed`) fails that method call, as today.

**Mechanism.** The scanner records each entity's span. Each entity is
decoded by a fresh reader over its slice. A failure of any kind inside
the slice is caught at the entity and becomes an item failure; the
next entity starts clean.

| Fault inside one entity | Outcome |
|---|---|
| wrong JSON kind for a required member; a missing required member | item failure |
| invalid UTF-8; an ill-formed surrogate escape | item failure |
| a string, a list or nesting over its limit | item failure |
| a value a smart constructor refuses | item failure |
| text that is not JSON | item failure |
| the body ends inside the entity | the response fails |
| the memory budget runs out | the call fails with `jeLimit` |

**Representation.** Each result type that carries entity records gains
one list of item failures. An entry holds:

- where the entity stood: its position in the list, or its map key;
- the entity's id, when it could be recovered;
- the violation, with its path.

A failed entity appears nowhere else in the result. The id is
recovered by a second, lenient read of that entity alone, taking a
string `id` member wherever it sits. It is none when the id is itself
the fault or the entity cannot be walked.

**No silent loss.** The one-shot helpers return the failure list with
their results; none may drop it.

### 5.10 Raw JSON text

`RawJson` is an L1 type holding a value's text exactly as the server
sent it: the octets of its span, copied once, charged first. It is
valid UTF-8, by our validator. It is **not** checked to be well-formed
JSON: it is delimited by the scanner, and it may hold anything §5.3
accepts, a comment or a trailing comma included. Its documentation
says so; an application that parses it handles a failure. Only the
decoder constructs it.

It replaces `JsonNode` in:

- `extras` on `RequestError`, `MethodError` and `SetError`. The
  unknown members are joined into one object's text.
- `asRawData` on `ServerCapability` and `AccountCapabilityEntry`
- the results of `addEcho` and `addCapabilityInvocation`, which become
  `ResponseHandle[RawJson]`. Their arguments stay `JsonNode`: that is
  the send side.

No encoder under `src/` parses JSON text. Every encoder of a type
that now holds raw text leaves `src/`: the three error types,
`SetResponse`, `CopyResponse`, `ServerCapability`,
`AccountCapabilityEntry`, `Account` and `Session`. All are types the
library only ever receives. The tests that need wire text for them
build it in test support.

### 5.11 Errors

- **`jeLimit`.** A ninth arm of `JmapError`. Its payload names which
  limit, its configured value, and the path or offset when known. The
  size cap moves to it from the transport's network error.
- **`JMAP_E_LIMIT = 9`** joins the current `jmap_status` enum, with
  its `jmap_strerror` text. The header is edited by hand and passes
  H18 to H20.
- **`SerdeViolation`.** Its wrong-kind arm names a JSON kind enum of
  our own, not `std/json`'s. It gains kinds for invalid UTF-8, a
  syntax fault, trailing data and a limit met inside an entity. Kinds
  that only a tree could produce go.
- **Mapping.** A limit that ends a call is `jeLimit`. A limit inside
  an entity is an item failure. A broken envelope, a broken session
  and a broken non-entity part of a method result are `jeProtocol`,
  as today. A body that is not JSON at all is `jeProtocol` too; today
  it is a transport error, and a C caller sees `JMAP_E_PROTOCOL` where
  it saw `JMAP_E_TRANSPORT`.

### 5.12 Stack depth

Measured: typed records cost 1.5 to 2 frames per JSON nesting level,
the library's skipper 2, the scanner none; fixed cost is under 25
frames. With `maxDepth` at 300 the deepest accepted input needs about
625 frames of Nim's 2,000 in a debug build. The rule the limits
constructor enforces: `2 × maxDepth + 25` must leave 200 frames of the
2,000, so `maxDepth` may not exceed 880.

## 6. Public API changes

Phase 2 was to leave the Nim API alone. These changes are the ones the
rulings of §4 require; all were accepted by the owner.

| Change | Snapshot tags |
|---|---|
| `RawJson` replaces `JsonNode` in the five places of §5.10 | `[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]` |
| `WireMap` and `WireSet` replace `Table` and `HashSet` in the fields of §5.6 | `[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]` |
| Item-failure lists on the result types of §5.9 | `[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]` |
| `jeLimit`; `Limits` and its constructor; the client takes limits; a size-cap kind in `TransportErrorKind` | `[API-CHANGE]`, `[TYPE-SHAPE-CHANGE]`, `[ERR-MSG-CHANGE]` |
| A body that is not JSON is `jeProtocol`, not a transport error | `[ERR-MSG-CHANGE]` |
| `SerdeViolation`'s kinds | `[TYPE-SHAPE-CHANGE]`, `[ERR-MSG-CHANGE]` |
| The six public `fromJson`, the `JsonNode` identity `fromJson`, `ParseProc`, and the `toJson` of `SetResponse` and `CopyResponse` leave the public surface | `[API-CHANGE]` |
| `JMAP_E_LIMIT` | `[C-ABI-CHANGE]` |
| New and moved modules | `[MODULE-PATH-CHANGE]` |

Nothing outside the library needs a decode entry point in this phase,
so none is public. In-tree callers and tests import the leaf modules.

The consumers move with the API: `src/jmap_client.nim` (L5), the
one-shots, `examples/jmap-cli`, and the tests. The old L5 does not
expose item failures. To lose nothing silently, an L5 export whose
result has a non-empty failure list fails with `JMAP_E_PROTOCOL`, as
that call does today (§8).

## 7. Verification

### 7.1 The ported suite

- Every existing test passes, on the new decoder.
- Tests keep their `%*` literals. A test-support helper renders the
  literal to text and calls the decode entry, so most call sites keep
  their shape. Captured fixtures feed their text straight in.
- Assertions on violations are updated to the new kinds and paths.
- Tests that assert a failure for a wrong-kind optional member now
  assert none (§5.4). Each such change is listed in the pull request.
- Round-trip properties for types whose encoders left `src/` use
  test-support encoders.

### 7.2 New tests and gates

| Instrument | What it holds |
|---|---|
| Grammar table | Every row of §5.3, each with its accepted or rejected twin |
| UTF-8 table | Encoded surrogates, overlong forms, values above U+10FFFF, lone continuation octets: refused. Valid text: accepted |
| Number table | `1e2`, `1.0`, `01`, values past 2^53, against integer targets |
| Optionals | Absent, `null` and wrong kind read as none, for each kind of optional member and on a `Partial*` type; wrong inside the right kind fails; three states stay apart, and a wrong kind there reads as absent |
| Limits | Each limit of §5.5: at the limit passes, one over gives the outcome its row names |
| Memory bound | A counting allocator linked in by `--wrap` (the probe's method). On emails, a list of zeros, a list of empty objects and a list of maps: peak requested ≤ peak charged + 4,096; a decode refused at half its budget never requested more than the budget + 4,096; a budget equal to the peak charge passes and one octet less is `jeLimit` |
| Partial failure | Every row of §5.9's table, for a `/get` list and for a `/set` created map; neighbours delivered; the id recovered before and after the fault, and none when the id is the fault |
| Deferred decoding | Spans exact through whitespace and through strings holding brackets and quotes; a slice decode allocates nothing that grows with the slice |
| Scanner | Agrees with the library's skipper on every captured fixture and every value inside it; comments holding quotes and brackets; an unknown member nested 1,000 deep is skipped |
| No leak | Every prefix of a body, and every octet replaced by each of a set of hostile values: nothing left live, no Defect |
| Depth | Nesting at `maxDepth` decodes in a debug build; one deeper is a violation |
| Purity controls | Two `reject` tests: a reader called from a `func`, and a decode written out without `decode`, must not compile |
| Reader-module lint | The import rule and the three bans of §5.2 |
| One `results` | Exactly one `results.nim` compiled, from the fork |
| Existing gates | `lint-binary`, H21, H22, the hygiene and link suites stay green on the library with its new dependencies. A banned symbol a dependency brings in is fixed in its fork or avoided, never allow-listed |
| Live servers | `just test-integration` green against Stalwart, James and Cyrus |

### 7.3 Fuzzing

- **Targets.** One each for: the session; the response envelope;
  problem details; a method error; each method result the library
  decodes; the scanner (differential against the library's skipper).
- **Build.** Doc 19 S6's recipe: clang 19, the Nim objects built with
  `fuzzer-no-link`, ASan and UBSan, UBSan failing closed.
- **Seeds.** `tests/testdata/captured/`, replayed first on every run.
- **In `just ci` and CI.** Each target runs with a fixed seed and run
  count and a hard cap of 10 s. CI installs the three clang packages
  by apt.
- **Leaks.** The probe's reader left nothing live on 23,101 malformed
  inputs, measured by a counting allocator. The gate is tried with
  leak detection on. If it cannot pass on Nim 2.2.14 it runs
  crash-only, as doc 19 D-03 ruled, and restoring it stays a tracked
  item.
- **Locally.** A recipe runs any target for a chosen time. On-demand
  workflows for long runs come later.

### 7.4 Seen to fail first

Each new gate is shown failing before it is trusted: the memory bound
against a reader that charges length, not capacity; the grammar table
against the library's default flags; the UTF-8 table against
`std/unicode.validateUtf8`; the partial-failure table against a
reader that shares one lexer across entities; the lint against a
planted import.

### 7.5 Wiring

Every new test, gate and fuzz run is a `just` recipe, a step of
`just ci`, and a step of `.github/workflows/ci.yml`.

### 7.6 Cost, measured once

The probe measured the chosen mechanism at 1.62× the CPU of a plain
typed decode with our scanner (1.44× with the library's skipper), and
today's `std/json` path at 2.12×, on 100,000 emails in a release
build. It did not measure the scanner also counting every list and
measuring every string, which §5.5 adds. The plan measures the real
decoder on the same input as soon as entities decode, and records the
figure in doc 20. If it is slower than today's path, the work stops
and the owner is told. This is a recorded measurement, not a CI gate.

## 8. Known gaps until later phases

- **One budget per call, not per exchange.** Phase 3 joins them.
- **Two places check the size cap** (the built-in transport, early;
  the classifier, for every transport), and an application can set
  them apart. Phase 3 retires the transport.
- **C sees no item failures.** The old L5 fails the call instead.
  Phase 4's generated surface exposes them.
- **Whole bodies only.** Chunked feeding arrives with the exchange in
  phase 3.
- **The fuzz gate may be crash-only** (§7.3).
- **Linux aarch64 and x86-64 only.** The probe ran on aarch64; CI
  proves x86-64.

## 9. Document changes carried by phase 2

- **Doc 20 (new),** `docs/design/20-Phase-2-Probe-Results.md`: the
  probe's report, committed as evidence, as doc 19 is for phase 0.
- **Doc 18 §5.** Dependencies as §5.1; the purity exception narrowed
  to the readers of one format of our own.
- **Doc 18 §6.5.** The accepted grammar of §5.3; strict UTF-8 by our
  own validator; the reader checks for trailing data and reads numbers
  itself; raw JSON text; how a bad entity is skipped and which faults
  it covers.
- **Doc 18 §6.6.** The budget as §5.5 defines it; our own maps and
  sets; the stack rule of §5.12.
- **Doc 18 §8 item 3.** The flag set; the corrected heap figures; the
  library defects found.
- **Doc 18 §10.** Phase 2 gains the API changes of §6, `jeLimit` and
  `JMAP_E_LIMIT` (from phase 3), and the short fuzz run in CI.
- **Doc 18 §14 and §15.** Item-failure representation and default
  budgets are settled here; a fork branch may carry several commits.
- **Doc 02.** A dated note that its decode half is superseded.
- **CLAUDE.md.** "Dependencies"; the reader-module exception to the
  `func`-only rule (doc 18 §12); the serde conventions; `JMAP_E_LIMIT`;
  the new recipes; `vendor/` gone.
- **`.claude/rules/` and the `nim-json-serde` skill.** Brought in line
  with the reader.
- **`docs/TODO/`.** A register of what the owner may report upstream:
  the exponent defect, the missing end-of-input check, the surrogate
  handling, the two flags and the `Uninit` sites. The tracked item for
  leak detection.

## 10. Left to the builder

- Every name marked working: `JmapJson`, `JmapReader`, `Decoded`,
  `DecodeError`, `Span`, `Limits` and its fields, `WireMap`,
  `WireSet`, `RawJson`, the item-failure type and its field, the
  reader module names, the lint's number.
- The index inside the map and set, provided its allocation sizes are
  computed by our code and are counted.
- How a record reader matches member names.
- Whether unknown members are skipped by the library's skipper or by
  the scanner, provided §5.9's table holds.
- The final default limits (§5.5), and the shape of `jeLimit`'s
  payload.
- The fixed run count per fuzz target, and where corpora live.
- The order of the port. One workable order: dependencies; scanner,
  validator and containers; reader core; session and envelope; method
  results and entities; errors and C status; consumers; fuzz targets;
  documents.

## 11. Exit criteria

- `just ci` is green, with every instrument of §7 in it.
- `just test-full` and `just test-integration` are green.
- `parseJson` is absent from `src/`; `vendor/` is gone; `nimble.lock`
  is committed and restores into an empty nimble directory.
- The five snapshots are regenerated, and the pull request carries
  their tags.
- The documents of §9 are changed.
