---
paths:
  - "src/**/*.nim"
  - "tests/**/*.nim"
---

# Nim Conventions

## Module Boilerplate

Every `.nim` file must start with this structure:

```nim
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

{.push raises: [], noSideEffect.}   # L1–L3 modules

import std/[strutils]       # std/ imports first
import ./types, ./errors    # local imports last
```

- **L1–L3** (types, serde, protocol): `{.push raises: [], noSideEffect.}` —
  compiler-enforced total functions AND purity. Every routine in the module
  must be side-effect free.
- **L4** (IO/transport) and **L5** (C ABI exports): `{.push raises: [].}` —
  only totality enforced; side effects are legitimate for IO and FFI.
- **Reader modules** (`read_*.nim` in L2 and L3): `{.push raises: [].}`,
  the one exception to L1–L3 purity. See "Readers" below.
- Every module under `src/` follows its push with
  `{.experimental: "strictCaseObjects".}`.

Error handling uses `Result[T, E]` from nim-results throughout.

## Error Handling

All error handling uses Railway-Oriented Programming via nim-results.
All error types are plain objects (not exceptions) carried on the
`Result[T, E]` error rail. The `?` operator provides early-return
error propagation.

### Error Type Hierarchy

```nim
# Construction errors (Layer 1 smart constructors):
ValidationError* = object
  typeName*: string     # e.g. "AccountId"
  message*: string      # the failure reason
  value*: string        # the rejected input

# Transport/request/protocol/limit failures — one flat rail:
JmapError* = object          # case object, 9 arms (jeValidation … jeLimit)
TransportError* = object     # case object with kind discriminator
RequestError* = object       # RFC 7807 problem details

# A decode call that failed as a whole (L2; lifted to JmapError):
DecodeError* = object        # SerdeViolation plus the body offset

# Per-invocation and per-item outcomes — DATA in responses:
MethodError* = object        # plain object
SetError* = object           # plain object
ItemFailure* = object        # one entity record that did not decode

# Railway aliases:
JmapResult*[T] = Result[T, JmapError]     # outer railway
```

### Smart Constructors

Smart constructors return `Result[T, ValidationError]`:

```nim
func parseAccountId*(raw: string): Result[AccountId, ValidationError] =
  ## Lenient: 1–255 octets, no control characters.
  if raw.len < 1 or raw.len > 255:
    return err(validationError("AccountId", "length must be 1-255 octets", raw))
  if raw.anyIt(it < ' ' or it == '\x7F'):
    return err(validationError("AccountId", "contains control characters", raw))
  ok(AccountId(raw))
```

### Serde Conventions

- **Encoders are `toJson` over `std/json`**, pure `func`s in the
  `serde_*.nim` modules, for what the client sends. Nothing under `src/`
  parses JSON into a tree or parses JSON text, so the received types
  that hold raw JSON text have their encoders in test support
  (`tests/mwire_encode.nim`).
- **Decoders are `readValue` overloads** in the `read_*.nim` reader
  module beside each `serde_*.nim`, reached only through the three decode
  doors. See "Readers" below.
- **Lenient readers for server data** — A reader of a distinct type calls
  the lenient `*FromServer` parser variant (e.g., `parseIdFromServer`,
  `parseKeywordFromServer`). Strict parsers (e.g., `parseId`,
  `parseKeyword`) are for client-constructed values only. Postel's law:
  be lenient on receive.
- **Strict/lenient pairs are principled, not mechanical** — The pair exists
  only when there is a meaningful gap between spec-specific constraints
  (e.g., IMAP forbidden chars for Keyword) and structural constraints
  (non-empty, bounded length, no control chars). When no gap exists (e.g.,
  `MailboxRole`), a single parser suffices for both client and server use.
- **Creation types and filter conditions are toJson-only** — Types that
  flow client → server (creation models like `IdentityCreate`,
  `MailboxCreate`; query specifications like `MailboxFilterCondition`) have
  `toJson` but no reader. The server never sends these back.

### Readers

The response decoder is a nim-serialization format of our own
(`JmapJson`, reader `JmapReader`) over the forked json-serialization
lexer. Its readers cannot be `func`: faststreams' stream procs are not
`noSideEffect`. So they are `proc` under `{.push raises: [].}`, confined
to `read_*.nim` modules, and reached only through the pure doors
`serialisation/decode.nim`, `protocol/decode_methods.nim` and
`mail/decode_mail.nim`. H23 (`just lint-reader-modules`) holds this.

```nim
{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_primitives
import ./thread

{.pragma: rd, raises: [IOError, JmapReadError].}

type ThreadWire = object ## the members as sent; names are wire names
  id*: Id
  emailIds*: seq[Id]

proc readValue*(r: var JmapReader, v: var thread.Thread) {.rd.} =
  let before = r.heldOctets
  var wire = default(ThreadWire)
  r.readRecord(wire)                 # Opt members optional, the rest required
  let wireOctets = r.heldOctets - before
  r.charge(wireOctets)               # the constructor copies: charge first
  var outcome = parseThread(wire.id, wire.emailIds)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)    # through the var, never `result`
  of false:
    r.failInner(move(outcome.unsafeError))
  r.refund(wireOctets)

template expectedKind*(T: type thread.Thread): JsonKind =
  discard $T
  jkObject                           # lets Opt[Thread] read a wrong kind as none
```

- **One `readValue(r: var JmapReader, v: var T)` overload per type.**
  Plain records whose member names are their wire names share
  `readRecord`. A type with its own wire shape walks it with
  `r.forMembers(key): …` (objects) or `r.forElements(index): …` (arrays);
  `key` is valid only until the body reads a value, and the body must
  read or `skipValue` every value. Unknown members are skipped, never
  refused.
- **Return through `var`, never `result`.** Nim 2.2.14 leaks a raising
  call's `result` (Nim #25919, #26094). A door binds the decoded value
  with `let` before `ok(…)`.
- **The optional rule.** An `Opt[T]` member that is absent, `null` or of
  the wrong JSON kind reads as none, silently; a member held with a
  default reads as its default. Only the JSON kind is forgiven: a value
  of the right kind that is wrong inside is a violation. Each type an
  `Opt` holds needs an `expectedKind` template in scope. Where RFC 8620
  or RFC 8621 give `null` a meaning, use `FieldEcho[T]`.
- **Charge before allocating, by capacity.** Count a container first
  (`r.countAhead()`), `r.charge(...)` its exact size (`seqOctets`,
  `stringOctets`, `wireMapOctets`, `wireSetOctets`), then allocate once
  (`newSeqOfCap`, `wireMapFromOwned`). Charge for whatever a smart
  constructor will copy, refusals included, before calling it;
  `refund` what is freed. Never let a container grow.
- **Smart constructors keep their privilege.** Read the wire pieces, then
  call the type's constructor; `r.failInner(err)` turns a refusal into a
  violation at the current path.
- **Maps and sets the decoder fills are `WireMap` and `WireSet`**, built
  once from a counted run; `std/tables` stays for what the application
  builds to send.
- **Scope.** A generic finds a reader where it is instantiated, and Nim
  reuses an instance made earlier elsewhere. A reader module imports and
  `export`s every reader module whose readers it reaches only through a
  generic; a door re-exports the readers of its layer.
- **No casts.** Never cast `noSideEffect` or `raises` in a reader, a door
  or the scanner, and never import `std/json` there.

### Builder Conventions

- **Entity-specific builders accept typed creation models** — Custom
  builder functions that exist for other reasons (extra parameters like
  `onDestroyRemoveEmails`) should accept typed creation models (e.g.,
  `Table[CreationId, MailboxCreate]`) rather than raw `JsonNode`. The
  builder calls `toJson` internally. Generic builders (`addSet[T]`) accept
  `JsonNode` because they must be entity-agnostic.

### Layer 5 C ABI Boundary

Layer 5 pattern-matches on `Result` values to produce C error codes.
Stdlib IO calls (in L4) that can raise are wrapped in `try/except` +
`{.cast(raises: [CatchableError]).}` to convert exceptions to `Result`
at the IO boundary. L4–L5 use `{.push raises: [].}`; L1–L3 use
`{.push raises: [], noSideEffect.}` (see Module Boilerplate above).

### Optional Values

Use `Opt[T]` from nim-results for optional fields — not `std/options`.
`Opt[T]` is `Result[T, void]`, so it shares the full Result API (`?`,
`valueOr:`, `map`, `flatMap`, iterators):

```nim
func findAccount(accounts: openArray[Account], id: AccountId): Opt[Account] =
  for a in accounts:
    if a.id == id:
      return Opt.some(a)
  Opt.none(Account)
```

Prefer `for val in opt:` over `if opt.isSome: opt.get()` for conditional
consumption. Use `valueOr:` for fallback values. Use `?` for early return
from functions returning `Opt[T]`. Use `.optValue` to bridge `Result[T, E]`
to `Opt[T]` (discards error details).

## Conventions

- **`func` is mandatory in L1–L3** — no `proc` permitted in types,
  serde, or protocol modules. `{.push raises: [], noSideEffect.}` at
  the top of each L1–L3 module enforces this at compile time — any
  routine with side effects will fail to compile. Callback parameters
  take `{.noSideEffect, raises: [].}` on the proc type; `mixin`
  resolves pure at instantiation. Note: `mixin` defers symbol lookup
  only across a generic instantiation boundary — inside a non-generic
  `func` it is a no-op, so any symbol a monomorphic body calls must
  already be in scope at the definition site. Builders return
  `(RequestBuilder, ResponseHandle[T])` tuples — no `var` mutation.
  `proc` only for: IO (L4 transport), L5 C ABI exports and the reader
  modules (see "Readers"), which use `{.push raises: [].}` without
  `noSideEffect`.
- **Parse, don't validate** — smart constructors produce `Result` values.
  Invariants enforced at construction time, not checked later.
- **Template combinators preserve purity** — `mapIt`, `filterIt`, `collect`,
  `foldl`, `allIt`, `anyIt`, `toSeq`, `concat` are templates that expand
  inline and inherit the caller's pragmas, so they compose freely inside a
  `func`. `proc`-based higher-order functions (e.g., `seq.map(p)`) use
  `effectsOf: op` to propagate the callback's effects — pass a pure closure
  and the call stays pure. See `nim-functional-core.md` for the full
  catalogue of safe primitives under `raises: [], noSideEffect`.

## Immutability

- `let` by default. `var` only in three patterns: (a) mutable accumulators
  in Layer 4/5; (b) local variable inside a `proc` when building a return
  value from stdlib containers whose APIs require mutation (e.g., `Table`);
  (c) `var` parameter for builder accumulation.
- `strictDefs` enabled — all variables must be initialised before use.
- Value types (`object`) preferred in domain core — `let` is deeply
  immutable. `let` on `ref` does NOT prevent field mutation.
- `openArray[T]` for read-only parameters. `collect` (std/sugar) over
  `.filterIt().mapIt()` for building new collections. `allIt`/`anyIt` for
  predicates. NEVER define `converter` procs.
- If traditional FP-patterns are not feasible, local `var` inside an L1–L3 `func`
  is acceptable when the mutation is
  not observable to the caller. Accumulating tables, folds,
  and `collect` bodies are the canonical uses. See `nim-functional-core.md`
  pattern "Imperative kernel inside a functional shell".

## Expression-Oriented Style

```nim
# if/case/block as expressions:
let status = if code == 200: "ok" else: "error"
let description = case method.kind
  of jmkEcho: "echo test"
  of jmkMailboxGet: "fetch mailboxes"

# UFCS chaining over nested calls:
let result = items.filterIt(it.isActive).mapIt(it.name).foldl(a & ", " & b)

# collect (std/sugar) — preferred for building new collections:
let positives = collect:
  for x in items:
    if x > 0: x
```

Expression `if` MUST have `else`. Expression `case` must be exhaustive.
Do not nest `It`-templates — inner `it` shadows outer.

## Naming and Style

- `--styleCheck:error` — must match declaration-site casing.
- Types: `PascalCase`. Procs/vars/fields: `camelCase`.
- Enum values: lowercase prefix from type name (`cek` for `ClientErrorKind`,
  `tek` for `TransportErrorKind`).
- Comments/docstrings: British English. Identifiers: US English.
- `--hintAsError:DuplicateModuleImport` — no redundant imports.
- nimalyzer `params` rule: prefer natural consumption of `typedesc`
  parameters (e.g., `$T` in `checkJsonKind`/`validationError` calls instead
  of hardcoding the type name). Fall back to `discard $T` only when the
  function has no place to use the parameter (e.g., returns a literal or
  delegates immediately). Never use `{.push ruleOff: "params".}`.
