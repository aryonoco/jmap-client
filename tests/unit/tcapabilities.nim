# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Tests for CapabilityKind parsing, URI round-trip, and CoreCapabilities queries.

import std/json

import jmap_client/internal/types/primitives
import jmap_client/internal/types/capabilities
import jmap_client/internal/types/validation

import ../massertions
import ../mfixtures
import ../mtestblock

# --- parseCapabilityKind ---

testCase parseCapabilityKindCore:
  doAssert parseCapabilityKind("urn:ietf:params:jmap:core") == ckCore

testCase parseCapabilityKindMail:
  doAssert parseCapabilityKind("urn:ietf:params:jmap:mail") == ckMail

testCase parseCapabilityKindVendorUri:
  doAssert parseCapabilityKind("https://vendor.example/ext") == ckUnknown

testCase parseCapabilityKindEmpty:
  doAssert parseCapabilityKind("") == ckUnknown

# --- capabilityUri ---

testCase capabilityUriCore:
  let result = capabilityUri(ckCore)
  doAssert result.isSome
  doAssert result.get() == "urn:ietf:params:jmap:core"

testCase capabilityUriMail:
  let result = capabilityUri(ckMail)
  doAssert result.isSome
  doAssert result.get() == "urn:ietf:params:jmap:mail"

testCase capabilityUriCalendars:
  let result = capabilityUri(ckCalendars)
  doAssert result.isSome
  doAssert result.get() == "urn:ietf:params:jmap:calendars"

testCase capabilityUriUnknown:
  assertNone capabilityUri(ckUnknown)

# --- CoreCapabilities + hasCollation ---

testCase coreCapabilitiesHasCollation:
  let zero = parseUnsignedInt(0).get()
  let caps = parseCoreCapabilities(
      zero,
      zero,
      zero,
      zero,
      zero,
      zero,
      zero,
      toWireSet([CollationAsciiCasemap, CollationUnicodeCasemap]),
    )
    .get()
  doAssert caps.hasCollation(CollationAsciiCasemap)
  doAssert not caps.hasCollation(parseCollationAlgorithm("i;nonexistent").get())

testCase hasCollationEmptySet:
  let zero = parseUnsignedInt(0).get()
  let caps = parseCoreCapabilities(
      zero, zero, zero, zero, zero, zero, zero, default(WireSet[CollationAlgorithm])
    )
    .get()
  doAssert not caps.hasCollation(CollationAsciiCasemap)

# --- ServerCapability construction ---

testCase serverCapabilityCore:
  let zero = parseUnsignedInt(0).get()
  let caps = parseCoreCapabilities(
      zero, zero, zero, zero, zero, zero, zero, default(WireSet[CollationAlgorithm])
    )
    .get()
  let sc = parseServerCapability(
      "urn:ietf:params:jmap:core", Opt.some(caps), Opt.none(RawJson)
    )
    .get()
  doAssert sc.uri == "urn:ietf:params:jmap:core"
  doAssert sc.kind == ckCore

testCase serverCapabilityDiscardArm:
  ## ckMail is a discard arm at session scope; the L1 smart constructor
  ## silently drops any provided payload (Postel-receive).
  let sc = parseServerCapability(
      "urn:ietf:params:jmap:mail",
      Opt.none(CoreCapabilities),
      Opt.some(toRaw(newJNull())),
    )
    .get()
  doAssert sc.uri == "urn:ietf:params:jmap:mail"
  doAssert sc.kind == ckMail
  doAssert sc.asRawData().isNone

testCase serverCapabilityUnknown:
  let sc = parseServerCapability(
      "https://vendor.example/ext",
      Opt.none(CoreCapabilities),
      Opt.some(toRaw(newJNull())),
    )
    .get()
  doAssert sc.uri == "https://vendor.example/ext"
  doAssert sc.kind == ckUnknown

# --- Missing variant coverage ---

testCase parseCapabilityKindAllKnown:
  ## Table-driven: every known capability URI maps to its expected kind.
  const cases = [
    ("urn:ietf:params:jmap:core", ckCore),
    ("urn:ietf:params:jmap:mail", ckMail),
    ("urn:ietf:params:jmap:submission", ckSubmission),
    ("urn:ietf:params:jmap:vacationresponse", ckVacationResponse),
    ("urn:ietf:params:jmap:websocket", ckWebsocket),
    ("urn:ietf:params:jmap:mdn", ckMdn),
    ("urn:ietf:params:jmap:smimeverify", ckSmimeVerify),
    ("urn:ietf:params:jmap:blob", ckBlob),
    ("urn:ietf:params:jmap:quota", ckQuota),
    ("urn:ietf:params:jmap:contacts", ckContacts),
    ("urn:ietf:params:jmap:calendars", ckCalendars),
    ("urn:ietf:params:jmap:sieve", ckSieve),
  ]
  for (uri, expected) in cases:
    assertEq parseCapabilityKind(uri), expected

testCase capabilityUriAllKnown:
  ## Table-driven: every known kind maps back to its canonical URI.
  const cases = [
    (ckCore, "urn:ietf:params:jmap:core"),
    (ckMail, "urn:ietf:params:jmap:mail"),
    (ckSubmission, "urn:ietf:params:jmap:submission"),
    (ckVacationResponse, "urn:ietf:params:jmap:vacationresponse"),
    (ckWebsocket, "urn:ietf:params:jmap:websocket"),
    (ckMdn, "urn:ietf:params:jmap:mdn"),
    (ckSmimeVerify, "urn:ietf:params:jmap:smimeverify"),
    (ckBlob, "urn:ietf:params:jmap:blob"),
    (ckQuota, "urn:ietf:params:jmap:quota"),
    (ckContacts, "urn:ietf:params:jmap:contacts"),
    (ckCalendars, "urn:ietf:params:jmap:calendars"),
    (ckSieve, "urn:ietf:params:jmap:sieve"),
  ]
  for (kind, expectedUri) in cases:
    assertSomeEq capabilityUri(kind), expectedUri

testCase capabilityUriRoundTrip:
  for kind in [
    ckCore, ckMail, ckSubmission, ckVacationResponse, ckWebsocket, ckMdn, ckSmimeVerify,
    ckBlob, ckQuota, ckContacts, ckCalendars, ckSieve,
  ]:
    let uri = capabilityUri(kind).get()
    doAssert parseCapabilityKind(uri) == kind

testCase coreCapabilitiesRealisticValues:
  let caps = realisticCoreCaps()
  doAssert caps.maxSizeUpload == parseUnsignedInt(50_000_000).get()
  doAssert caps.maxCallsInRequest == parseUnsignedInt(32).get()
  doAssert caps.hasCollation(CollationAsciiCasemap)
  doAssert caps.hasCollation(CollationUnicodeCasemap)

testCase serverCapabilityRawUriPreserved:
  let sc = parseServerCapability(
      "urn:ietf:params:jmap:core", Opt.some(zeroCoreCaps()), Opt.none(RawJson)
    )
    .get()
  doAssert sc.uri == "urn:ietf:params:jmap:core"

testCase parseCapabilityKindCaseNormalisation:
  ## nimIdentNormalize: first char is case-sensitive, rest is case-insensitive.
  ## Same first char ('u') with different case in the rest still resolves.
  doAssert parseCapabilityKind("urn:ietf:params:jmap:CORE") == ckCore
  ## Different first char ('U' vs 'u') does NOT match.
  doAssert parseCapabilityKind("URN:IETF:PARAMS:JMAP:CORE") == ckUnknown

testCase capabilityKindStringBacking:
  ## Table-driven: $ on string-backed enums returns the backing value.
  const cases = [
    (ckCore, "urn:ietf:params:jmap:core"),
    (ckMail, "urn:ietf:params:jmap:mail"),
    (ckSubmission, "urn:ietf:params:jmap:submission"),
    (ckVacationResponse, "urn:ietf:params:jmap:vacationresponse"),
    (ckWebsocket, "urn:ietf:params:jmap:websocket"),
    (ckMdn, "urn:ietf:params:jmap:mdn"),
    (ckSmimeVerify, "urn:ietf:params:jmap:smimeverify"),
    (ckBlob, "urn:ietf:params:jmap:blob"),
    (ckQuota, "urn:ietf:params:jmap:quota"),
    (ckContacts, "urn:ietf:params:jmap:contacts"),
    (ckCalendars, "urn:ietf:params:jmap:calendars"),
    (ckSieve, "urn:ietf:params:jmap:sieve"),
  ]
  for (kind, expectedStr) in cases:
    assertEq $kind, expectedStr

testCase serverCapabilityVendorExtension:
  let data = %*{"maxFoo": 42, "version": "1.0"}
  let sc = parseServerCapability(
      "https://vendor.example/ext", Opt.none(CoreCapabilities), Opt.some(toRaw(data))
    )
    .get()
  doAssert sc.uri == "https://vendor.example/ext"
  doAssert sc.kind == ckUnknown
