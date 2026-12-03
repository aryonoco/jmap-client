<!--
SPDX-License-Identifier: BSD-2-Clause
Copyright (c) 2026 Aryan Ameri
-->

# Upstream reports

**Written:** 2026-12-03, at the end of phase 2 of the C ABI uplift
(typed decoding).

What the owner may report to Status's `nim-json-serialization`,
`nim-serialization`, `nim-faststreams` and `nim-results`, and to Nim
itself. Nothing here has been reported: opening issues or pull requests
on third-party repositories is the owner's to do (doc 18 D37; phase 2
spec, non-goals). Each item names the probe row that measured it, in
[doc 20](../design/20-Phase-2-Probe-Results.md) or
[doc 19](../design/19-Phase-0-Spike-Results.md), and says what jmap does
meanwhile.

Fork commits are on branch `jmap-client/battery` of each fork under
`aryonoco/`; each commit is one separately upstreamable change.

---

## 1. Defects in nim-json-serialization v0.5.0

**U1 — exponents are read as integers.** The typed number reads test only
for a fraction. `1e2` decodes to the integer `1` and to the float `1.0`,
and `1e23` to the float `1.0`.
*Probe:* doc 20 Q6, rows "exponent on an integer `1e2`" (accept `1`
under every flag set), "float `1e23`" and "float with an exponent and no
fraction `1e2`" (accept `1.0`).
*Meanwhile:* jmap reads integers itself from the lexer's token, and a
number with a fraction or an exponent is the wrong kind for an integer
target. No jmap type holds a float.

**U2 — no end-of-input check.** `decode` never looks past the value, so
trailing text and a second top-level value are accepted under every flag
set. `std/json` rejects both.
*Probe:* doc 20 Q6, rows "trailing garbage after the value" (`[1] x`)
and "two top-level values" (`[1] [2]`): accept `[1]` in columns (A) to
(D).
*Meanwhile:* jmap's reader checks for the end of input itself
(`svkTrailingData`).

**U3 — surrogate escapes yield ill-formed UTF-8.** Only a high surrogate
*not followed by* `\u` is rejected. A lone low surrogate is accepted and
becomes the octets `ED B0 80`; a high surrogate followed by a
non-surrogate escape is accepted, becomes `ED A0 80`, and the escaped
character is lost.
*Probe:* doc 20 Q6, rows "escaped lone low surrogate `\udc00`" and "high
surrogate then a non-surrogate escape" (`\ud800\u0041`), both accepted
under every flag set; "escaped lone high surrogate `\ud800`" and "high
surrogate then a plain character" (rejected) for contrast.
*Meanwhile:* jmap checks every string it keeps with its own strict
UTF-8 validator, which refuses encoded surrogates.

**Smaller, not worth a report on their own:** the escapes `\'`, `\v` and
`\0` lie outside RFC 8259 and are accepted and decoded (doc 20 Q6, rows
"non-JSON escape"). jmap inherits this leniency and leaves it.

## 2. Patches carried by the forks

**U4 — two opt-in reader flags** (`aryonoco/nim-json-serialization`,
`f9b0b11`, "Add rawControlChars and leadingZeros reader flags"). No
upstream flag set accepts raw control characters inside strings or
leading zeros, both of which `std/json` accepts, so a library moving off
`std/json` cannot stay as lenient. `rawControlChars` accepts U+0001 to
U+001F raw inside a string (U+0000 stays refused); `leadingZeros`
accepts leading zeros on a number's integer part and lifts no other
rule. Both are off by default, appended after the existing flags so no
ordinal moves, documented in `docs/src/reference.md`, and tested on and
off; upstream's suite passes with them off in the four `--threads` ×
`--mm` combinations. The commit also makes the two refusal messages name
the flag, as the other opt-in errors do; that wording can be reverted if
upstream prefers.
*Probe:* doc 20 Q6, rows "leading zeros `01`", "raw control character
(U+0001) in a string" and "raw TAB in a string": rejected in columns (A)
to (D), accepted by `std/json`.

**U5 — ten further `Uninit` sites** (not patched). Under
`--warningAsError:Uninit`, reader-level procs fail to compile at ten
more sites in three files: `parser.nim` (`customIntHandler`,
`customNumberHandler`, `customStringHandler`, `parseNumberImpl`,
`parseFloat`, `parseValueImpl`, `parseJsonNode`), `lexer.nim`
(`scanObject`, two sites) and `reader_impl.nim` (the `readArray`
iterator). Each is fixed by assigning the zero value Nim already gives
the location. jmap's reader calls none of them, so the fork does not
carry them.
*Probe:* doc 20 Q8, the table of ten sites, with the patch in the
probe's `q8/json_serialization-p2.diff` (3 files, +10 −8).
*Already in the fork:* the nine `Uninit` sites doc 19 S7's decode probe
reached (`49fa64d`, "Initialise result and locals explicitly
(Uninit)"), and nim-serialization's three (`e3f2831`, "Initialise result
explicitly (Uninit)"); doc 19 S7.

**U6 — `NULL + 0` on empty input** (`aryonoco/nim-faststreams`,
`393c6d7`, "Avoid nil + 0 when an input is built from an empty string").
`unsafeMemoryInput(openArray[char])` and `memoryInput(openArray[char])`
pass `toOpenArrayByte(0, len - 1)` over an empty string, whose data
pointer is NULL; the generated C computes `NULL + 0`, which C17 leaves
undefined, and a UBSan build with `-fno-sanitize-recover=undefined` stops
on it. The commit passes an empty `seq[byte]` instead, and adds tests
built from `newString(0)` (the existing `""` test never reached the NULL
pointer, because a literal points at static storage).
*Probe:* doc 19 S6, finding 3 (`runtime error: applying zero offset to
null pointer`); seen to fail under UBSan before the fix.
*Not fixed:* a second `NULL + 0` on the output side, `buffers.nim:174`
(`PageSpan.data` on an empty span), which upstream's own `test_asan`
task hits on the unpatched tree. Decoding never reaches it.

**U7 — nim-results under `strictCaseObjects`** (`aryonoco/nim-results`,
`7aee79c`, "Make Result usable under strictCaseObjects and pure
probes"). Case-wraps in the `map*Err` templates, the `raise*` paths and `==`, so that
`Result` compiles under `{.experimental: "strictCaseObjects".}`, and a
purity probe in `raiseResultDefect` (`when compiles` over a
`noSideEffect` closure) so that `.error` on a value whose `$` is impure
still compiles in a pure context. This was `vendor/nim-results` until
phase 2.

## 3. Nim

**U8 — leaks of a raising call's `result`** (Nim #26094, #25919). Already
reported upstream; #25919 is fixed by PR #26347 (doc 19 S6). Nothing to
add. jmap's readers return through `var` parameters and its doors bind
with `let` before `ok(…)`, so the decode fuzz targets run with leak
detection on.
