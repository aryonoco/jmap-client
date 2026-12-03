<!--
SPDX-License-Identifier: BSD-2-Clause
Copyright (c) 2026 Aryan Ameri
-->

# 20. Phase 2 decode probe results

**Status:** evidence. Phase 2 of the C ABI uplift (typed decoding) was
designed from this probe and then built; doc 18 is amended to match
(§5, §6.5, §6.6, §8 item 3, §10, §14, §15).

**Date:** probe run on 2026-12-03; build measurements of B1 to B3 taken
on 2026-12-03, while phase 2 was built on branch `phase-2/typed-decoding`.

**Where:** Linux aarch64, 18 cores, the project devcontainer. Nim 2.2.14
under the repository's `config.nims` battery, gcc 14.2.0, glibc. Nothing
here was measured on x86-64; CI covers that architecture.

The first part, from "Summary" to "Files", is the probe's own report,
committed as written so that its figures stay comparable. The probe ran
in `tmp/spikes/p2-decode/`, which is git-ignored and throwaway: the paths
it names are not in the repository, and nothing from it was copied into
`src/` unread. It answered with the packages of doc 19 S7, before the
phase 2 forks existed, so "the vendored copy" below is the `vendor/`
nim-results that phase 2 removed.

The build did not take every recommendation. Where they differ, doc 18
as amended describes what was built. The main departures:

- **Duplicate members.** The probe's reader refused a repeated member
  (Q6, Q7). The library keeps the last one, as `std/json` does, and
  refunds the replaced value's charge.
- **Reader flags.** The probe used `{allowUnknownFields}` alone (Q6). The
  library passes six flags: `allowUnknownFields`, `trailingComma`,
  `allowComments`, `leadingFraction`, and the two the fork added,
  `rawControlChars` and `leadingZeros`, so that it accepts everything
  `std/json` accepted.
- **Skipping.** Unknown members and the entities of a partial failure are
  delimited by a structural scanner of the library's own, not by the
  library's skipper (Q3, Q4); B3 records that it works.
- **Recovery.** Mechanism A (a scan pass, then a fresh reader per entity)
  was chosen over B2, because it uses only public interfaces (Q4).
- **Maps and sets.** The library has its own (`WireMap`, `WireSet`), so
  no rule of `std/tables` is restated (Q2).
- **Depth.** The default depth limit is 300, not the library's 512, and
  no depth limit above 880 is accepted (Q5).

## The probe's report

Throwaway spike for doc 18 §6.5 and §6.6, run on 2026-12-03. Nothing here
ships. The workspace is `tmp/spikes/p2-decode/`; `./run.sh` rebuilds and
reruns every measured row and exits non-zero on any failure (last run:
157 PASS rows, 0 FAIL, `ALL GREEN`; full output in `run.out`).

Every row is measured unless marked *inferred*. Host: Linux aarch64, 18
cores. Toolchain: Nim 2.2.14, gcc 14.2.0, glibc. The repository-root
`config.nims` battery is in force for every probe module (measured: the
root config is among the `used config file` hints, and the probe's own
first two compile stops were the battery's `Uninit` and `UnreachableCode`
in probe code). The packages are the S7 lock's, with `json_serialization`
replaced by a patched copy under `pkgs/` (Q8); `-d:p2S7Deps` selects the
S7 packages untouched. Upstream `results` is left off the path, so the
vendored copy is the only one (gate `results_is_vendored`, as in S6).

## Summary

| Q | Outcome |
|---|---|
| 1 | **Works, with no project-side cast.** Our own nim-serialization format (`JmapJson`, reader `JmapReader` holding a `JsonLexer` plus budget, path and failures) is entered from a `func` under `{.push raises: [], noSideEffect.}`. Budget in through `init`'s forwarded parameter; bytes counted and item failures out through a carrier record. `Json.decode` with a carrier hook also compiles, but a run-time budget cannot get in |
| 2 | **The count by `sizeof` and string length is not a bound.** Measured peak is 6.9× the count on realistic emails (two `Table`s per email cost 2 KiB each), and 1.8–2.0× on bare arrays (growth). A count by capacity, charged before each allocation, with growth done by the reader, **is** a bound: peak requested octets equal the count to within 150 octets on all four inputs. It needs one Nim internal restated (`std/tables`' growth rule) |
| 3 | **Works.** Offsets are exact; a typed decode from the slice allocates 102 octets for a 1 MiB slice; the skip allocates nothing. Every lexer limit applies while skipping, and escape checks cannot be configured off |
| 4 | **A delivers the neighbours in (i)–(vi); B (same reader) only in (v).** Neither gets past (vii) with the library's skipper: a lone surrogate, a raw control character or any other lexical fault inside one entity fails the response. Only a scanner of our own gets past them. A third mechanism, B2 (one pass, rewind and skip on failure), recovers exactly what A does at 1.03× the cost of a plain decode, against A's 1.44× |
| 5 | Typed: 1.5 to 2 frames per JSON nesting level; library skip: 2; our scanner: 0. At the default depth limit of 512, about 1,050 of 2,000 frames |
| 6 | The library is **not** stricter than `std/json` everywhere: under every flag set it accepts trailing data after the value, reads `1e2` as `1`, and turns `\udc00` and `\ud800\u0041` into ill-formed UTF-8. No flag set accepts leading zeros, a BOM, or raw control characters in strings, all of which `std/json` accepts today |
| 7 | Works: absent, `null` and wrong-kind all give none; a three-state type keeps absent, `null` and value apart; unknown members are skipped |
| 8 | Ten more `Uninit` sites in `json_serialization` (three files), no other package, no other warning class. **The Q1 reader needs none of them**: it compiles against the S7 lock as it stands |
| 9 | Only a span of the original octets is byte-exact (12 of 12 cases; `parseAsString` 8 of 12). The lexer's own string sink emits invalid JSON for a string holding `\"` |

Three things that were not asked and matter:

- **The library's typed number reads are wrong for exponents.** `1e2`
  decodes to the integer `1` and to the float `1.0` (Q6). Phase 2 must
  read numbers through its own code, or the fork must fix it.
- **The Q1 reader's failure paths leak nothing** on Nim 2.2.14: 23,101
  malformed inputs through three mechanisms, zero octets left live. S6's
  two leak classes are reached only through procs that return a value
  through `result`; reading in place through the lexer avoids both.
- **`std/unicode.validateUtf8` is not a UTF-8 validator** in the RFC 3629
  sense: it accepts encoded surrogates, overlong forms and values above
  U+10FFFF. §6.5's string hook needs a strict one.

---

## Q1. A reader that carries context, entered purely

**Question.** A decode entry point that is a `func` in a `{.push raises:
[], noSideEffect.}` module, returning `Result[T, DecodeError]`, whose
decoding procs read and update a memory budget, a JSON path and a list of
item-level failures, with no project-side `noSideEffect` cast.

**Answer.** Variant (a) works. `serializationFormat JmapJson` and
`JmapJson.setReader JmapReader` register a reader of our own: an object
holding json-serialization's `JsonLexer` beside the limits, the remaining
budget, a path buffer and the failure list. Its `readValue` overloads are
`proc`s in a hook module (`{.push raises: [].}`); they drive the lexer
directly (`tokKind`, `scanString`, `scanNumber`, `scanBool`, `scanNull`,
`scanValue`, and the `parseObjectImpl` and `parseArrayImpl` templates
with our own error action). The pure module calls
`JmapJson.decode(body, Decoded[T], limits)`. The budget and limits get
**in** because nim-serialization forwards `decode`'s extra parameters to
the reader's `init`, which is a `mixin`: ours is
`init(T: type JmapReader, stream: InputStream, limits: Limits)`. Bytes
counted and item failures get **out** in the carrier `Decoded[T]`, whose
own `readValue` reads `T`, checks for trailing data and copies the
reader's counters into itself, because `decode` returns only the record.
A failure leaves as a `JmapReadError` (of `SerializationError`) carrying
the violation, the path and the offset, which the `func` turns into a
`DecodeError` with a `dkLimit` or `dkProtocol` kind. The path costs no
allocation per step: it is one string, appended to on the way in and
truncated on the way out.

The reader never uses `JsonReader`, and so needs none of
json-serialization's reader-level procs; the lexer reports by a sticky
`err` field, not by raising, which makes one `failLex` proc the single
place where a lexer error becomes a typed violation. Fact 1 of the brief
is confirmed: `JsonReader` has one field and `sizeof(JsonReader[Json]) ==
sizeof(JsonLexer)`.

Variant (b) also compiles: `Json.decode` with a carrier whose hook builds
a context and calls explicit `read(r, ctx, v)` procs. But the context is
born inside the hook, and nothing reaches the hook except the reader (no
slot) and the record (reset to its default before the hook runs). The
budget can therefore only be a compile-time value, here a `static int`
parameter of the carrier type. A run-time budget would have to be hidden
in one of `JsonReaderConf`'s seven limit fields, all of which are in use
(*inferred* from the source; not tried). Variant (c), a fork patch, is
not needed. For the record, the patch that would make (b) work is one
field on `JsonReader` and one `init` overload that fills it (*inferred*).

Purity holds for the same reason S7 found, and no other: nim-serialization
wraps reader construction and the read in its own `{.noSideEffect.}:`
block. Two controls show the check is live.

**Evidence.**

| Row | Result |
|---|---|
| `q1a_decodes` (3 emails, 1,650 octets, through `func decodeBody`) | PASS: counted 2,190 octets |
| `q1a_budget_exact_passes` / `q1a_budget_minus_one_is_limit` | PASS: a budget of 2,190 decodes; 2,189 gives `dkLimit`, `vMemoryBudget`, at `/notFound/0`, offset 1,646 |
| `q1a_path_reported` | PASS: `/list/1/to/1/email`, `vWrongKind`, offset 715 |
| `q1a_item_failures_out` | PASS: one `ItemFailure` (index 1, id `x`) in the carrier, two entities delivered |
| `q1a_red_tiny_budget_rejected` (RED: a budget of 10) | PASS: `dkLimit`. A reader that ignored the budget would decode |
| `t_q1_s7`: the same five rows against the S7 lock's packages | PASS: the reader reaches none of Q8's sites |
| `control_c_purity_hook`: a reader called from a `func` under the L2 header | PASS: **does not compile**, `'bad' can have side effects` |
| `control_c_purity_direct`: the same decode written out without `decode` (`unsafeMemoryInput`, `JmapReader.init`, `readValue` inside a `func`) | PASS: **does not compile**, `'direct' can have side effects`. Upstream's block is the only door |
| `hygiene_no_casts` (grep of `jmapreader`, `jmapdecode`, `jsonctx`, `jsonctxdecode`, `model` for `{.cast`, `noSideEffect.}:`, `warning[`, `hint[`) | PASS: none |
| `q1b_decodes`, `q1b_static_budget_refuses` | PASS: (b) decodes (counted 74) and a `static` budget of 50 refuses at `/to` |
| `q1b_reader_has_no_context_slot` | PASS: 1 field; `sizeof` 104 = `sizeof(JsonLexer)` 104 |
| Leaks on failure (`t_leak`, requested-octet shim) | Q1 reader, records read in place: 0 octets in both cases. The same record through nim-serialization's `fieldReadersTable`: 0 when the failure follows two stored strings, **109** when it comes inside a string. json-serialization's own reader: 0 and **109** (control: the method sees S6's finding 2) |
| `leak_sweep_prefixes_and_substitutions`: every prefix of the 1,650-octet body, then every octet replaced by each of 13 hostile values, through plain decode, B2 and A | PASS: 23,101 inputs × 3; 35,473 decodes succeeded, the rest failed cleanly; **0 leaked, no Defect** |

**Recipe** (condensed from `jmapreader.nim` and `jmapdecode.nim`).

```nim
# jmapreader.nim: hook module
{.push raises: [].}
{.experimental: "strictCaseObjects".}
import serialization
import json_serialization/[lexer, types]

type
  JmapReader* = object
    lex*: JsonLexer
    limits*: Limits          # flags, typed conf, skip conf, budget, ...
    remaining*: int
    path*: string            # "/list/3/to/0/email": appended, then truncated
    failures*: seq[ItemFailure]
  JmapReadError* = object of SerializationError
    violation*: Violation
    path*: string
    offset*: int
  Decoded*[T] = object       # the carrier
    value*: T
    counted*, peakCounted*: int
    failures*: seq[ItemFailure]

serializationFormat JmapJson
JmapJson.setReader JmapReader
{.pragma: rd, raises: [IOError, JmapReadError].}

proc init*(T: type JmapReader, stream: InputStream, limits: Limits): T =
  T(lex: JsonLexer.init(stream, limits.flags, limits.conf), limits: limits,
    remaining: limits.memoryBudget, ...)

proc failLex(r: JmapReader) {.noreturn, raises: [JmapReadError].} =
  r.fail(violationOf(r.lex.err), $r.lex.err)   # the lexer's error is sticky

proc readString*(r: var JmapReader, v: var string) {.rd.} =
  if r.kind() != JsonValueKind.String: r.fail(vWrongKind, "string expected")
  ...                                   # see Q2 for the two accountings
  r.lex.scanString(v, lim)              # into `v`, never through a `result`
  if r.lex.isErr: r.failLex()
  if not isStrictUtf8(v): r.fail(vInvalidUtf8, "invalid UTF-8")

proc readValue*[T](r: var JmapReader, v: var seq[T]) {.rd.} =
  mixin readValue
  if r.kind() != JsonValueKind.Array: r.fail(vWrongKind, "array expected")
  parseArrayImpl(r.lex, idx): discard
  do: discard
  do: discard
  do:
    r.appendSlot(v)                     # charges first, then grows
    r.withIndex(idx): readValue(r, v[v.high])
  do: r.failLex()                       # error action: ours, and noreturn

proc readRecord*[T: object](r: var JmapReader, v: var T) {.rd.} =
  ...
  parseObjectImpl(r.lex, false): ...
  do:                                   # key action
    r.keyBuf.setLen(0); r.lex.scanString(r.keyBuf, 256)
  do:                                   # value action
    var matched = false
    var bit = 1'u64
    for name, field in fieldPairs(v):   # unrolled; every member read in place
      if not matched and r.keyBuf == name:
        matched = true
        if (seen and bit) != 0'u64: r.fail(vDuplicateField, "duplicate member")
        seen = seen or bit
        r.withField(name): readValue(r, field)
      bit = bit shl 1
    if not matched: r.skipValue()
  do: r.failLex()
  # then: every member whose type is not Opt or Tri must be in `seen`

proc readValue*[T](r: var JmapReader, v: var Decoded[T]) {.rd.} =
  mixin readValue
  readValue(r, v.value)
  r.expectEnd()                         # the library does not check (Q6)
  v.counted = r.limits.memoryBudget - r.remaining
  v.failures = move(r.failures)
```

```nim
# jmapdecode.nim: the L2 header, verbatim
{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

func decodeBody*[T](body: openArray[char], limits: Limits):
    Result[Decoded[T], DecodeError] =
  try:
    let v = JmapJson.decode(body, Decoded[T], limits)  # bound first (S6)
    ok(v)
  except JmapReadError as e:
    err(toDecodeError(e))
  except SerializationError as e:
    err(DecodeError(kind: dkProtocol, violation: vSyntax, detail: e.msg, ...))
```

**Open items.**
- `decode` forwards its parameters by `typeof`, so `Limits` is passed by
  value into the reader on every call. It is 144 octets (the reader
  itself is 312); mechanism A pays it per entity (Q4).
- Member names are scanned with a fixed limit of 256 octets into a reused
  buffer. A longer name fails the object (`vStringTooLong`). Phase 2
  should decide whether an over-long unknown name is skipped instead; that
  needs the rewind of Q2 or our scanner.
- Member lookup is a linear chain of string comparisons per key. Fine for
  the probe; a generator (S3) can emit a `case` on the key.
- `readRecord` covers plain objects. Case objects need a reader each, as
  with the library.
- The path records where a failure was detected. For a missing member it
  names the member; for a lexer error inside a skipped value it names the
  enclosing member only.

---

## Q2. Exact memory accounting

**Question.** Count each string by its length and each element or table
entry by `sizeof`, refuse before the budget would be exceeded, and compare
the count with measured peak heap growth on three inputs. What does the
count miss, can it be made a true upper bound, and is "abort before
exceeding" real for seq growth?

**Answer.** The count as doc 18 §6.6 describes it (`acSimple` in the
probe) is exact against itself and wrong against the heap. It is a
budget on a number the reader computes: a budget equal to the count
decodes, one octet less is `dkLimit`. But the heap peaked at 6.9× the
count on the email input, 1.8× on the zeros and 2.0× on the empty
objects. "Abort before exceeding" is not real for it: with half the
budget, the heap had reached 1.8 to 6.9 times the budget by the time the
reader refused.

What the count misses, largest first:

1. **`Table` storage.** A default-initialised `Table[string, bool]`
   allocates 64 slots of 32 octets on its first insert: 2,086 octets
   requested for one entry the count puts at 42. Two such maps per email
   are about 83% of the email input's peak (arithmetic: 9,576 × 2 × 2,086
   of 48,329,449).
2. **Growth.** `seq` capacity doubles up to 32,767 elements and grows by
   half after that, so the payload is up to 2× the length when the decode
   ends, and old and new payloads coexist while an allocator copies:
   up to 3× the final length for a moment. The same holds for a string
   built from escapes, and for a table when it rehashes.
3. **Per-allocation overhead.** Each string and seq payload carries an
   8-octet capacity word (a string also a NUL). glibc then rounds every
   block to 16 octets with an 8-octet header and a 32-octet minimum:
   16–18% on the email input. A host allocator's overhead is unknowable.
4. **Fixed cost**: the stream object, the path and key buffers and one
   exception; 72 octets for a decode of `0`, bounded by a constant.
5. **Not counted by design**: the body itself, which is live throughout.

The count can be made a true upper bound on **requested** octets
(`acBounded` in the probe), by charging capacity, not length, and always
before the allocation:

- **seq**: the reader grows the payload itself (new payload of twice the
  capacity, elements moved, old one freed), charging the new payload
  before allocating it and refunding the old one after. Old and new are
  both paid for while both exist.
- **string**: scanned twice. First into a `JsonVoid` sink, which
  allocates nothing and gives the escaped length; then the stream is
  rewound, the string allocated once at that length (charged first) and
  scanned again into it. The decoded form is never longer than the
  escaped one, so it never grows.
- **Table**: created with `initTable(1)` (8 slots, not 64) on the first
  entry; before each insert the reader applies `std/tables`' own rehash
  rule to know whether the table is about to double, and charges old plus
  new. This is the one place that restates a Nim internal
  (`hashcommon.nim`: `mustRehash`, `slotsNeeded`, growth factor 2).

With that, on all four inputs the measured peak of requested octets,
counting a `realloc` as a copy, exceeded the reader's peak charge by 89
to 148 octets, and a decode refused at half the budget had never
requested more than the budget plus 395 octets. The cost: the bound is a
bigger number (2.0× the simple count on emails, 1.5× to 1.9× on bare
arrays, because the transient second copy is now paid for), strings are scanned
twice (1.53× CPU on a strings-only input, 1.07× on integers), and the
rewind relies on faststreams' unsafe memory input having one span with
public fields. On the email input the bounded reader is nevertheless
**faster** than the simple one (0.81×) and peaks at a third of the heap,
because its tables start at 8 slots (*inferred* as the cause; the heap
difference is measured).

No count bounds the allocator's own overhead. The budget is a budget on
octets requested from the allocator, which is the only quantity the
library controls, and the header should say so.

**Evidence.** Method: `-d:useMalloc`, `--mm:arc`, with a counting
allocator compiled into the test (`memshim.c`) and put in front of libc
by the linker's `--wrap=malloc,calloc,realloc,free`; no `LD_PRELOAD`. Two
builds: *requested* (`-DSHIM_HEADER`: each block carries its requested
size in a 16-octet prefix, so the octets asked for are counted exactly;
`realloc` is counted both as growing in place and as a copy) and *glibc*
(untouched blocks; `malloc_usable_size` plus one size word per live
block). Controls: a 100,000-element `seq[int64]` reads as 800,008 octets
requested, 802,808 from glibc, and live returns to the base afterwards.
Growth is peak minus live at the start of the decode, so the body is
excluded. `sizeof`: `Email` 208, `EmailAddress` 40, `Loose` (three
optional members) 64, `Table[string, bool]` 24, one table slot 32.

Simple count (`acSimple`):

| Input | Input octets | Counted | Peak requested (in-place `realloc`) | Peak requested (copying `realloc`) | Peak, glibc | Peak ÷ counted | Peak ÷ input |
|---|---|---|---|---|---|---|---|
| 9,576 emails in `list`, as `PlainGet[Email]` | 5,242,909 | 6,975,094 | 48,329,449 | 48,329,449 | 50,830,888 | **6.93×** (7.29× glibc) | 9.22× (9.70×) |
| `[0,0,…]`, 524,288 zeros, as `seq[int64]` | 1,048,577 | 4,194,304 | 4,479,073 | 7,465,065 | 4,479,104 | 1.07× to **1.78×** | 4.27× to 7.12× |
| `[{},{},…]`, 209,715 objects, as `seq[Loose]` | 629,146 | 13,421,760 | 15,925,345 | 26,542,185 | 15,925,376 | 1.19× to **1.98×** | 25.3× to 42.2× |
| the same, as `seq[Table[string, bool]]` | 629,146 | 5,033,160 | 5,972,065 | 9,953,385 | 5,972,096 | 1.19× to 1.98× | 9.49× to 15.8× |

| Check, `acSimple` | Result |
|---|---|
| budget = counted decodes; counted − 1 is `dkLimit` (all four inputs, both builds) | PASS |
| RED `red_simple_count_is_not_a_bound`: peak (copying) > counted + 4,096, and peak at a half-budget refusal > the budget | PASS on all four: the simple count is shown **not** to be a bound |
| Heap peak when refused at half the budget, ÷ the budget | emails 6.93×; zeros 2.37× (1.42× glibc); `Loose` 1.76× (1.05× glibc) |
| One-entry `Table[string, bool]` | counted 42; held 2,086 requested, 2,128 glibc |
| no leak after success, and after a refused decode | PASS: 0 octets, all inputs |

Bounded count (`acBounded`):

| Input | Counted at the end | Peak charge | Peak requested (copying `realloc`) | Excess over the charge | Peak, glibc | Peak charge ÷ input |
|---|---|---|---|---|---|---|
| emails | 14,008,917 | 14,179,574 | 14,179,722 | 148 | 16,506,464 (1.16×) | 2.70× |
| zeros | 4,194,312 | 6,291,472 | 6,291,561 | 89 | 6,291,600 | 6.00× |
| `[{},…]` as `seq[Loose]` | 16,777,224 | 25,165,840 | 25,165,929 | 89 | 25,165,968 | **40.0×** |
| `[{},…]` as `seq[Table]` | 6,291,464 | 9,437,200 | 9,437,289 | 89 | 9,437,328 | 15.0× |

| Check, `acBounded` (requested build) | Result |
|---|---|
| `bound_holds`: peak (copying) ≤ peak charge + 4,096 | PASS on all four |
| `abort_before_exceeding`: peak at a half-budget refusal ≤ budget + 4,096 | PASS on all four (emails: 7,090,182 against a budget of 7,089,787) |
| budget = peak charge decodes; − 1 is `dkLimit` | PASS |
| One-entry `Table[string, bool]` | counted 283; held 295 requested, 336 glibc |
| Cost, release, CPU, best of 15: 200,000 strings of 100 octets | 23.2 ms simple, 35.6 ms bounded (**1.53×**) |
| … 2,000,001 zeros | 46.8 ms, 49.9 ms (1.07×) |
| … 100,000 emails (52.7 MiB) | 210.1 ms and 494.2 MiB simple; 169.9 ms and 156.5 MiB bounded (0.81×, 0.32×) |

The amplification of an input is not a constant. For a record whose
members may all be absent, `{},` is three octets and one element is
`sizeof(T)`: 64 octets gave 40× here at the peak. `Email` is 208 octets,
so a `/get` with a narrow `properties` list, where every member is
optional, would give about 130× by the same arithmetic (*inferred*). Doc
18 §8's 16× for the same input corresponds to a record of about 48
octets (*inferred* from 9 MiB over 209,715 elements).

**Recipe** (the bounded accounting, condensed).

```nim
proc charge*(r: var JmapReader, n: int) {.raises: [JmapReadError].} =
  if n > r.remaining: r.fail(vMemoryBudget, "memory budget exhausted")
  r.remaining -= n
  if r.remaining < r.lowWater: r.lowWater = r.remaining   # peak charge

proc appendSlot[T](r: var JmapReader, v: var seq[T]) {.raises: [JmapReadError].} =
  let oldCap = v.capacity
  if v.len == oldCap:
    let newCap = if oldCap == 0: 1 else: oldCap * 2
    r.charge(newCap * sizeof(T) + seqHeader)        # before the allocation
    var grown = newSeqOfCap[T](newCap)
    for x in v.mitems: grown.add move(x)
    v = move(grown)                                 # frees the old payload
    if oldCap > 0: r.refund(oldCap * sizeof(T) + seqHeader)
  v.setLen(v.len + 1)

# a string: measure into nothing, rewind, allocate once, scan again
let start = r.pos
var sink = JsonVoid()
r.lex.scanString(sink, r.limits.conf.stringLengthLimit)
if r.lex.isErr: r.failLex()
let raw = r.pos - start - 2
if raw > 0:
  r.charge(raw + strHeader)
  r.rewindTo(start)
  v = newStringOfCap(raw)
  r.lex.scanString(v, 0)

# a table: std/tables' rule, restated
if slots == 0:
  slots = 8; r.charge(slots * slot + seqHeader)
  v = initTable[string, T](1); v[key] = val
elif slots < v.len + v.len div 2 or slots - v.len < 4:
  r.charge(2 * slots * slot + seqHeader); v[key] = val
  r.refund(slots * slot + seqHeader); slots = 2 * slots
else: v[key] = val

proc rewindTo(r: var JmapReader, absolute: int) =   # unsafe memory input only
  let s = r.lex.stream
  s.span.startAddr = offset(s.span.endAddr, -(s.spanEndPos - (absolute - r.limits.baseOffset)))
```

**Open items.**
- The owner's call: keep §6.6's wording ("exact … no calibration of Nim
  internals") and accept that it bounds a model, or adopt the capacity
  count and say "an upper bound on octets requested". The second needs
  either the restated `std/tables` rule (with a test that fails closed
  when Nim changes it, as `bound_holds` does) or a container of our own
  for the small maps (`mailboxIds`, `keywords`), which would also end the
  2 KiB-per-map cost. *Inferred:* a sorted `seq` of pairs suits maps of a
  handful of entries.
- Whatever the count, a `Table` read by the phase 2 decoder should be
  created with `initTable(1)` or sized from a first pass. That alone
  takes the email input from 9.2× to about 2.7× of its size.
- A third route was not tried: enforce the budget inside the allocator
  trampolines of `jmc_runtime.c`, which see every request. It would be
  exact with no model at all, but the hook table has no size on `free`
  (D9), so the trampoline would need a size prefix per block.
- `ItemFailure` entries are charged (64 octets plus the path). An input
  of nothing but failing entities is therefore bounded too. Exceptions
  are not charged: one at a time, each with a copy of the path.
- The lexer has one `arrayElementsLimit` for every array. A list cap
  (`maxObjectsInGet`) and an inner-array cap need different numbers, so
  the reader must count the outer list itself (Q4's `Entity` test set
  the limit to 20 and had to keep `list` under it).

---

## Q3. Zero-copy deferred arguments

**Question.** Record, for each invocation of a response, its name, call
id and the byte offsets of its arguments in the original body, without
copying them; then decode a typed value from that slice without copying
it. Are the offsets exact? Do the reader's limits apply during the skip?
Does the skip allocate?

**Answer.** Yes on all counts. A `Span` reader calls `tokKind` (which
leaves the stream on the value's first octet), takes `lex.stream.pos`,
skips with `scanValue` into a `JsonVoid`, and takes the position again.
For faststreams' unsafe memory input the position is exact: `[a, b)` is
the arguments value with no surrounding whitespace, through strings that
hold `]`, `}` and `\"`, and through nested structures. The
typed decode is `JmapJson.decode(body.toOpenArray(a, b - 1), …)`:
nim-serialization has an `openArray[char]` overload, and faststreams
points a stream at the slice. Errors inside a slice report offsets in the
body, by a base offset carried in `Limits`.

Every lexer limit applies while skipping (string length, depth, array
size, object size, number digits), from whatever `JsonReaderConf` is in
force at that moment; `lex.conf` is a public field, so the probe swaps in
a separate *skip configuration* for the duration of a skip. Escape
checks are not configurable: a lone high surrogate, a raw control
character and an unknown escape fail the skip under every configuration.
The digit limits have no "unlimited" value: a limit of 0 refuses `12`
(found by the 100,000-entity run, whose `size` members have several
digits; the first skip configuration had zeros there).

**Evidence** (`t_q3`, requested-octet shim).

| Row | Result |
|---|---|
| `q3_names_and_ids` | PASS: `Email/get`, `c0`; `Mailbox/get`, `c1` |
| `q3_offsets_exact_0`, `_1`: `body[a ..< b]` equals the arguments text the body was built from | PASS: `[43,126)` and `[156,238)`, with tabs, CR LF and spaces around both |
| `q3_created_ids_span` (an `Opt[Span]` member) | PASS |
| RED `q3_red_shifted_span_differs`: the span moved by one octet | PASS: the comparison fails, as it must |
| `q3_typed_from_slice` | PASS: `list[0].id` is `a]}"x` |
| `q3_slice_error_offset_is_absolute` | PASS: `vMissingField` at offset 126, the slice's last octet in the body |
| `q3_slice_decode_does_not_copy`: a record of one integer from a 1,048,618-octet slice | PASS: heap peak **102 octets** |
| RED `q3_red_copying_slice_is_seen`: the same from `body[a ..< b]` | PASS: heap peak 1,048,729 |
| `q3_skip_allocates_nothing`: the envelope with arguments of 1 KiB and of 1 MiB | PASS: 13 allocator calls and a 311-octet peak **both times** (the envelope's own strings and seq) |
| `q3_skip_enforces_string_limit` / `_depth_limit` / `_array_limit` / `_object_limit` (each set in the skip configuration only) | PASS ×4: `vStringTooLong`, `vTooDeep`, `vTooManyElements`, `vTooManyMembers`, each at `/methodResponses/n/1` |
| `q3_skip_structural_conf_passes` (control: depth 512, nothing else) | PASS |
| `q3_digit_limit_zero_is_not_unlimited` | PASS: `integerDigitsLimit = 0` refuses `12` |
| `q3_skip_rejects_lone_surrogate` (`{"x":"\ud800"}` as arguments) | PASS: the response fails, `vSyntax` |
| `q3_structural_skipper_passes_lone_surrogate` (our scanner) | PASS: located, byte-exact |

**Recipe.**

```nim
type
  Span* = object
    a*, b*: int                         # [a, b) in the body
  RawInvocation* = object
    name*: string
    arguments*: Span
    callId*: string

proc readValue*(r: var JmapReader, v: var Span) {.rd.} =
  discard r.kind()                      # nonws: now on the first octet
  let a = r.pos
  r.skipValue()
  v = Span(a: a, b: r.pos)

proc skipLibrary(r: var JmapReader) {.rd.} =
  let saved = r.lex.conf
  r.lex.conf = r.limits.skipConf        # depth only; digit limits int.high
  var sink = JsonVoid()
  r.lex.scanValue(sink)
  if r.lex.isErr: r.failLex()
  r.lex.conf = saved

func decodeSlice*[T](body: openArray[char], span: Span, limits: Limits):
    Result[Decoded[T], DecodeError] =
  var sliceLimits = limits
  sliceLimits.baseOffset = span.a
  decodeBody[T](body.toOpenArray(span.a, span.b - 1), sliceLimits)
```

**Open items.**
- The body must outlive every `Span` and every slice decode; the type
  does not say so. A phase 2 `Span` should be tied to its response object.
- Each slice decode allocates one stream object (about 100 octets, freed
  on return).

---

## Q4. Per-entity recovery

**Question.** For `{"state":…,"list":[e0…e9],"notFound":[]}` with one bad
entity, which mechanism delivers the other nine: A (a skip pass records
each entity's span, then a fresh reader per entity) or B (one pass, catch
at the entity, carry on with the same reader)? Seven kinds of badness.
And what does A cost?

**Answer.** A delivers the nine in cases (i) to (vi), provided its skip
pass runs under a *structural* configuration (depth only). Under the
typed limits the skip pass itself fails on (iii), (iv) and (vi), and the
whole response with it. A fails the whole response on (vii), under any
configuration: the lexer checks escapes while it skips, so a lone
surrogate, a raw control character, an unknown escape, or text that is
not JSON inside one entity is a fault of the response. Truncation is a
whole-response failure in every mechanism, as it should be.

B as briefed delivers the nine only in (v), where the failure is noticed
after the entity's closing brace (and without the entity's id, which
it has no way to go back for). In every other case the stream is left
part-way through the entity: clearing the sticky `lex.err` lets the
array loop go on, and it meets the entity's remains and fails
(`vSyntax` at `/list`). The lexer's depth counter is private and stays
raised after an error, and there is no way to resume inside a string.

A third mechanism, **B2**, came out of the same two facts and does as
well as A: one typed pass; on an entity's failure, rewind the stream to
the entity's first octet (Q2's `rewindTo`), replace the lexer with a new
one over the same stream (the only way to clear its depth counter), read
the `id` alone, rewind again, skip the entity whole under the structural
configuration, replace the lexer again, and carry on in the library's own
array loop, whose local state was never left. B2 recovers exactly the
cases A recovers and pays nothing until an entity fails.

To get past (vii) the skip must not look inside strings. The probe's own
scanner (30 lines; bracket depth and string boundaries only; a counter,
not recursion) recovers every case in both A and B2, deep nesting beyond
the skip limit included. Its price: it does not check that a failed
entity is JSON at all, so `{"id":"E4",oops}` becomes an item failure
where the library's skipper fails the response.

What bounds the skip pass: memory, nothing to bound, since it allocates
nothing (Q3) beyond A's 16-octet `Span` per entity, which is charged to
the budget; stack, the skip configuration's depth limit times two frames
(Q5), or nothing with our scanner.

The failed entity's `id` is recovered by a second, lenient read of that
entity alone: an object reader that takes a string `id` member wherever
it sits and skips everything else. It finds the id before or after the
bad member. It finds none when the id is itself the fault (iii′), or
when the entity is not well-formed enough to walk (xi).

Cost, 100,000 emails, release: A is **1.44×** the CPU of a plain typed
decode (its first pass alone is 0.36×; the rest is a stream, a reader
and a `Limits` copy per entity), and its peak heap is 3% **lower**,
because the list is allocated once at its final size. B2 is 1.03×. With
1% of entities failing, neither changes measurably.

**Evidence** (`t_q4`; the matrix is compared with `q4_expected.txt` and
the run fails on any difference). Typed limits: strings 1,000 octets,
depth 16, arrays 20. Skip limits: depth 512 only. "9 + item" means nine
entities delivered and one `ItemFailure` with the violation and the id
shown; `notFound` was delivered in every such row.

| Case (entity 4 of 10) | A, library skip, structural limits | A, library skip, typed limits | A, our scanner | B, same reader | B2, rewind, library skip | B2, rewind, our scanner |
|---|---|---|---|---|---|---|
| (0) all ten good | 10 | 10 | 10 | 10 | 10 | 10 |
| (i) wrong JSON type for a required member | 9 + item (wrongKind, id E4) | 9 + item (wrongKind, id E4) | 9 + item (wrongKind, id E4) | **whole response** (syntax) | 9 + item (wrongKind, id E4) | 9 + item (wrongKind, id E4) |
| (ii) raw invalid UTF-8 in a string | 9 + item (invalidUtf8, id E4) | 9 + item (invalidUtf8, id E4) | 9 + item (invalidUtf8, id E4) | **whole response** (syntax) | 9 + item (invalidUtf8, id E4) | 9 + item (invalidUtf8, id E4) |
| (iii) string over the string limit | 9 + item (stringTooLong, id E4) | **whole response** (stringTooLong) | 9 + item (stringTooLong, id E4) | **whole response** (syntax) | 9 + item (stringTooLong, id E4) | 9 + item (stringTooLong, id E4) |
| (iv) nesting over the typed depth limit (40 > 16) | 9 + item (tooDeep, id E4) | **whole response** (tooDeep) | 9 + item (tooDeep, id E4) | **whole response** (syntax) | 9 + item (tooDeep, id E4) | 9 + item (tooDeep, id E4) |
| (iv') nesting over the skip depth limit too (600 > 512) | **whole response** (tooDeep) | **whole response** (tooDeep) | 9 + item (tooDeep, id E4) | **whole response** (syntax) | **whole response** (tooDeep) | 9 + item (tooDeep, id E4) |
| (v) required member missing | 9 + item (missingField, id E4) | 9 + item (missingField, id E4) | 9 + item (missingField, id E4) | 9 + item (missingField, id none) | 9 + item (missingField, id E4) | 9 + item (missingField, id E4) |
| (vi) array over the array limit (50 > 20) | 9 + item (tooManyElements, id E4) | **whole response** (tooManyElements) | 9 + item (tooManyElements, id E4) | **whole response** (syntax) | 9 + item (tooManyElements, id E4) | 9 + item (tooManyElements, id E4) |
| (vii) escaped lone surrogate | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id E4) | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id E4) |
| (vii') lone surrogate, id after it | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id E4) | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id E4) |
| (i') wrong type, id after it | 9 + item (wrongKind, id E4) | 9 + item (wrongKind, id E4) | 9 + item (wrongKind, id E4) | **whole response** (syntax) | 9 + item (wrongKind, id E4) | 9 + item (wrongKind, id E4) |
| (iii') the id itself over the string limit | 9 + item (stringTooLong, id none) | **whole response** (stringTooLong) | 9 + item (stringTooLong, id none) | **whole response** (syntax) | 9 + item (stringTooLong, id none) | 9 + item (stringTooLong, id none) |
| (ix) raw control character in a string | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id E4) | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id E4) |
| (x) unknown member holding a 2000-octet string | 10 | **whole response** (stringTooLong) | 10 | 10 | 10 | 10 |
| (xi) not JSON inside the entity: {"id":"E4",oops} | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id none) | **whole response** (syntax) | **whole response** (syntax) | 9 + item (syntax, id none) |
| (viii) body truncated inside entity 4 | **whole response** (syntax) | **whole response** (syntax) | **whole response** (syntax) | **whole response** (syntax) | **whole response** (syntax) | **whole response** (syntax) |

Cost (`t_perf`, `-d:release -d:useMalloc`, glibc shim, CPU time, best of
15; bounded accounting throughout so that table storage does not drown
the differences; three earlier quiet runs agreed within 5%):

| 100,000 emails, 52.7 MiB | CPU | × plain | Peak heap | × input |
|---|---|---|---|---|
| plain typed decode, no recovery | 169.9 ms | 1.00 | 156.5 MiB | 2.97 |
| **B2**: one pass, rewind on failure | 175.0 ms | **1.03** | 156.5 MiB | 2.97 |
| B2 with our scanner | 180.1 ms | 1.06 | 156.5 MiB | 2.97 |
| A, pass one alone (library skip) | 61.2 ms | 0.36 | 3.0 MiB | 0.06 |
| A, pass one alone (our scanner) | 95.8 ms | 0.56 | 3.0 MiB | 0.06 |
| **A**: skip pass + reader per entity | 244.7 ms | **1.44** | 152.3 MiB | 2.89 |
| A with our scanner | 274.7 ms | 1.62 | 152.3 MiB | 2.89 |
| `std/json` `parseJson`, tree only, nothing typed | 359.9 ms | 2.12 | 604.8 MiB | 11.48 |
| *1,000 of the 100,000 bad (`size` a string)* | | | | |
| B2 | 171.5 ms | 1.01 | 155.3 MiB | 2.95 |
| A | 244.0 ms | 1.44 | 151.1 MiB | 2.87 |

Both recovering mechanisms delivered 99,000 entities and 1,000 item
failures on the second input; `leak_b2_with_100_failed_entities` and
`leak_a_with_100_failed_entities` are 0 octets.

**Recipe** (B2, condensed; A is `decodeGetA` in `jmapdecode.nim`).

```nim
proc readValue*[T](r: var JmapReader, v: var ItemList[T]) {.rd.} =
  mixin readValue
  if r.kind() != JsonValueKind.Array: r.fail(vWrongKind, "array expected")
  parseArrayImpl(r.lex, idx): discard
  do: discard
  do: discard
  do:
    discard r.kind()
    let start = r.pos                    # the entity's first octet
    let mark = r.path.len
    let budget = r.remaining
    var item = default(T)
    var failure = Opt.none(ItemFailure)
    try:
      r.withIndex(idx): readValue(r, item)
    except JmapReadError as e:
      failure = Opt.some(ItemFailure(index: idx, violation: e.violation,
                                     path: e.path, offset: e.offset, ...))
    if failure.isSome:
      var f = failure.get()
      r.path.setLen(mark)
      r.remaining = budget               # the half-built item is dropped
      r.rewindTo(start); r.relex(skipConf)
      try: r.idOf(f.id)                  # a string `id`, wherever it is
      except JmapReadError: f.id = Opt.none(string)
      r.rewindTo(start); r.relex(skipConf)
      r.skipValue()                      # raises: then the response fails
      r.relex(typedConf)                 # depth limits less the list's depth
      ...charge and record f...
    else:
      r.appendSlot(v.items)
      v.items[v.items.high] = move(item)
  do: r.failLex()

proc relex(r: var JmapReader, conf: JsonReaderConf) =
  r.lex = JsonLexer.init(r.lex.stream, r.limits.flags, conf)
```

**Open items.**
- The owner's call between A and B2. A uses only public, intended API
  and gives an exactly-sized list; it costs 1.44×. B2 costs nothing on
  good input and depends on two things the library does not promise: the
  layout of faststreams' unsafe memory input (the rewind) and replacing
  `r.lex` while inside `parseArrayImpl` (the template re-reads `r.lex`
  on every step, so it works; measured, not documented).
- The owner's call on (vii) and its kin: fail the response (library
  skipper), or deliver the neighbours (our scanner) and accept that a
  failed entity is no longer checked to be JSON. D38's examples ("invalid
  UTF-8, a string over budget, an illegal value") are all recovered
  either way; a lone surrogate is arguably the same kind of fault as
  invalid UTF-8, and today it is not recoverable. A fork patch is the
  third route: a flag that makes `scanString` into a `JsonVoid` skip
  escape validation (*inferred*: one condition in `lexer.nim`).
- Our scanner counts brackets without matching their kinds, so `[}` passes
  it. Matching needs a small stack, or a bit per level.
- In B2 the lexer's line and column are lost at each failure. The probe
  reports byte offsets only, so nothing is missing.
- The probe hard-codes the list's depth (2) when it rebuilds the lexer.
  Phase 2 should carry the depth in the reader.
- A violation for an escape fault is `vSyntax` here. D38's item
  diagnostic may want its own name for it.

---

## Q5. Stack frames per nesting level

**Question.** Frames per nesting level, and fixed frames, for a recursive
type through the Q1 reader and for the skip pass, by S6's technique.

**Answer.** A typed recursive record costs three Nim frames per
recursion through a `seq` (`readValue` for the record, `readRecord`,
`readValue` for the seq) and four through an `Opt[seq]`. Each such
recursion is two JSON nesting levels (an object and an array), so the
typed reader costs **1.5 to 2 frames per JSON level**. The library's skip
costs **2 frames per JSON level** (`scanValue` and `scanArray` or
`scanObject`), as does its normalising capture. Our scanner costs none.
Fixed depth from the test's main to the first reader is 8 to 23 frames.

The lexer's depth limit counts JSON levels. At the default 512, the
deepest input any of these paths accepts therefore needs about 1,050
frames (*inferred*: 2 × 512 plus the fixed part), leaving about 950 of
Nim's 2,000 for the caller. Mechanism A is bounded by its skip pass, not
its typed pass.

**Evidence** (`q5.sh`: debug builds with `-d:nimCallDepthLimit=120` and
`=220`; for each mode the first depth at which the run ends with Nim's
`call depth limit reached` message; frames per unit are the difference of
the limits over the difference of the depths). A unit is one `Part` (two
JSON levels) or one array or object (one). Depth limits were set to
unlimited for these runs.

| Mode | First trip at limit 120 | at limit 220 | Frames per unit | Per JSON level | Fixed (about) | Deepest under 2,000 with 200 to spare |
|---|---|---|---|---|---|---|
| `Part` (`subParts: seq[Part]`), plain decode | 37 | 71 | 2.94 (3, *inferred* from the call chain) | 1.47 | 14 | 607 Parts = 1,214 levels |
| `PartO` (`subParts: Opt[seq[PartO]]`) | 28 | 53 | 4.00 | 2.00 | 12 | 447 = 894 levels |
| `Part` inside a recovering list (B2) | 35 | 70 | 2.86 (3) | 1.43 | 23 | 622 = 1,244 levels |
| `Part` through mechanism A | 27 | 52 | 4.00 (the skip pass trips first) | 2.00 | 16 | 446 = 892 levels |
| library skip, nested arrays | 56 | 106 | 2.00 | 2.00 | 10 | 895 levels |
| library skip, nested objects | 55 | 105 | 2.00 | 2.00 | 12 | 894 levels |
| lexer `scanValue` into a string, nested arrays | 57 | 107 | 2.00 | 2.00 | 8 | 896 levels |
| our scanner, nested arrays (control the other way) | none up to 400 | none up to 400 | 0 | 0 | — | unbounded by the stack |

**Recipe.** Per decoder, the budget rule of §6.6 becomes: depth limit ×
2 + 25 ≤ 2,000 − (the frames the caller has already used) − margin. With
a margin of 200 the largest safe depth limit is about 890 JSON levels; the
default of 512 passes with 950 frames to spare. A typed limit well below
the skip limit (the Q4 test used 16 and 512) costs nothing and turns deep
nesting inside one entity into an item failure.

**Open items.**
- The fixed part excludes whatever is above the decode in a real call
  (the C export, the dispatcher). S6 measured about 16 for its harness.
- A record nested directly in a record adds two frames for one JSON level
  as well, but such nesting is bounded by the type, not by the input
  (*inferred*; not measured separately).
- Release builds have no call-depth check (S1b). Frame sizes in octets
  were not measured; the largest frame is `readRecord`'s, which grows
  with the member count because the member chain is unrolled.

---

## Q6. JSON syntax leniency

**Question.** Accept or reject, per input, under three flag sets; a
`std/json` column; and which inputs accepted today no flag set can accept.

**Answer.** The table below adds a fourth flag set, (D), with the two
escape flags, so that "no flag set" covers every flag that loosens the
syntax; and a column for the Q1 reader. Typed targets are `seq[int64]`,
an object with one `int64` member, `float64`, `int64` and `string`.

Inputs `std/json` accepts today that **no flag set accepts**:

- leading zeros (`01`);
- a UTF-8 BOM before the value;
- a raw control character inside a string, TAB included.

(`1.0` for an integer is on the generated list too, but that is the typed
target refusing a fraction, not syntax: `std/json` gives a float node.)

The reverse matters more. Inputs the library **accepts under every flag
set**, strict set (A) included, that it should not:

- **Trailing data.** `[1] x` and `[1] [2]` decode to `[1]`. `decode`
  never looks past the value. `std/json` rejects both. The Q1 reader's
  carrier checks (`vTrailingData`).
- **Exponents without a fraction.** `1e2` decodes to the integer `1` and
  to the float `1.0`; `1e23` to `1.0`. The integer path tests only for a
  fraction; the float path converts only when there is a fraction. The Q1
  reader refuses an exponent on an integer and reads floats through
  `std/parseutils`.
- **Surrogates.** Only a high surrogate *not followed by* `\u` is
  rejected. A lone low surrogate (`\udc00`) is accepted and becomes the
  octets `ED B0 80`; a high surrogate followed by a non-surrogate escape
  (`\ud800\u0041`) is accepted, becomes `ED A0 80`, and the `A` is lost.
  Both results are ill-formed UTF-8. The Q1 reader's strict validation
  rejects them; `std/unicode.validateUtf8` would not.
- **Escapes outside RFC 8259**: `\'`, `\v` and `\0` are accepted and
  decoded (the Q1 reader inherits this from the lexer).
- Integers above 2^53, unless `portableInt` is set.
- Duplicate keys: the last wins, as in `std/json`. The Q1 reader rejects
  a repeated member (RFC 8620 requires I-JSON, and RFC 7493 forbids
  duplicate names) at no cost, from the same bitmask that finds missing
  members.

**Evidence** (`t_q6`; compared with `q6_expected.md`, fails on any
difference). Octets outside printable ASCII are shown as `<HH>`.

| Input | Octets | (A) `{allowUnknownFields}` | (B) A + `trailingComma, allowComments, leadingFraction` | (C) defaults + `allowUnknownFields` | (D) C + `escapeHex, relaxedEscape` | `std/json` `parseJson` | Q1 reader, flags (A) |
|---|---|---|---|---|---|---|---|
| trailing comma in an array | `[1,2,]` | reject | accept `[1, 2]` | accept `[1, 2]` | accept `[1, 2]` | accept `[1,2]` | reject (syntax) |
| trailing comma in an object | `{"a":1,}` | reject | accept `a=1` | accept `a=1` | accept `a=1` | accept `{"a":1}` | reject (syntax) |
| `/* */` comment | `[1,/* c */2]` | reject | accept `[1, 2]` | accept `[1, 2]` | accept `[1, 2]` | accept `[1,2]` | reject (syntax) |
| `//` comment | `[1,// c\n2]` | reject | accept `[1, 2]` | accept `[1, 2]` | accept `[1, 2]` | accept `[1,2]` | reject (syntax) |
| leading fraction `.5` | `.5` | reject | accept `0.5` | accept `0.5` | accept `0.5` | accept `0.5` | reject (syntax) |
| leading plus `+1` | `+1` | reject | reject | accept `1` | accept `1` | reject | reject (syntax) |
| leading zeros `01` | `01` | reject | reject | reject | reject | accept `1` | reject (syntax) |
| UTF-8 BOM before the value | `<EF><BB><BF>[1]` | reject | reject | reject | reject | accept `[1]` | reject (syntax) |
| duplicate keys, scalar | `{"a":1,"a":2}` | accept `a=2` | accept `a=2` | accept `a=2` | accept `a=2` | accept `{"a":2}` | reject (duplicateField) |
| duplicate keys, array member | `{"l":[1],"l":[2]}` | accept `l=[2]` | accept `l=[2]` | accept `l=[2]` | accept `l=[2]` | accept `{"l":[2]}` | reject (duplicateField) |
| trailing garbage after the value | `[1] x` | accept `[1]` | accept `[1]` | accept `[1]` | accept `[1]` | reject | reject (trailingData) |
| two top-level values | `[1] [2]` | accept `[1]` | accept `[1]` | accept `[1]` | accept `[1]` | reject | reject (trailingData) |
| `NaN` | `NaN` | reject | reject | reject | reject | reject | reject (syntax) |
| single-quoted string | `'a'` | reject | reject | reject | reject | reject | reject (syntax) |
| raw invalid UTF-8 in a string | `"<FF><FE>"` | accept octets `FF FE` | accept octets `FF FE` | accept octets `FF FE` | accept octets `FF FE` | accept `"<FF><FE>"` | reject (invalidUtf8) |
| escaped lone high surrogate `\ud800` | `"\ud800"` | reject | reject | reject | reject | reject | reject (syntax) |
| escaped lone low surrogate `\udc00` | `"\udc00"` | accept octets `ED B0 80` | accept octets `ED B0 80` | accept octets `ED B0 80` | accept octets `ED B0 80` | accept `"<ED><B0><80>"` | reject (invalidUtf8) |
| high surrogate then a non-surrogate escape | `"\ud800\u0041"` | accept octets `ED A0 80` | accept octets `ED A0 80` | accept octets `ED A0 80` | accept octets `ED A0 80` | reject | reject (invalidUtf8) |
| high surrogate then a plain character | `"\ud800A"` | reject | reject | reject | reject | reject | reject (syntax) |
| escaped `\u0000` | `"\u0000"` | accept octets `00` | accept octets `00` | accept octets `00` | accept octets `00` | accept `"\u0000"` | accept octets `00` |
| raw control character (U+0001) in a string | `"a<01>b"` | reject | reject | reject | reject | accept `"a\u0001b"` | reject (syntax) |
| raw TAB in a string | `"a<09>b"` | reject | reject | reject | reject | accept `"a\tb"` | reject (syntax) |
| empty body | `` | reject | reject | reject | reject | reject | reject (syntax) |
| whitespace only | ` \n<09> ` | reject | reject | reject | reject | reject | reject (syntax) |
| exponent on an integer `1e2` | `1e2` | accept `1` | accept `1` | accept `1` | accept `1` | accept `100.0` | reject (invalidValue) |
| fraction on an integer `1.0` | `1.0` | reject | reject | reject | reject | accept `1.0` | reject (invalidValue) |
| integer above 2^53 `9007199254740993` | `9007199254740993` | accept `9007199254740993` | accept `9007199254740993` | accept `9007199254740993` | accept `9007199254740993` | accept `9007199254740993` | reject (invalidValue) |
| non-JSON escape `\'` | `"\'"` | accept octets `27` | accept octets `27` | accept octets `27` | accept octets `27` | accept `"'"` | accept octets `27` |
| non-JSON escape `\v` | `"\v"` | accept octets `0B` | accept octets `0B` | accept octets `0B` | accept octets `0B` | accept `"\u000b"` | accept octets `0B` |
| non-JSON escape `\0` | `"\0"` | accept octets `00` | accept octets `00` | accept octets `00` | accept octets `00` | accept `"\\0"` | accept octets `00` |
| non-JSON escape `\x41` | `"\x41"` | reject | reject | reject | accept octets `41` | accept `"\\x41"` | reject (syntax) |
| unknown escape `\q` | `"\q"` | reject | reject | reject | accept octets `71` | accept `"\\q"` | reject (syntax) |
| missing comma `[1 2]` | `[1 2]` | reject | reject | reject | reject | reject | reject (syntax) |
| float `0.1` (exactness) | `0.1` | accept `0.1` | accept `0.1` | accept `0.1` | accept `0.1` | accept `0.1` | accept `0.1` |
| float `1e23` (exponent table) | `1e23` | accept `1.0` | accept `1.0` | accept `1.0` | accept `1.0` | accept `1e+23` | accept `1e+23` |
| float with an exponent and no fraction `1e2` | `1e2` | accept `1.0` | accept `1.0` | accept `1.0` | accept `1.0` | accept `100.0` | accept `100.0` |
| float with fraction and exponent `1.5e2` | `1.5e2` | accept `150.0` | accept `150.0` | accept `150.0` | accept `150.0` | accept `150.0` | accept `150.0` |

| UTF-8 validators on what those escapes decode to | `std/unicode.validateUtf8` | `isStrictUtf8` (probe) |
|---|---|---|
| encoded surrogate U+D800, `ED A0 80` | **accepts** | rejects |
| overlong U+0000, `E0 80 80` | **accepts** | rejects |
| above U+10FFFF, `F4 90 80 80` | **accepts** | rejects |
| control: `C3 A9` (é) | accepts | accepts |
| control: a lone continuation octet `80` | rejects | rejects |

**Recipe.** Flags: `{allowUnknownFields}` and nothing else, as S7 found.
Around the lexer, phase 2 adds what the table shows it lacks: an
end-of-input check after the top-level value; its own integer and float
readers; strict UTF-8 validation of every string it keeps; a duplicate
check.

**Open items.**
- The owner's call on the three inputs servers may really send and
  `std/json` accepts today: a BOM, leading zeros, raw control characters
  in strings. All three become whole-response failures. A BOM can be
  stripped before the lexer sees the body; the other two cannot be
  accepted without a fork patch. Whether any of the three occurs in
  `tests/testdata/captured/` was not checked here.
- `\'`, `\v`, `\0` could be refused by a fork patch, or left: they are
  harmless leniency.
- Worth reporting upstream, the owner's to do (D37): the exponent
  defects, the trailing-data gap, and the surrogate handling.

---

## Q7. Lenient optionals and three states

**Question.** In the Q1 reader: an optional member that is absent,
`null`, or of the wrong JSON kind decodes to none without failing the
entity; a three-state member keeps absent, `null` and value apart;
unknown members are skipped.

**Answer.** All three hold. `Opt[T]`'s reader looks at the token kind:
`null` gives none; a kind other than the one `T` expects is skipped whole
(strings and structures included) and gives none; otherwise the value is
read in place. Absent members are never visited, so the zero value, none,
stands. Leniency is one level deep by construction: a value of the right
kind that is wrong inside still fails. `Tri[T]` is a case object
(`tkAbsent`, `tkNull`, `tkValue`) whose zero value is `tkAbsent`; its
reader is strict, so a wrong kind fails the entity. A member is required
unless its type is `Opt` or `Tri`.

**Evidence** (`t_q7`).

| Row | Result |
|---|---|
| `q7_absent_is_none` (five optional members of five kinds) | PASS |
| `q7_null_is_none` | PASS |
| `q7_wrong_kind_is_none_and_skipped`: an object for a string, a string for an integer, an array for a boolean, a string for an array, an array for an object; then an unknown member; then a member that must still be read | PASS: all none, and the later member read as `value(after)` |
| `q7_right_kind_is_some` (control) | PASS |
| `q7_wrong_inside_right_kind_fails`: `"tags":["x",5]` | PASS: `vWrongKind` at `/tags/1` |
| `q7_three_states_apart` | PASS: absent / null / `value(p)`, for a string and for an integer |
| `q7_three_state_wrong_kind_fails` | PASS: `vWrongKind` at `/patch` |
| `q7_unknown_members_skipped` | PASS |
| RED `q7_red_required_member_still_required` | PASS: `vMissingField` at `/id` |
| `q7_duplicate_member_rejected` | PASS: `vDuplicateField` |

**Recipe.**

```nim
type
  TriKind* = enum tkAbsent, tkNull, tkValue
  Tri*[T] = object
    case kind*: TriKind
    of tkAbsent, tkNull: discard
    of tkValue: value*: T

proc readValue*[T](r: var JmapReader, v: var Opt[T]) {.rd.} =
  mixin readValue
  let k = r.kind()
  if k == JsonValueKind.Null:
    r.lex.scanNull()
    if r.lex.isErr: r.failLex()
    v = Opt.none(T)
  elif k != expectedKind(T):            # a template per target type
    r.skipValue()
    v = Opt.none(T)
  else:
    v = Opt.some(default(T))
    readValue(r, v.get())               # in place: no temporary to leak

proc readValue*[T](r: var JmapReader, v: var Tri[T]) {.rd.} =
  mixin readValue
  if r.kind() == JsonValueKind.Null:
    r.lex.scanNull()
    if r.lex.isErr: r.failLex()
    v = Tri[T](kind: tkNull)
  else:
    v = Tri[T](kind: tkValue, value: default(T))
    case v.kind
    of tkValue: readValue(r, v.value)
    of tkAbsent, tkNull: discard
```

**Open items.**
- Whether a wrong-kind optional should be silent, as here, or also leave
  a diagnostic on the response. The mechanism for the second exists (the
  failure list).
- `expectedKind` needs an overload per distinct type (`Id`, dates).

---

## Q8. New battery failures in dependencies

**Question.** Every site the wider use reaches.

**Answer.** Ten more sites, all in `json_serialization` v0.5.0 (the fork
at `49fa64d`), all the `Uninit` class, all fixed by assigning the zero
value Nim already gives the location. Nothing in `serialization`,
`faststreams`, `stew` or `results`; no other warning class. With the
patch, all 64 probes compile. **None of the ten is reached by the Q1
reader**, which compiles against the S7 lock untouched: they sit in the
reader-level procs it does not use.

**Evidence** (`q8/`: 64 generated probe modules, one feature each,
compiled with `nim c --compileOnly` under the battery, first against the
S7 packages, then against the patched copy; the failing set is compared
with `q8/base_expected.txt` and the copy's diff with
`q8/json_serialization-p2.diff`). 46 probes are clean on the S7 packages;
18 fail, at 8 distinct first errors; 2 more sites appear once those are
fixed.

| File:line (v0.5.0 fork) | Proc | Error | Reached by | Patch |
|---|---|---|---|---|
| `parser.nim(100, 20)` | `customIntHandler` | `use explicit initialization of 'val' for clarity [Uninit]` | `customIntValueIt` | `var val = default(JsonNumber[string])` |
| `parser.nim(114, 20)` | `customNumberHandler` | same, `'val'` | `customNumberValueIt` | same |
| `parser.nim(133, 20)` | `customStringHandler` | same, `'val'` | `customStringValueIt`, both forms | `var val = ""` |
| `parser.nim(221, 20)` | `parseNumberImpl` | same, `'result'` | `float64`, `float32`, `parseNumber(r, string)`, `parseNumber(r, uint64)` | `result = default(JsonNumber[T])` |
| `parser.nim(311, 20)` | `parseFloat` | same, `'val'` | `parseFloat` | `var val = default(JsonNumber[uint64])` |
| `parser.nim(368, 19)` (behind the two `lexer.nim` sites) | `parseValueImpl` | same, `'result'` | `parseValue(r, T)` | `result = default(JsonValueRef[T])` |
| `parser.nim(483, 22)` | `parseJsonNode` | same, `'val'` | `JsonNode`, `parseJsonNode` | `var val = ""` |
| `lexer.nim(722, 22)` | `scanObject` | same, `'key'` | `JsonValueRef[uint64]`, `JsonValueRef[string]`, `parseValue`, lexer `scanValue` into a `JsonValueRef` | `var key = ""` |
| `lexer.nim(732, 21)` (behind the one above) | `scanObject` | same, `'newVal'` | the same | `var newVal = default(valueType(T))` |
| `reader_impl.nim(123, 18)` | `readArray` iterator | same, `'res'` | `readArray`, `HashSet` (`std/sets` adapter) | `var res = default(ElemType)` |

Clean as they stand on the S7 packages (measured): `int64`, `uint64`,
`int8`, `bool`, `string`, `seq[int]`, `seq[char]`, `array[4, char]`,
`array[3, int]`, tuples, `ref object`, objects, enums (string values,
plain, and numeric through `configureJsonDeserialization`), `Table`,
`OrderedTable`, a table with integer keys, `Option`, `Opt`, `JsonString`,
`JsonVoid`, `JsonNumber[string]`, `JsonNumber[uint64]`, a distinct type
through `serializesAsBase`, `createJsonFlavor`, `requireAllFields`,
`readObjectFields`, `readObject`, `parseObject`, `parseObjectWithoutSkip`,
`parseObjectSkipNullFields`, `parseObjectCustomKey`, `parseArray` (both
forms), `parseString(limit)`, `parseBool`, `parseNull`,
`parseInt(T, portable)`, `parseNumber(r, var)`, `parseValue(r, var)` once
the lexer sites are fixed, `parseAsString` (both forms),
`skipSingleJsValue`, the lexer's `scanValue` into a string,
`stream.readValue(Json, T, …)`, and, as a bonus, `Json.encode` of an
object. The Q1 reader's own use (`parseObjectImpl`, `parseArrayImpl`,
`scanString`, `scanNumber` into `JsonNumber[uint64]` and into a string,
`scanBool`, `scanNull`, `scanValue` into `JsonVoid` and into a string,
`tokKind`, `nonws`, nim-serialization's `fieldReadersTable` and
`findFieldIdx`) is clean too.

The diff is `q8/json_serialization-p2.diff`: 3 files, 10 sites, +10 −8.
The patched copy is `pkgs/json_serialization-0.5.0-p2/`; the installed
packages under `tmp/spikes/s7-json/nimbledir/` are untouched.

**Open items.**
- Whether to add the ten sites to the fork at all. If phase 2 reads
  through the lexer, as the Q1 reader does, the fork needs none of them,
  and S7's commit stands as it is. Adding them keeps the reader-level API
  usable under the battery.
- A probe compiles one instantiation of each feature. Other type
  arguments can still reach new sites; the writer was probed with one
  object only.

---

## Q9. Raw JSON text capture

**Question.** For keeping an unrecognised value as text: slicing the
original octets by offsets against the library's `parseAsString`. Which
is byte-exact, and what does each allocate?

**Answer.** Only the slice is byte-exact. `parseAsString` re-serialises:
it drops whitespace, decodes every escape and re-escapes only what must
be (so `\u00e9` becomes a raw é, `\/` becomes `/`, a surrogate pair
becomes four octets), while it keeps number spelling, key order and
duplicate keys. The result is valid JSON with the same meaning. The
lexer-level alternative, `scanValue` into a string (what `scanValue`
offers below the reader), is **not safe**: it writes decoded string
content back between quotes without escaping, so `"a\"b\\c"` comes out as
`"a"b\c"`, which is not JSON, and an escaped control character comes out
raw.

Allocation, for an 828,897-octet value: a span kept as offsets, nothing
that grows with the value (72 octets, the stream); a span copied once,
one block of exactly the value's size; `parseAsString`, 40,028 allocator
calls (a temporary per string) and a peak of 1.33× the value, 2.2× if
`realloc` copies.

**Evidence** (`t_q9`, requested-octet shim).

| Case | Span slice | `parseAsString` | lexer `scanValue` into a string |
|---|---|---|---|
| `{ "a" : [ 1 , 2 ] ,\n "b":null }` | exact | `{"a":[1,2],"b":null}` | same as `parseAsString` |
| `1.0e2`, `1E+2`, `-0.0` | exact | exact | exact |
| `"\u00e9"` | exact | `"é"`, the raw two octets | the same |
| `"é"` (raw) | exact | exact | exact |
| `"a\/b"` | exact | `"a/b"` | `"a/b"` |
| `"a\"b\\c"` | exact | exact | `"a"b\c"`: **not valid JSON** |
| `"\u0001"` | exact | exact | a raw U+0001 between quotes |
| `"\ud83d\ude00"` (a surrogate pair) | exact | the raw four octets of U+1F600 between quotes | the same |
| `{"b":1,"a":2}` (key order) | exact | exact | exact |
| `{"a":1,"a":2}` (duplicate keys) | exact | exact | exact |

| Row | Result |
|---|---|
| `q9_span_is_byte_exact` | PASS: 12 of 12 |
| `q9_parseAsString_is_not_byte_exact` (control: some must match, some must not) | PASS: 8 of 12 |
| `q9_lexer_string_sink_emits_invalid_json` | PASS: 1 capture no longer parses |
| span only | 3 allocator calls, peak 72 octets |
| span, then one copy | 4 calls, peak 828,906 |
| `parseAsString` | 40,028 calls, peak 1,102,397 (1,837,238 with a copying `realloc`) |
| lexer `scanValue` into a string | 26 calls, peak 1,102,329 (1,837,170) |

**Recipe.** Keep a `Span` (Q3) and copy `body[a ..< b]` once, with the
length charged first, only if the text must outlive the body. A span
taken by the library's skipper has been validated as JSON on the way;
one taken by our scanner has not.

**Open items.**
- If normalised text is ever wanted, `parseAsString` is the only correct
  library route, and it goes through `parseString`, which returns through
  `result` (S6's finding 2 on a failure).

---

## Consequences for doc 18

- §5 *Purity*: the exception for decode hooks stands, and can be
  narrowed. The hooks are the readers of one format of our own, in one
  module, reached only through `JmapJson.decode`. No hook is written
  against `JsonReader`.
- §5 *Dependencies*: the json-serialization fork needs no further commit
  for a lexer-level reader (Q8). The faststreams commit for `NULL + 0` is
  unaffected.
- §6.5 *Output*: "Escaped lone surrogates are already rejected by the
  parser" is true only of a high surrogate not followed by `\u`. Strict
  UTF-8 validation in the string reader covers the rest, and must not be
  `std/unicode.validateUtf8` (Q6).
- §6.5 *Typed streaming decode*: add that the decoder checks for trailing
  data and reads numbers itself, because the library does neither
  correctly (Q6).
- §6.5 *Partial failure*: "the parser skips that value and carries on" is
  not something the library's reader can do. It takes a skip pass (A), or
  a rewind (B2); and a lexical fault inside one entity fails the response
  unless the skip is our own scanner (Q4). The list of recoverable faults
  should be stated with that boundary.
- §6.6 *Budgets*: "The memory budget is exact … No calibration of Nim
  internals is needed" does not survive measurement (Q2). Either the
  budget is defined as a count by length and `sizeof`, which the heap
  exceeded by 1.8× to 6.9×, or as an upper bound on requested octets,
  which holds to within 150 octets and restates `std/tables`' growth rule.
- §6.6 *Stack depth*: measured: 2 frames per JSON nesting level for the
  skip, 1.5 to 2 for typed records; about 1,050 frames at a depth limit
  of 512 (Q5).
- §8 item 3, the heap table: the typed column (2.2× for emails) cannot
  have been for a record with maps (*inferred*: that probe's source was
  not to hand). With `mailboxIds` and `keywords` as `Table`s the
  typed decode peaks at 9.2× to 9.7× of the input, and at 2.7× to 3.2×
  when the tables are created small. The worst case is not 16×: it is
  `sizeof(T)` over three octets, times up to 3 for growth (40× measured
  for a 64-octet record).
- §9 and D-03 (the crash-only fuzz gate): the Q1 reader's failure paths
  left nothing live over 69,303 failing and succeeding decodes (Q1). A
  leak-checking gate may therefore be possible on Nim 2.2.14 for decode
  targets built this way. *Inferred*: it was measured with a counting
  allocator, not under ASan or libFuzzer.

## Files

| Path | What |
|---|---|
| `run.sh`, `run.out` | the whole run, and its last output |
| `jmapreader.nim` | the reader: hook module |
| `jmapdecode.nim` | the pure boundary: `decodeBody`, `decodeSlice`, `decodeGetA` |
| `jsonctx.nim`, `jsonctxdecode.nim` | Q1(b) |
| `model.nim` | email-like types and the generators |
| `memshim.c`, `memshim.nim` | the counting allocator |
| `t_q1.nim` … `t_q9.nim`, `t_leak.nim`, `t_perf.nim`, `t_shim_control.nim`, `q5.sh` | the tests |
| `c_purity_hook.nim`, `c_purity_direct.nim` | controls that must not compile |
| `q4_expected.txt`, `q6_expected.md` | recorded matrices (regenerate with `-d:q4Record`, `-d:q6Record`) |
| `q8/` | probes, the two package sets, `base_expected.txt`, `json_serialization-p2.diff` |
| `pkgs/json_serialization-0.5.0-p2/` | the patched copy |
| `s7-base/` | S7's sandbox, rebuilt here first as the starting point (14 of 14 rows) |

---

# Measured during the build

Three things the probe did not settle were measured while phase 2 was
built, on the same host. Each is recorded here as found.

## B1. Reader scope

**Question.** The core (`serialisation/`, `protocol/`) never imports
`mail/`, yet its generic builders and method decoders must decode mail
entities. Where does a generic find an entity's reader?

**Answer.** In the scope of the module that instantiates it, not the
module that defines it. Measured while planning, with five small modules
(`sc_*.nim` in the probe's workspace): a generic `func` in a core module
that stores a `{.noSideEffect, raises: [].}` closure calling
`decodeBody[T]` compiles and decodes when the instantiating module
imports a door that re-exports the reader module. It does not compile
when the caller imports the generic door alone (`type mismatch`), nor
when a door imports the reader module without re-exporting it
(`UnusedImport`, an error under the battery).

So there are three doors, not one. The generic doors are defined once,
in `serialisation/decode.nim`, beside the core readers it re-exports;
`protocol/decode_methods.nim` re-exports them with the method-result
readers, and `mail/decode_mail.nim` re-exports those with every mail
reader. A reader module is imported only by another reader module or by
a door, and lint H23 (`just lint-reader-modules`) holds that rule.

**A second effect, found while building the mail readers.** The generic
`seq` and `Opt` readers find an element's reader by `mixin` where they
are instantiated, and Nim reuses an instance made earlier in another
module. `read_identity` compiled without importing `read_addresses`, but
only because `read_headers`, which does import it, came first in
`decode_mail`. Imported in the other order it failed with a type
mismatch, while the explicit import alone was refused as unused. The
rule that follows: a reader module imports and re-exports every reader
module whose readers it reaches only through a generic. As built,
`read_identity` and `read_headers` re-export `read_addresses`,
`read_body` re-exports `read_headers`, `read_email` re-exports five
reader modules, and the two submission reader modules re-export the
envelope reader.

**An import loop.** `decode_mail` must see every mail result type, and
two of them, `EmailParseResponse` and `SearchSnippetGetResponse`, lived
in `mail_methods.nim`, which reaches the doors. They moved to
`mail/email.nim` and `mail/snippet.nim`. The hub re-exports them as
before, so consumers see no change; the snapshots record two relocated
types.

## B2. Cost of per-entity decoding

**Question.** Spec §7.6 of the phase 2 design: is the real decoder, with
per-entity recovery, slower than today's `std/json` path on the same
input? If so, the work stops and the owner is told.

**Method.** A throwaway program, release build (`-d:release` under the
project's `config.nims`), one process per run, five rounds with the
three paths interleaved, median reported. The timer covers the decode
only. Input: 100,000 realistic emails as an Email/get result
(`{"accountId":"a","state":"s","list":[…],"notFound":[]}`), 321,513,944
octets, none broken. Limits: `parseLimits(maxResponseBytes =
400_000_000)`, so a string cap of 400 MB, a memory budget of 1.6 GB,
depth 300 and lists of 1,000,000. Peak heap is the growth of `VmHWM`
over the 645 MB held before the decode (the body and the list text).

| Path | What it runs |
|---|---|
| (a) | `parseJson` and `GetResponse[Email].fromJson`: the tree path the phase replaced |
| (b) | `decodeMethod(GetResponse[Email], body, span, limits)`: the shipped path, with per-entity recovery |
| (c) | `decodeBody[seq[Email]]` over the bare list: a plain typed decode, no recovery |

**First measurement: the stop condition was met.**

| Path | Median | Peak heap growth |
|---|---|---|
| (a) | 2,816,882 µs | about 4,237 MB |
| (b) | 3,135,084 µs | about 632 MB |
| (c) | 2,481,701 µs | about 631 MB |

(b)/(a) = 1.113, so (b) was slower than the tree path; (b)/(c) = 1.263.
The first read of (b), which finds each entity's span, took about
0.82 s: it walked the body with the scanner three times (a check for a
second value over the whole body, a count of the list, and a span per
element). Each entity's own decode then scanned that entity again
(about 0.25 s over the 100,000) before typing it, although its span
already came from the scanner.

**The owner's ruling:** optimise, then measure again. Two changes:

1. **One pass for the first read.** The scanner walks the list once,
   yielding each element's span and checking the array's own grammar.
   The list of spans grows by doubling, each capacity charged before it
   is allocated, the replaced one refunded, and the length held to
   `maxListLength`.
2. **Trusted scanned spans.** An internal entry that only the doors
   call, `decodeScannedWithin`, decodes a span the scanner delimited while a
   door read the body around it, and skips the per-entity search for a
   second value. Nothing else is trusted: the lexer still reads every
   octet, the end is still checked, and every allocation is still
   charged first. `decodeMethod` itself, on the arguments of an
   invocation, stays on the checked `decodeSlice`: test support hands it
   spans the scanner did not produce, so the premise of the trusted entry
   does not hold there. That costs one extra scan per invocation.

**Second measurement.**

| Path | Runs (µs) | Median | Peak heap growth |
|---|---|---|---|
| (a) | 2,963,315 3,134,064 2,843,381 3,114,580 2,843,105 | 2,963,315 µs | about 4,237 MB |
| (b) | 2,691,363 2,670,038 2,769,214 2,667,632 2,647,863 | 2,670,038 µs | about 632 MB |
| (c) | 2,700,127 2,573,405 2,603,049 2,567,879 2,601,730 | 2,601,730 µs | about 630 MB |

- **(b)/(a) = 0.901:** the shipped path is faster than the tree path it
  replaced (0.948 against the first round's (a) median), and grows the
  heap by about 632 MB where the tree grew it by about 4,237 MB.
- **(b)/(c) = 1.026:** per-entity recovery now costs about 3% over a
  plain typed decode. The probe's estimate for mechanism A with its own
  scanner was 1.62× (Q4), before the single pass and the trusted span.
- The first read alone took 603,892 µs, against about 822,000 µs before.

This is a recorded measurement, not a CI gate.

## B3. Unknown members skipped by the scanner

**Question.** Spec §5.7 of the phase 2 design: can the reader skip an
unknown member by asking the structural scanner where the value ends and
advancing the lexer's stream past it, so that no unknown member is ever
refused for its depth, length or content? The probe had not tried it;
the fallback was the library's skipper held to `maxDepth`, which would
refuse unknown data nested deeper than that.

**Answer: it works**, and the fallback was not needed. The reader takes
a view of the unread input that a faststreams memory input holds in its
one span, asks the scanner for the end of the value (the scanner skips
leading white space and comments itself), and calls faststreams'
exported `advance(stream, end)`. The lexer keeps no look-ahead and its
depth counter moves only inside the object and array templates, so the
next read resumes wherever the stream stands, with nothing to
resynchronise. A stream with a vtable, not a memory input, is refused
with a syntax violation; the doors only ever build memory inputs.

**Evidence** (`tests/serde/tread_unknown.nim`, with `maxStringBytes`
1,000, `maxListLength` 10 and the default `maxDepth` of 300). Each case
puts the unknown member first, between the known members and last, and
checks all three known members.

| Unknown member | Result |
|---|---|
| `[[[…]]]` 1,000 deep; `{"k":{"k":…}}` 1,000 deep | decoded |
| a string of 2,000,000 octets | decoded |
| an array of 5,000 elements | decoded |
| invalid UTF-8; an object with an invalid key and an overlong value | decoded |
| ill-formed escapes, `"\q\ud800\x"` | decoded |
| `1e999`, `-0.5`, `true`, `null`, a string holding `\"]}`, a comment holding `}` before the value | decoded |
| `hello`, `+1`, `NaN`, `'a'`, in each of the three positions | decoded: a skipped value is delimited, not checked as JSON |
| a known member of the wrong kind beside them (`"s":5` for an optional string) | reads as none |
| an unknown member cut short by the end of the body | refused |

**Seen to fail.** With the skip replaced by the library's skipper under
the reader's lexer settings, the same test fails with a limit violation
on the 1,000-deep member.

The same scanner delimits the entities of a partial failure, the values
an optional member skips when they are of the wrong kind, and raw JSON
text. A value it delimits is either decoded afterwards by the lexer,
which checks everything, or not decoded at all.
