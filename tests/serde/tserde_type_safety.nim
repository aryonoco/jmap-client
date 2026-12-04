# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Systematic type mismatch tests: every fromJson function tested against
## every wrong JsonNodeKind. Verifies that Layer 2 deserialisers gracefully
## reject all incorrect JSON kinds.

import std/json

import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/types/primitives
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/capabilities
import jmap_client/internal/types/session
import jmap_client/internal/types/envelope
import jmap_client/internal/types/framework
import jmap_client/internal/types/errors
import jmap_client/internal/types/raw_json

import ../massertions
import ../mfixtures
import ../mserde_fixtures
import ../mtestblock
import ../mwire_sent

const nilNode: JsonNode = nil

# =============================================================================
# A. String-backed type mismatch (expect JString)
# =============================================================================

# --- Id ---

testCase idWrongKindNil:
  assertErr Id.fromWire(nilNode)

testCase idWrongKindJNull:
  assertErr Id.fromWire(newJNull())

testCase idWrongKindJBool:
  assertErr Id.fromWire(newJBool(true))

testCase idWrongKindJInt:
  assertErr Id.fromWire(%42)

testCase idWrongKindJFloat:
  assertErr Id.fromWire(newJFloat(3.14))

testCase idWrongKindJArray:
  assertErr Id.fromWire(%*[1, 2])

testCase idWrongKindJObject:
  assertErr Id.fromWire(%*{"x": 1})

# --- AccountId ---

testCase accountIdWrongKindNil:
  assertErr AccountId.fromWire(nilNode)

testCase accountIdWrongKindJNull:
  assertErr AccountId.fromWire(newJNull())

testCase accountIdWrongKindJBool:
  assertErr AccountId.fromWire(newJBool(true))

testCase accountIdWrongKindJInt:
  assertErr AccountId.fromWire(%42)

testCase accountIdWrongKindJFloat:
  assertErr AccountId.fromWire(newJFloat(3.14))

testCase accountIdWrongKindJArray:
  assertErr AccountId.fromWire(%*[1, 2])

testCase accountIdWrongKindJObject:
  assertErr AccountId.fromWire(%*{"x": 1})

# --- JmapState ---

testCase jmapStateWrongKindNil:
  assertErr JmapState.fromWire(nilNode)

testCase jmapStateWrongKindJNull:
  assertErr JmapState.fromWire(newJNull())

testCase jmapStateWrongKindJBool:
  assertErr JmapState.fromWire(newJBool(true))

testCase jmapStateWrongKindJInt:
  assertErr JmapState.fromWire(%42)

testCase jmapStateWrongKindJFloat:
  assertErr JmapState.fromWire(newJFloat(3.14))

testCase jmapStateWrongKindJArray:
  assertErr JmapState.fromWire(%*[1, 2])

testCase jmapStateWrongKindJObject:
  assertErr JmapState.fromWire(%*{"x": 1})

# --- MethodCallId ---

testCase methodCallIdWrongKindNil:
  assertErr MethodCallId.fromWire(nilNode)

testCase methodCallIdWrongKindJNull:
  assertErr MethodCallId.fromWire(newJNull())

testCase methodCallIdWrongKindJBool:
  assertErr MethodCallId.fromWire(newJBool(true))

testCase methodCallIdWrongKindJInt:
  assertErr MethodCallId.fromWire(%42)

testCase methodCallIdWrongKindJFloat:
  assertErr MethodCallId.fromWire(newJFloat(3.14))

testCase methodCallIdWrongKindJArray:
  assertErr MethodCallId.fromWire(%*[1, 2])

testCase methodCallIdWrongKindJObject:
  assertErr MethodCallId.fromWire(%*{"x": 1})

# --- CreationId ---

testCase creationIdWrongKindNil:
  assertErr CreationId.fromWire(nilNode)

testCase creationIdWrongKindJNull:
  assertErr CreationId.fromWire(newJNull())

testCase creationIdWrongKindJBool:
  assertErr CreationId.fromWire(newJBool(true))

testCase creationIdWrongKindJInt:
  assertErr CreationId.fromWire(%42)

testCase creationIdWrongKindJFloat:
  assertErr CreationId.fromWire(newJFloat(3.14))

testCase creationIdWrongKindJArray:
  assertErr CreationId.fromWire(%*[1, 2])

testCase creationIdWrongKindJObject:
  assertErr CreationId.fromWire(%*{"x": 1})

# --- UriTemplate ---

testCase uriTemplateWrongKindNil:
  assertErr UriTemplate.fromWire(nilNode)

testCase uriTemplateWrongKindJNull:
  assertErr UriTemplate.fromWire(newJNull())

testCase uriTemplateWrongKindJBool:
  assertErr UriTemplate.fromWire(newJBool(true))

testCase uriTemplateWrongKindJInt:
  assertErr UriTemplate.fromWire(%42)

testCase uriTemplateWrongKindJFloat:
  assertErr UriTemplate.fromWire(newJFloat(3.14))

testCase uriTemplateWrongKindJArray:
  assertErr UriTemplate.fromWire(%*[1, 2])

testCase uriTemplateWrongKindJObject:
  assertErr UriTemplate.fromWire(%*{"x": 1})

# --- PropertyName ---

testCase propertyNameWrongKindNil:
  assertErr PropertyName.fromWire(nilNode)

testCase propertyNameWrongKindJNull:
  assertErr PropertyName.fromWire(newJNull())

testCase propertyNameWrongKindJBool:
  assertErr PropertyName.fromWire(newJBool(true))

testCase propertyNameWrongKindJInt:
  assertErr PropertyName.fromWire(%42)

testCase propertyNameWrongKindJFloat:
  assertErr PropertyName.fromWire(newJFloat(3.14))

testCase propertyNameWrongKindJArray:
  assertErr PropertyName.fromWire(%*[1, 2])

testCase propertyNameWrongKindJObject:
  assertErr PropertyName.fromWire(%*{"x": 1})

# --- Date ---

testCase dateWrongKindNil:
  assertErr Date.fromWire(nilNode)

testCase dateWrongKindJNull:
  assertErr Date.fromWire(newJNull())

testCase dateWrongKindJBool:
  assertErr Date.fromWire(newJBool(true))

testCase dateWrongKindJInt:
  assertErr Date.fromWire(%42)

testCase dateWrongKindJFloat:
  assertErr Date.fromWire(newJFloat(3.14))

testCase dateWrongKindJArray:
  assertErr Date.fromWire(%*[1, 2])

testCase dateWrongKindJObject:
  assertErr Date.fromWire(%*{"x": 1})

# --- UTCDate ---

testCase utcDateWrongKindNil:
  assertErr UTCDate.fromWire(nilNode)

testCase utcDateWrongKindJNull:
  assertErr UTCDate.fromWire(newJNull())

testCase utcDateWrongKindJBool:
  assertErr UTCDate.fromWire(newJBool(true))

testCase utcDateWrongKindJInt:
  assertErr UTCDate.fromWire(%42)

testCase utcDateWrongKindJFloat:
  assertErr UTCDate.fromWire(newJFloat(3.14))

testCase utcDateWrongKindJArray:
  assertErr UTCDate.fromWire(%*[1, 2])

testCase utcDateWrongKindJObject:
  assertErr UTCDate.fromWire(%*{"x": 1})

# =============================================================================
# B. Integer-backed type mismatch (expect JInt)
# =============================================================================

# --- UnsignedInt ---

testCase unsignedIntWrongKindNil:
  assertErr UnsignedInt.fromWire(nilNode)

testCase unsignedIntWrongKindJNull:
  assertErr UnsignedInt.fromWire(newJNull())

testCase unsignedIntWrongKindJBool:
  assertErr UnsignedInt.fromWire(newJBool(true))

testCase unsignedIntWrongKindJString:
  assertErr UnsignedInt.fromWire(%"42")

testCase unsignedIntWrongKindJFloat:
  assertErr UnsignedInt.fromWire(newJFloat(3.14))

testCase unsignedIntWrongKindJArray:
  assertErr UnsignedInt.fromWire(%*[1, 2])

testCase unsignedIntWrongKindJObject:
  assertErr UnsignedInt.fromWire(%*{"x": 1})

# --- JmapInt ---

testCase jmapIntWrongKindNil:
  assertErr JmapInt.fromWire(nilNode)

testCase jmapIntWrongKindJNull:
  assertErr JmapInt.fromWire(newJNull())

testCase jmapIntWrongKindJBool:
  assertErr JmapInt.fromWire(newJBool(true))

testCase jmapIntWrongKindJString:
  assertErr JmapInt.fromWire(%"42")

testCase jmapIntWrongKindJFloat:
  assertErr JmapInt.fromWire(newJFloat(3.14))

testCase jmapIntWrongKindJArray:
  assertErr JmapInt.fromWire(%*[1, 2])

testCase jmapIntWrongKindJObject:
  assertErr JmapInt.fromWire(%*{"x": 1})

# =============================================================================
# C. Object-backed type mismatch (expect JObject)
# =============================================================================

# --- CoreCapabilities ---

testCase coreCapsWrongKindNil:
  assertErr CoreCapabilities.fromWire(nilNode)

testCase coreCapsWrongKindJNull:
  assertErr CoreCapabilities.fromWire(newJNull())

testCase coreCapsWrongKindJBool:
  assertErr CoreCapabilities.fromWire(newJBool(true))

testCase coreCapsWrongKindJInt:
  assertErr CoreCapabilities.fromWire(%42)

testCase coreCapsWrongKindJFloat:
  assertErr CoreCapabilities.fromWire(newJFloat(3.14))

testCase coreCapsWrongKindJString:
  assertErr CoreCapabilities.fromWire(%"hello")

testCase coreCapsWrongKindJArray:
  assertErr CoreCapabilities.fromWire(%*[1, 2])

# --- Account ---

testCase accountWrongKindNil:
  assertErr Account.fromWire(nilNode)

testCase accountWrongKindJNull:
  assertErr Account.fromWire(newJNull())

testCase accountWrongKindJBool:
  assertErr Account.fromWire(newJBool(true))

testCase accountWrongKindJInt:
  assertErr Account.fromWire(%42)

testCase accountWrongKindJFloat:
  assertErr Account.fromWire(newJFloat(3.14))

testCase accountWrongKindJString:
  assertErr Account.fromWire(%"hello")

testCase accountWrongKindJArray:
  assertErr Account.fromWire(%*[1, 2])

# --- Request ---

testCase requestWrongKindNil:
  assertErr Request.fromJson(nilNode)

testCase requestWrongKindJNull:
  assertErr Request.fromJson(newJNull())

testCase requestWrongKindJBool:
  assertErr Request.fromJson(newJBool(true))

testCase requestWrongKindJInt:
  assertErr Request.fromJson(%42)

testCase requestWrongKindJFloat:
  assertErr Request.fromJson(newJFloat(3.14))

testCase requestWrongKindJString:
  assertErr Request.fromJson(%"hello")

testCase requestWrongKindJArray:
  assertErr Request.fromJson(%*[1, 2])

# --- Response ---

testCase responseWrongKindNil:
  assertErr Response.fromWire(nilNode)

testCase responseWrongKindJNull:
  assertErr Response.fromWire(newJNull())

testCase responseWrongKindJBool:
  assertErr Response.fromWire(newJBool(true))

testCase responseWrongKindJInt:
  assertErr Response.fromWire(%42)

testCase responseWrongKindJFloat:
  assertErr Response.fromWire(newJFloat(3.14))

testCase responseWrongKindJString:
  assertErr Response.fromWire(%"hello")

testCase responseWrongKindJArray:
  assertErr Response.fromWire(%*[1, 2])

# --- ResultReference ---

testCase resultRefWrongKindNil:
  assertErr ResultReference.fromWire(nilNode)

testCase resultRefWrongKindJNull:
  assertErr ResultReference.fromWire(newJNull())

testCase resultRefWrongKindJBool:
  assertErr ResultReference.fromWire(newJBool(true))

testCase resultRefWrongKindJInt:
  assertErr ResultReference.fromWire(%42)

testCase resultRefWrongKindJFloat:
  assertErr ResultReference.fromWire(newJFloat(3.14))

testCase resultRefWrongKindJString:
  assertErr ResultReference.fromWire(%"hello")

testCase resultRefWrongKindJArray:
  assertErr ResultReference.fromWire(%*[1, 2])

# --- Comparator ---

testCase comparatorWrongKindNil:
  assertErr Comparator.fromWire(nilNode)

testCase comparatorWrongKindJNull:
  assertErr Comparator.fromWire(newJNull())

testCase comparatorWrongKindJBool:
  assertErr Comparator.fromWire(newJBool(true))

testCase comparatorWrongKindJInt:
  assertErr Comparator.fromWire(%42)

testCase comparatorWrongKindJFloat:
  assertErr Comparator.fromWire(newJFloat(3.14))

testCase comparatorWrongKindJString:
  assertErr Comparator.fromWire(%"hello")

testCase comparatorWrongKindJArray:
  assertErr Comparator.fromWire(%*[1, 2])

# --- AddedItem ---

testCase addedItemWrongKindNil:
  assertErr AddedItem.fromWire(nilNode)

testCase addedItemWrongKindJNull:
  assertErr AddedItem.fromWire(newJNull())

testCase addedItemWrongKindJBool:
  assertErr AddedItem.fromWire(newJBool(true))

testCase addedItemWrongKindJInt:
  assertErr AddedItem.fromWire(%42)

testCase addedItemWrongKindJFloat:
  assertErr AddedItem.fromWire(newJFloat(3.14))

testCase addedItemWrongKindJString:
  assertErr AddedItem.fromWire(%"hello")

testCase addedItemWrongKindJArray:
  assertErr AddedItem.fromWire(%*[1, 2])

# --- RequestError ---

testCase requestErrorWrongKindNil:
  assertErr RequestError.fromWire(nilNode)

testCase requestErrorWrongKindJNull:
  assertErr RequestError.fromWire(newJNull())

testCase requestErrorWrongKindJBool:
  assertErr RequestError.fromWire(newJBool(true))

testCase requestErrorWrongKindJInt:
  assertErr RequestError.fromWire(%42)

testCase requestErrorWrongKindJFloat:
  assertErr RequestError.fromWire(newJFloat(3.14))

testCase requestErrorWrongKindJString:
  assertErr RequestError.fromWire(%"hello")

testCase requestErrorWrongKindJArray:
  assertErr RequestError.fromWire(%*[1, 2])

# --- MethodError ---

testCase methodErrorWrongKindNil:
  assertErr MethodError.fromWire(nilNode)

testCase methodErrorWrongKindJNull:
  assertErr MethodError.fromWire(newJNull())

testCase methodErrorWrongKindJBool:
  assertErr MethodError.fromWire(newJBool(true))

testCase methodErrorWrongKindJInt:
  assertErr MethodError.fromWire(%42)

testCase methodErrorWrongKindJFloat:
  assertErr MethodError.fromWire(newJFloat(3.14))

testCase methodErrorWrongKindJString:
  assertErr MethodError.fromWire(%"hello")

testCase methodErrorWrongKindJArray:
  assertErr MethodError.fromWire(%*[1, 2])

# --- SetError ---

testCase setErrorWrongKindNil:
  assertErr SetError.fromWire(nilNode)

testCase setErrorWrongKindJNull:
  assertErr SetError.fromWire(newJNull())

testCase setErrorWrongKindJBool:
  assertErr SetError.fromWire(newJBool(true))

testCase setErrorWrongKindJInt:
  assertErr SetError.fromWire(%42)

testCase setErrorWrongKindJFloat:
  assertErr SetError.fromWire(newJFloat(3.14))

testCase setErrorWrongKindJString:
  assertErr SetError.fromWire(%"hello")

testCase setErrorWrongKindJArray:
  assertErr SetError.fromWire(%*[1, 2])

# --- Filter[int] ---

testCase filterWrongKindNil:
  assertErr Filter[int].fromWire(nilNode)

testCase filterWrongKindJNull:
  assertErr Filter[int].fromWire(newJNull())

testCase filterWrongKindJBool:
  assertErr Filter[int].fromWire(newJBool(true))

testCase filterWrongKindJInt:
  assertErr Filter[int].fromWire(%42)

testCase filterWrongKindJFloat:
  assertErr Filter[int].fromWire(newJFloat(3.14))

testCase filterWrongKindJString:
  assertErr Filter[int].fromWire(%"hello")

testCase filterWrongKindJArray:
  assertErr Filter[int].fromWire(%*[1, 2])

# =============================================================================
# D. Array-backed type mismatch (Invocation expects JArray)
# =============================================================================

testCase invocationWrongKindNil:
  assertErr Invocation.fromJson(nilNode)

testCase invocationWrongKindJNull:
  assertErr Invocation.fromJson(newJNull())

testCase invocationWrongKindJBool:
  assertErr Invocation.fromJson(newJBool(true))

testCase invocationWrongKindJInt:
  assertErr Invocation.fromJson(%42)

testCase invocationWrongKindJFloat:
  assertErr Invocation.fromJson(newJFloat(3.14))

testCase invocationWrongKindJString:
  assertErr Invocation.fromJson(%"hello")

testCase invocationWrongKindJObject:
  assertErr Invocation.fromJson(%*{"x": 1})

# =============================================================================
# E. Enum type mismatch (FilterOperator expects JString)
# =============================================================================

testCase filterOperatorWrongKindNil:
  assertErr FilterOperator.fromWire(nilNode)

testCase filterOperatorWrongKindJNull:
  assertErr FilterOperator.fromWire(newJNull())

testCase filterOperatorWrongKindJBool:
  assertErr FilterOperator.fromWire(newJBool(true))

testCase filterOperatorWrongKindJInt:
  assertErr FilterOperator.fromWire(%42)

testCase filterOperatorWrongKindJFloat:
  assertErr FilterOperator.fromWire(newJFloat(3.14))

testCase filterOperatorWrongKindJArray:
  assertErr FilterOperator.fromWire(%*[1, 2])

testCase filterOperatorWrongKindJObject:
  assertErr FilterOperator.fromWire(%*{"x": 1})

# =============================================================================
# F. ServerCapability type mismatch (core URI expects JObject for data)
# =============================================================================

testCase serverCapCoreWrongKindNil:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", nilNode)

testCase serverCapCoreWrongKindJNull:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", newJNull())

testCase serverCapCoreWrongKindJBool:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", newJBool(true))

testCase serverCapCoreWrongKindJInt:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", %42)

testCase serverCapCoreWrongKindJFloat:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", newJFloat(3.14))

testCase serverCapCoreWrongKindJString:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", %"hello")

testCase serverCapCoreWrongKindJArray:
  assertErr ServerCapability.fromWire("urn:ietf:params:jmap:core", %*[1, 2])

# Non-core capability URIs accept any kind for rawData (pass-through).

testCase serverCapMailAcceptsNil:
  # No data at all: the nearest the wire comes to a nil node is the
  # constructor handed neither core data nor raw data, which a mail
  # capability, empty at session scope (RFC 8621 §1.3), accepts.
  let cap = parseServerCapability(
    "urn:ietf:params:jmap:mail", Opt.none(CoreCapabilities), Opt.none(RawJson)
  )
  assertOk cap
  doAssert cap.get().kind == ckMail

testCase serverCapMailAcceptsJNull:
  assertOk ServerCapability.fromWire("urn:ietf:params:jmap:mail", newJNull())

testCase serverCapMailAcceptsJBool:
  assertOk ServerCapability.fromWire("urn:ietf:params:jmap:mail", newJBool(true))

testCase serverCapMailAcceptsJInt:
  assertOk ServerCapability.fromWire("urn:ietf:params:jmap:mail", %42)

testCase serverCapMailAcceptsJString:
  assertOk ServerCapability.fromWire("urn:ietf:params:jmap:mail", %"hello")

testCase serverCapMailAcceptsJArray:
  assertOk ServerCapability.fromWire("urn:ietf:params:jmap:mail", %*[1, 2])

testCase serverCapMailAcceptsJObject:
  assertOk ServerCapability.fromWire("urn:ietf:params:jmap:mail", %*{"x": 1})

# =============================================================================
# G. Nested field wrong kinds (CoreCapabilities per-field replacement)
# =============================================================================

proc validCoreCapsJson(): JsonNode =
  ## Construct a valid CoreCapabilities JSON object for per-field testing.
  %*{
    "maxSizeUpload": 50000000,
    "maxConcurrentUpload": 8,
    "maxSizeRequest": 10000000,
    "maxConcurrentRequests": 8,
    "maxCallsInRequest": 32,
    "maxObjectsInGet": 256,
    "maxObjectsInSet": 128,
    "collationAlgorithms": ["i;ascii-numeric"],
  }

proc coreCapsWithField(field: string, value: JsonNode): JsonNode =
  ## Return a valid CoreCapabilities JSON with one field replaced.
  result = validCoreCapsJson()
  result[field] = value

testCase coreCapsFieldMaxSizeUploadWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("maxSizeUpload", %"bad"))

testCase coreCapsFieldMaxConcurrentUploadWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("maxConcurrentUpload", %"bad"))

testCase coreCapsFieldMaxSizeRequestWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("maxSizeRequest", %"bad"))

testCase coreCapsFieldMaxConcurrentRequestsWrongKind:
  assertErr CoreCapabilities.fromWire(
    coreCapsWithField("maxConcurrentRequests", %"bad")
  )

testCase coreCapsFieldMaxCallsInRequestWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("maxCallsInRequest", %"bad"))

testCase coreCapsFieldMaxObjectsInGetWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("maxObjectsInGet", %"bad"))

testCase coreCapsFieldMaxObjectsInSetWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("maxObjectsInSet", %"bad"))

testCase coreCapsFieldCollationAlgorithmsWrongKind:
  assertErr CoreCapabilities.fromWire(coreCapsWithField("collationAlgorithms", %"bad"))

# =============================================================================
# F. Cross-type confusion tests
# =============================================================================

testCase crossTypeIdAndAccountIdSameJson:
  ## Id.toJson and AccountId.toJson produce identical JSON for the same string,
  ## but both fromJson validate correctly through their respective constructors.
  let idVal = makeId("testval")
  let aidVal = makeAccountId("testval")
  let idJson = idVal.toJson()
  let aidJson = aidVal.toJson()
  # Same JSON output
  assertEq idJson.getStr(""), aidJson.getStr("")
  # Both round-trip correctly through their own type
  assertOk Id.fromWire(idJson)
  assertOk AccountId.fromWire(aidJson)

testCase distinctTypeRoundTripIsolation:
  ## Distinct types serialise identically but remain type-safe in Nim.
  ## This test verifies the serde layer preserves type semantics.
  let mcid = makeMcid("c0")
  let cid = makeCreationId("c0")
  let mcidJson = mcid.toJson()
  let cidJson = cid.toJson()
  # Same JSON string representation
  assertEq mcidJson.getStr(""), cidJson.getStr("")
  # Both round-trip through their own parsers
  assertOk MethodCallId.fromWire(mcidJson)
  assertOk CreationId.fromWire(cidJson)
