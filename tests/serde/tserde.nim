# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Tests for Layer 2 serialisation: shared helpers and primitive/identifier
## round-trip serialisation.

import std/json
import std/strutils

import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/serialisation/serde_session
import jmap_client/internal/types/primitives
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/session
import jmap_client/internal/types/framework
import jmap_client/internal/types/utf8
import jmap_client/internal/types/validation

import ../massertions
import ../mfixtures
import ../mproperty
import ../mtestblock

# =============================================================================
# A. Shared helpers
# =============================================================================

testCase jsonPathConcat:
  ## Path concatenation yields RFC 6901 shape.
  let p = emptyJsonPath() / "methodResponses" / 0 / "arguments" / "accountId"
  assertEq $p, "/methodResponses/0/arguments/accountId"

testCase jsonPathEscapes:
  ## Tilde and slash in reference tokens escape per RFC 6901 §3.
  let p = emptyJsonPath() / "a/b" / "c~d"
  assertEq $p, "/a~1b/c~0d"

# =============================================================================
# B. Round-trip tests
# =============================================================================

testCase roundTripId:
  let original = makeId()
  assertOkEq Id.fromWire(original.toJson()), original

testCase roundTripAccountId:
  let original = makeAccountId()
  assertOkEq AccountId.fromWire(original.toJson()), original

testCase roundTripJmapState:
  let original = makeState()
  assertOkEq JmapState.fromWire(original.toJson()), original

testCase roundTripMethodCallId:
  let original = makeMcid()
  assertOkEq MethodCallId.fromWire(original.toJson()), original

testCase roundTripCreationId:
  let original = makeCreationId()
  assertOkEq CreationId.fromWire(original.toJson()), original

testCase roundTripUriTemplate:
  let original = makeUriTemplate()
  assertOkEq UriTemplate.fromWire(original.toJson()), original

testCase roundTripPropertyName:
  let original = makePropertyName()
  assertOkEq PropertyName.fromWire(original.toJson()), original

testCase roundTripDate:
  let original = parseDate("2014-10-30T14:12:00+08:00").get()
  assertOkEq Date.fromWire(original.toJson()), original

testCase roundTripUtcDate:
  let original = parseUtcDate("2014-10-30T06:12:00Z").get()
  assertOkEq UTCDate.fromWire(original.toJson()), original

testCase roundTripUnsignedInt:
  let original = zeroUint()
  assertOkEq UnsignedInt.fromWire(original.toJson()), original

testCase roundTripJmapInt:
  let original = parseJmapInt(42).get()
  assertOkEq JmapInt.fromWire(original.toJson()), original

testCase roundTripUnsignedIntMax:
  let original = parseUnsignedInt(9007199254740991'i64).get()
  assertOkEq UnsignedInt.fromWire(original.toJson()), original

testCase roundTripJmapIntMin:
  let original = parseJmapInt(-9007199254740991'i64).get()
  assertOkEq JmapInt.fromWire(original.toJson()), original

testCase roundTripIdMaxLen:
  let original = parseIdFromServer('a'.repeat(255)).get()
  assertOkEq Id.fromWire(original.toJson()), original

# --- Phase 3A: Numeric boundary off-by-one tests ---

testCase unsignedIntDeserMaxMinus1:
  ## Off-by-one below the maximum: 2^53-2 must be accepted.
  assertOk UnsignedInt.fromWire(%9007199254740990'i64)

testCase unsignedIntDeserMaxPlus1:
  ## Off-by-one above the maximum: 2^53 must be rejected.
  assertErr UnsignedInt.fromWire(%9007199254740992'i64)

testCase jmapIntDeserMinPlus1:
  ## Off-by-one above the minimum: -(2^53-2) must be accepted.
  assertOk JmapInt.fromWire(%(-9007199254740990'i64))

testCase jmapIntDeserMaxMinus1:
  ## Off-by-one below the maximum: 2^53-2 must be accepted.
  assertOk JmapInt.fromWire(%9007199254740990'i64)

testCase jmapIntDeserMaxPlus1:
  ## Off-by-one above the maximum: 2^53 must be rejected.
  assertErr JmapInt.fromWire(%9007199254740992'i64)

testCase jmapIntDeserMinMinus1:
  ## Off-by-one below the minimum: -(2^53) must be rejected.
  assertErr JmapInt.fromWire(%(-9007199254740992'i64))

# --- Phase 3B: String length boundary tests ---

testCase propertyNameDeser255:
  ## PropertyName has no upper length limit; 255 chars is valid.
  assertOk PropertyName.fromWire(%("x".repeat(255)))

testCase jmapStateDeser255:
  ## JmapState has no upper length limit (non-empty, no control chars);
  ## 255 chars is valid.
  assertOk JmapState.fromWire(%("s".repeat(255)))

testCase methodCallIdDeser255:
  ## MethodCallId has no upper length limit (non-empty); 255 chars is valid.
  assertOk MethodCallId.fromWire(%("m".repeat(255)))

testCase idDeser254:
  ## Off-by-one below Id's maximum of 255: 254 chars must be accepted.
  assertOk Id.fromWire(%("a".repeat(254)))

# =============================================================================
# C. Edge-case deserialization
# =============================================================================

# --- Id ---

testCase idDeserValidBase64url:
  assertOk Id.fromWire(%"abc123-_XYZ")

testCase idDeserWrongKindInt:
  assertErr Id.fromWire(%42)

testCase idDeserNil:
  const node: JsonNode = nil
  assertErr Id.fromWire(node)

testCase idDeserNull:
  assertErr Id.fromWire(newJNull())

testCase idDeserArray:
  assertErr Id.fromWire(%*[1, 2, 3])

testCase idDeserEmpty:
  assertErr Id.fromWire(%"")

# --- UnsignedInt ---

testCase unsignedIntDeserZero:
  assertOk UnsignedInt.fromWire(%0)

testCase unsignedIntDeserMax:
  assertOk UnsignedInt.fromWire(%9007199254740991)

testCase unsignedIntDeserNegative:
  assertErr UnsignedInt.fromWire(%(-1))

testCase unsignedIntDeserWrongKindString:
  assertErr UnsignedInt.fromWire(%"42")

testCase unsignedIntDeserNil:
  const node: JsonNode = nil
  assertErr UnsignedInt.fromWire(node)

testCase unsignedIntDeserNull:
  assertErr UnsignedInt.fromWire(newJNull())

# --- JmapInt ---

testCase jmapIntDeserMin:
  assertOk JmapInt.fromWire(%(-9007199254740991))

testCase jmapIntDeserMax:
  assertOk JmapInt.fromWire(%9007199254740991)

testCase jmapIntDeserWrongKindString:
  assertErr JmapInt.fromWire(%"hello")

# --- Date ---

testCase dateDeserValid:
  assertOk Date.fromWire(%"2014-10-30T14:12:00+08:00")

testCase dateDeserWrongKindInt:
  assertErr Date.fromWire(%42)

testCase dateDeserLowercaseT:
  assertErr Date.fromWire(%"2014-10-30t14:12:00Z")

# --- UTCDate ---

testCase utcDateDeserValid:
  assertOk UTCDate.fromWire(%"2014-10-30T06:12:00Z")

testCase utcDateDeserNotZ:
  assertErr UTCDate.fromWire(%"2014-10-30T06:12:00+00:00")

# --- AccountId ---

testCase accountIdDeserValid:
  assertOk AccountId.fromWire(%"A13824")

testCase accountIdDeserEmpty:
  assertErr AccountId.fromWire(%"")

testCase accountIdDeserWrongKindInt:
  assertErr AccountId.fromWire(%42)

# --- JmapState ---

testCase jmapStateDeserValid:
  assertOk JmapState.fromWire(%"75128aab4b1b")

testCase jmapStateDeserEmpty:
  assertErr JmapState.fromWire(%"")

# --- MethodCallId ---

testCase methodCallIdDeserValid:
  assertOk MethodCallId.fromWire(%"c1")

testCase methodCallIdDeserEmpty:
  assertErr MethodCallId.fromWire(%"")

# --- CreationId ---

testCase creationIdDeserValid:
  assertOk CreationId.fromWire(%"abc")

testCase creationIdDeserHashPrefix:
  assertErr CreationId.fromWire(%"#abc")

# --- PropertyName ---

testCase propertyNameDeserValid:
  assertOk PropertyName.fromWire(%"name")

testCase propertyNameDeserEmpty:
  assertErr PropertyName.fromWire(%"")

# =============================================================================
# D. toJson value correctness
# =============================================================================

testCase toJsonIdValue:
  let id = makeId("test123")
  assertEq id.toJson().getStr(""), "test123"

testCase toJsonUnsignedIntValue:
  let ui = parseUnsignedInt(42).get()
  assertEq ui.toJson().getBiggestInt(0), 42'i64

testCase toJsonStringKinds:
  doAssert makeId().toJson().kind == JString
  doAssert makeAccountId().toJson().kind == JString
  doAssert makeState().toJson().kind == JString
  doAssert makeMcid().toJson().kind == JString
  doAssert makeCreationId().toJson().kind == JString
  doAssert makeUriTemplate().toJson().kind == JString
  doAssert makePropertyName().toJson().kind == JString
  doAssert parseDate("2014-10-30T14:12:00+08:00").get().toJson().kind == JString
  doAssert parseUtcDate("2014-10-30T06:12:00Z").get().toJson().kind == JString

testCase toJsonIntKinds:
  doAssert zeroUint().toJson().kind == JInt
  doAssert parseJmapInt(0).get().toJson().kind == JInt

# =============================================================================
# E. Property-based round-trip tests
# =============================================================================

checkProperty "Id round-trip":
  let s = rng.genValidLenientString(trial, 1, 255)
  let id = parseIdFromServer(s).get()
  assertOkEq Id.fromWire(id.toJson()), id

checkProperty "AccountId round-trip":
  let s = rng.genValidAccountId(trial)
  let aid = parseAccountId(s).get()
  assertOkEq AccountId.fromWire(aid.toJson()), aid

checkProperty "JmapState round-trip":
  let s = rng.genValidJmapState(trial)
  let state = parseJmapState(s).get()
  assertOkEq JmapState.fromWire(state.toJson()), state

checkProperty "MethodCallId round-trip":
  let s = rng.genValidMethodCallId(trial)
  let mcid = parseMethodCallId(s).get()
  # The generator yields arbitrary octets; on the wire only UTF-8 is kept
  # (spec §5.4), and the rest is refused as such.
  if isStrictUtf8(s):
    assertOkEq MethodCallId.fromWire(mcid.toJson()), mcid
  else:
    assertEq MethodCallId.fromWire(mcid.toJson()).error.kind, svkInvalidUtf8

checkProperty "CreationId round-trip":
  let s = rng.genValidCreationId(trial)
  let cid = parseCreationId(s).get()
  # The generator yields arbitrary octets; on the wire only UTF-8 is kept
  # (spec §5.4), and the rest is refused as such.
  if isStrictUtf8(s):
    assertOkEq CreationId.fromWire(cid.toJson()), cid
  else:
    assertEq CreationId.fromWire(cid.toJson()).error.kind, svkInvalidUtf8

checkProperty "UriTemplate round-trip":
  let s = rng.genValidUriTemplateParametric()
  let tmpl = parseUriTemplate(s).get()
  assertOkEq UriTemplate.fromWire(tmpl.toJson()), tmpl

checkProperty "PropertyName round-trip":
  let s = rng.genValidPropertyName(trial)
  let pn = parsePropertyName(s).get()
  assertOkEq PropertyName.fromWire(pn.toJson()), pn

checkProperty "Date round-trip":
  let s = rng.genValidDate()
  let d = parseDate(s).get()
  assertOkEq Date.fromWire(d.toJson()), d

checkProperty "UTCDate round-trip":
  let s = rng.genValidUtcDate()
  let d = parseUtcDate(s).get()
  assertOkEq UTCDate.fromWire(d.toJson()), d

checkProperty "UnsignedInt round-trip":
  let n = rng.genValidUnsignedInt(trial)
  let ui = parseUnsignedInt(n).get()
  assertOkEq UnsignedInt.fromWire(ui.toJson()), ui

checkProperty "JmapInt round-trip":
  let n = rng.genValidJmapInt(trial)
  let ji = parseJmapInt(n).get()
  assertOkEq JmapInt.fromWire(ji.toJson()), ji

# =============================================================================
# F. Additional edge-case tests
# =============================================================================

# --- MaxChanges serde ---

testCase maxChangesRoundTrip:
  let mc = makeMaxChanges(42)
  assertOkEq MaxChanges.fromWire(mc.toJson()), mc

testCase maxChangesSerValue:
  let mc = makeMaxChanges(100)
  assertEq mc.toJson().getBiggestInt(0), 100

testCase maxChangesDeserRejectsZero:
  assertErr MaxChanges.fromWire(%0)

testCase maxChangesDeserRejectsNegative:
  assertErr MaxChanges.fromWire(%(-1))

testCase maxChangesDeserRejectsWrongKind:
  assertErr MaxChanges.fromWire(%"42")

testCase maxChangesDeserNil:
  const nilNode: JsonNode = nil
  assertErr MaxChanges.fromWire(nilNode)

testCase maxChangesDeserNull:
  assertErr MaxChanges.fromWire(newJNull())
