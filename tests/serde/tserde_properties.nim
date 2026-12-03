# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Algebraic property tests for Layer 2 serialisation. Verifies fundamental
## mathematical laws: round-trip (fromJson . toJson = id), totality (fromJson
## never crashes on arbitrary input), idempotence (toJson . fromJson . toJson
## = toJson), and composition chain error propagation.

import std/json
import std/random
import std/tables

import jmap_client/internal/types/methods_enum
import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_envelope
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/serialisation/serde_session
import jmap_client/internal/serialisation/serde_framework
import jmap_client/internal/types/primitives
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/capabilities
import jmap_client/internal/types/session
import jmap_client/internal/types/envelope
import jmap_client/internal/types/framework
import jmap_client/internal/types/errors
import jmap_client/internal/types/validation

import ../massertions
import ../mfixtures
import ../mproperty
import ../mserde_fixtures
import ../mtestblock

# =============================================================================
# A. Round-trip properties: fromJson(toJson(x)) == x
# =============================================================================

checkProperty "CoreCapabilities serde round-trip":
  let original = rng.genCoreCapabilities()
  let rt = CoreCapabilities.fromJson(original.toJson()).get()
  doAssert coreCapEq(rt, original), "CoreCapabilities round-trip values differ"

checkProperty "ServerCapability serde round-trip":
  let original = rng.genServerCapability()
  let rt = ServerCapability.fromJson(original.uri, original.toJson()).get()
  doAssert capEq(rt, original), "ServerCapability round-trip values differ"

checkProperty "Account serde round-trip":
  let original = rng.genAccount()
  discard Account.fromJson(original.toJson())

checkPropertyN "Session serde round-trip", ThoroughTrials:
  let original = rng.genSession()
  let j = original.toJson()
  let v = Session.fromJson(j).get()
  doAssert v.username == original.username
  doAssert v.apiUrl == original.apiUrl
  doAssert v.state == original.state
  doAssert v.capabilities().len == original.capabilities().len
  doAssert capsEq(v.capabilities(), original.capabilities())

checkProperty "Invocation serde round-trip (complex args)":
  let original = rng.genInvocationWithArgs()
  let v = Invocation.fromJson(original.toJson()).get()
  doAssert v.name == original.name
  doAssert v.arguments == original.arguments
  doAssert v.methodCallId == original.methodCallId

checkPropertyN "Request serde round-trip", ThoroughTrials:
  let original = rng.genRequest()
  let v = Request.fromJson(original.toJson()).get()
  doAssert v.`using` == original.`using`
  doAssert v.methodCalls.len == original.methodCalls.len
  for i in 0 ..< v.methodCalls.len:
    doAssert v.methodCalls[i].name == original.methodCalls[i].name
    doAssert v.methodCalls[i].methodCallId == original.methodCalls[i].methodCallId
    doAssert v.methodCalls[i].arguments == original.methodCalls[i].arguments
  doAssert v.createdIds.isSome == original.createdIds.isSome

checkProperty "Filter[int] serde round-trip":
  let original = rng.genFilter(4)
  let rt = Filter[int].fromWire(original.toJson()).get()
  doAssert filterEq(rt, original), "Filter round-trip values differ"

checkProperty "Comparator serde round-trip":
  let original = rng.genComparator()
  let v = Comparator.fromWire(original.toJson()).get()
  doAssert v.property == original.property
  doAssert v.direction == original.direction
  doAssert v.collation == original.collation

checkProperty "AddedItem serde round-trip":
  let original = rng.genAddedItem()
  let v = AddedItem.fromWire(original.toJson()).get()
  doAssert v.id == original.id
  doAssert v.index == original.index

checkProperty "RequestError serde round-trip":
  let original = rng.genRequestError()
  assertOkEq RequestError.fromWire(original.toJson()), original

checkProperty "MethodError serde round-trip":
  let original = rng.genMethodError()
  assertOkEq MethodError.fromWire(original.toJson()), original

checkProperty "SetError serde round-trip":
  let original = rng.genSetError()
  let rt = SetError.fromWire(original.toJson()).get()
  doAssert setErrorEq(rt, original), "SetError round-trip values differ"

checkProperty "ResultReference serde round-trip":
  let mcidStr = "c" & $rng.rand(0 .. 99)
  let mcid = parseMethodCallId(mcidStr).get()
  const paths = [rpIds, rpListIds, rpAddedIds, rpCreated, rpUpdated]
  const names = [mnMailboxGet, mnEmailQuery, mnThreadGet]
  let original = initResultReference(
    resultOf = mcid, name = rng.oneOf(names), path = rng.oneOf(paths)
  )
  assertOkEq ResultReference.fromWire(original.toJson()), original

# =============================================================================
# B. Totality properties: fromJson never crashes on arbitrary input
# =============================================================================

checkPropertyN "CoreCapabilities.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  discard CoreCapabilities.fromJson(node)
checkPropertyN "ServerCapability.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  const uris = [
    "urn:ietf:params:jmap:core", "urn:ietf:params:jmap:mail",
    "https://vendor.example.com/ext", "",
  ]
  discard ServerCapability.fromJson(rng.oneOf(uris), node)
checkPropertyN "Account.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  discard Account.fromJson(node)
checkPropertyN "Session.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonObject(2)
  discard Session.fromJson(node)
checkPropertyN "Invocation.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  discard Invocation.fromJson(node)
checkPropertyN "Request.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonObject(2)
  discard Request.fromJson(node)
checkPropertyN "Response.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonObject(2)
  discard Response.fromJson(node)
checkPropertyN "ResultReference.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  discard ResultReference.fromWire(node)
checkPropertyN "FilterOperator.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(1)
  discard FilterOperator.fromWire(node)
checkPropertyN "Filter[int].fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(3)
  discard Filter[int].fromWire(node)
checkPropertyN "Comparator.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  discard Comparator.fromWire(node)
checkPropertyN "AddedItem.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(2)
  discard AddedItem.fromWire(node)
checkPropertyN "RequestError.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonObject(2)
  discard RequestError.fromWire(node)
checkPropertyN "MethodError.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonObject(2)
  discard MethodError.fromWire(node)
checkPropertyN "SetError.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonObject(2)
  discard SetError.fromWire(node)
# Primitive/identifier totality (fromJson with arbitrary JSON kinds)
checkPropertyN "Id.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(1)
  discard Id.fromWire(node)
checkPropertyN "UnsignedInt.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(1)
  discard UnsignedInt.fromWire(node)
checkPropertyN "JmapInt.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(1)
  discard JmapInt.fromWire(node)
checkPropertyN "Date.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(1)
  discard Date.fromWire(node)
checkPropertyN "UTCDate.fromJson never crashes on arbitrary JSON", QuickTrials:
  let node = rng.genArbitraryJsonNode(1)
  discard UTCDate.fromWire(node)
# =============================================================================
# C. Idempotence: toJson(fromJson(toJson(x))) == toJson(x)
# =============================================================================

checkProperty "CoreCapabilities serialisation idempotence":
  let original = rng.genCoreCapabilities()
  let j1 = original.toJson()
  let parsed = CoreCapabilities.fromJson(j1).get()
  let reparsed = CoreCapabilities.fromJson(parsed.toJson()).get()
  doAssert coreCapEq(parsed, reparsed), "CoreCapabilities idempotence failed"

checkProperty "RequestError serialisation idempotence":
  let original = rng.genRequestError()
  let j1 = original.toJson()
  let parsed = RequestError.fromWire(j1).get()
  let j2 = parsed.toJson()
  doAssert $j1 == $j2, "RequestError idempotence failed"

checkProperty "MethodError serialisation idempotence":
  let original = rng.genMethodError()
  let j1 = original.toJson()
  let parsed = MethodError.fromWire(j1).get()
  let j2 = parsed.toJson()
  doAssert $j1 == $j2, "MethodError idempotence failed"

checkProperty "Comparator serialisation idempotence":
  let original = rng.genComparator()
  let j1 = original.toJson()
  let parsed = Comparator.fromWire(j1).get()
  let j2 = parsed.toJson()
  doAssert $j1 == $j2, "Comparator idempotence failed"

checkProperty "AddedItem serialisation idempotence":
  let original = rng.genAddedItem()
  let j1 = original.toJson()
  let parsed = AddedItem.fromWire(j1).get()
  let j2 = parsed.toJson()
  doAssert $j1 == $j2, "AddedItem idempotence failed"

checkProperty "Invocation serialisation idempotence":
  let original = rng.genInvocationWithArgs()
  let j1 = original.toJson()
  let parsed = Invocation.fromJson(j1).get()
  let j2 = parsed.toJson()
  doAssert $j1 == $j2, "Invocation idempotence failed"

# =============================================================================
# D. Composition chain error propagation
# =============================================================================

testCase compositionSessionNestedError:
  ## Session -> ServerCapability -> CoreCapabilities -> UnsignedInt:
  ## Invalid UnsignedInt at bottom should propagate to Session.fromJson error.
  var j = validSessionJson()
  j["capabilities"]["urn:ietf:params:jmap:core"]["maxSizeUpload"] = %(-1)
  assertErr Session.fromJson(j)
  assertErrType Session.fromJson(j), "UnsignedInt"

testCase compositionSessionMissingCoreCaps:
  ## Session without ckCore capability should fail at Session validation.
  var j = validSessionJson()
  j["capabilities"] = %*{"urn:ietf:params:jmap:mail": {}}
  assertErr Session.fromJson(j)
  assertErrContains Session.fromJson(j), "capabilities must include"

testCase compositionRequestNestedError:
  ## Request -> Invocation -> MethodCallId: invalid mcid should propagate.
  let j =
    %*{"using": ["urn:ietf:params:jmap:core"], "methodCalls": [["Mailbox/get", {}, ""]]}
  assertErr Request.fromJson(j)
  assertErrContains Request.fromJson(j), "must not be empty"

testCase compositionSetErrorVariantPreservation:
  ## SetError invalidProperties variant: properties list survives round-trip.
  let original =
    setErrorInvalidProperties("invalidProperties", @["from", "subject", "to"])
  let v = SetError.fromWire(original.toJson()).get()
  doAssert v.kind == setInvalidProperties
  assertEq v.properties.len, 3
  doAssert "from" in v.properties
  doAssert "subject" in v.properties
  doAssert "to" in v.properties

testCase compositionSetErrorAlreadyExistsPreservation:
  ## SetError alreadyExists variant: existingId survives round-trip.
  let eid = parseIdFromServer("msg42").get()
  let original = setErrorAlreadyExists("alreadyExists", eid)
  let v = SetError.fromWire(original.toJson()).get()
  doAssert v.kind == setAlreadyExists
  assertEq $v.existingId, "msg42"
