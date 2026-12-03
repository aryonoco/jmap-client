# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The error vocabulary of typed decoding: a limit overrun lifts to
## ``jeLimit`` with its path and offset, every other decode fault stays
## ``jeProtocol``, and the wrong-kind violation names our own JSON kinds.

import std/json
import std/strutils

import results

import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/types/primitives
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/limits
import jmap_client/internal/types/errors
import jmap_client/internal/protocol/jmap_error
import jmap_client/internal/protocol/decode_errors

import ../mtestblock

testCase limitViolationBecomesJeLimit:
  let de = DecodeError(
    violation: SerdeViolation(
      kind: svkLimit,
      path: emptyJsonPath() / "list" / 3,
      limit: lkStringBytes,
      configured: 10,
    ),
    offset: 42,
  )
  let e = toJmapError(de)
  doAssert e.kind == jeLimit and e.limit.limit == lkStringBytes
  doAssert e.limit.configured == 10 and e.limit.offset == Opt.some(42)
  doAssert $e.limit.path == "/list/3"

testCase limitWithUnknownOffsetHasNone:
  let de = DecodeError(
    violation: SerdeViolation(
      kind: svkLimit, path: emptyJsonPath(), limit: lkDepth, configured: 300
    ),
    offset: -1,
  )
  let e = toJmapError(de, parseMethodCallId("c0").get())
  doAssert e.kind == jeLimit and e.limit.offset.isNone

testCase otherViolationsStayProtocol:
  let de = DecodeError(
    violation: SerdeViolation(kind: svkInvalidUtf8, path: emptyJsonPath()), offset: 0
  )
  doAssert toJmapError(de).kind == jeProtocol

testCase localisedViolationCarriesCallId:
  let callId = parseMethodCallId("c1").get()
  let de = DecodeError(
    violation: SerdeViolation(kind: svkTrailingData, path: emptyJsonPath()), offset: 7
  )
  let e = toJmapError(de, callId)
  case e.kind
  of jeProtocol:
    case e.protocol.kind
    of pfDecode:
      doAssert e.protocol.decodeCallId == Opt.some(callId)
    of pfMissingCall, pfMalformedError:
      doAssert false, "expected a decode fault"
  else:
    doAssert false, "expected jeProtocol"

testCase wrongKindNamesOurOwnKinds:
  let v = Id.fromJson(%*42).error()
  doAssert v.kind == svkWrongKind
  doAssert v.expectedKind == jkString and v.actualKind == jkInteger

testCase limitMessagesNameTheLimit:
  let e = toJmapError(sizeLimitExceeded("response body", 1001, 1000))
  doAssert "maxResponseBytes" in e.message
  doAssert "1000" in e.message
