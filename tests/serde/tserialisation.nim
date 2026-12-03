# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Integration test: verifies all toJson/fromJson pairs are accessible
## through the single jmap_client/serialisation import.

import std/json

import jmap_client
import jmap_client/internal/types/envelope
import jmap_client/internal/types/session
import jmap_client/internal/types/errors
import jmap_client/internal/types/framework
import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/serialisation/serde_envelope
import jmap_client/internal/serialisation/serde_helpers
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/serialisation/serde_session

import ../massertions
import ../mfixtures
import ../mtestblock

# =============================================================================
# A. Shared helpers (from serde)
# =============================================================================

testCase sharedHelpers:
  ## Verifies that the ``SerdeViolation`` translator and ``collectExtras``
  ## flow through the ``serialisation`` re-export. Construction of a
  ## ``svkMissingField`` violation mirrors the old ``parseError`` shape
  ## check — after translation the ``typeName`` is the passed rootType.
  let v =
    SerdeViolation(kind: svkMissingField, path: emptyJsonPath(), missingFieldName: "x")
  let e = toValidationError(v, "Test")
  doAssert e.typeName == "Test"

  let node = %*{"a": 1, "extra": 2}
  let extras = collectExtras(node, ["a"], emptyJsonPath()).get()
  assertSome extras

# =============================================================================
# B. Primitive and identifier round-trips (from serde)
# =============================================================================

testCase primitiveRoundTrips:
  let id = makeId()
  assertOkEq Id.fromWire(id.toJson()), id

  let aid = makeAccountId()
  assertOkEq AccountId.fromWire(aid.toJson()), aid

  let state = makeState()
  assertOkEq JmapState.fromWire(state.toJson()), state

  let mcid = makeMcid()
  assertOkEq MethodCallId.fromWire(mcid.toJson()), mcid

  let cid = makeCreationId()
  assertOkEq CreationId.fromWire(cid.toJson()), cid

  let tmpl = makeUriTemplate()
  assertOkEq UriTemplate.fromWire(tmpl.toJson()), tmpl

  let pn = makePropertyName()
  assertOkEq PropertyName.fromWire(pn.toJson()), pn

  let d = parseDate("2014-10-30T14:12:00+08:00").get()
  assertOkEq Date.fromWire(d.toJson()), d

  let ud = parseUtcDate("2014-10-30T06:12:00Z").get()
  assertOkEq UTCDate.fromWire(ud.toJson()), ud

  let ui = zeroUint()
  assertOkEq UnsignedInt.fromWire(ui.toJson()), ui

  let ji = parseJmapInt(42).get()
  assertOkEq JmapInt.fromWire(ji.toJson()), ji

# =============================================================================
# C. Session types (from serde_session)
# =============================================================================

testCase sessionTypes:
  let caps = zeroCoreCaps()
  let rtCaps = CoreCapabilities.fromWire(caps.toJson()).get()
  doAssert coreCapEq(rtCaps, caps), "CoreCapabilities round-trip values differ"

  let acct = parseAccount("test", isPersonal = true, isReadOnly = false, @[]).get()
  assertOkEq Account.fromWire(acct.toJson()), acct

# =============================================================================
# D. Envelope types (from serde_envelope)
# =============================================================================

testCase envelopeTypes:
  let inv = makeInvocation()
  assertOkEq Invocation.fromJson(inv.toJson()), inv

  let rref = makeResultReference()
  assertOkEq ResultReference.fromWire(rref.toJson()), rref

  let req = makeRequest()
  assertOk Request.fromJson(req.toJson())

  let key = referencableKey("ids", direct(42))
  doAssert key == "ids"

# =============================================================================
# E. Framework types (from serde_framework)
# =============================================================================

testCase frameworkTypes:
  assertOkEq FilterOperator.fromWire(foAnd.toJson()), foAnd

  let comp = makeComparator()
  assertOk Comparator.fromWire(comp.toJson())

  let item = makeAddedItem()
  assertOk AddedItem.fromWire(item.toJson())

# =============================================================================
# F. Error types (from serde_errors)
# =============================================================================

testCase errorTypes:
  let re = makeRequestError()
  assertOkEq RequestError.fromWire(re.toJson()), re

  let me = makeMethodError()
  assertOkEq MethodError.fromWire(me.toJson()), me

  let se = setError("forbidden")
  assertOk SetError.fromWire(se.toJson())

# =============================================================================
# G. All type pairs accessible — comprehensive verification
# =============================================================================

testCase allTypePairsAccessible:
  ## Every toJson/fromJson pair callable through the serialisation re-export.
  # ServerCapability (requires uri parameter)
  let capData = newJObject()
  let cap = ServerCapability.fromWire("urn:ietf:params:jmap:mail", capData).get()
  discard cap.toJson()
  # AccountCapabilityEntry (requires uri parameter). Use a vendor URI
  # so the typed-payload schemas don't gate construction.
  let entry =
    AccountCapabilityEntry.fromWire("https://vendor.example/ext", newJObject()).get()
  discard entry.toJson()
  # Session (full round-trip via golden JSON)
  let sj = goldenSessionJson()
  let session = Session.fromWire(sj).get()
  discard session.toJson()
