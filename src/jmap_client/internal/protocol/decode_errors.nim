# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The lift of a failed decode onto the one rail. Its own module because
## ``DecodeError`` is internal: the protocol hub re-exports ``jmap_error``
## whole, and an ``except`` clause cannot drop one overload of
## ``toJmapError`` while keeping the public ones.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import results

import ../types/identifiers
import ../types/limits
import ../serialisation/serde
import ./jmap_error

func limitFault(
    limit: LimitKind, configured: int, path: JsonPath, offset: int
): LimitFault =
  ## A decode overrun's payload. The decoder writes -1 for an unknown
  ## offset; the payload says so with ``none``.
  LimitFault(
    limit: limit,
    configured: configured,
    path: path,
    offset: (if offset >= 0: Opt.some(offset) else: Opt.none(int)),
  )

func toJmapError*(e: DecodeError): JmapError =
  ## Leaf lift: a failed decode that belongs to no single method call (the
  ## session, the envelope). A limit overrun is ``jeLimit``; anything else is
  ## a malformed response.
  let v = e.violation
  case v.kind
  of svkLimit:
    jmapLimit(limitFault(v.limit, v.configured, v.path, e.offset))
  of svkWrongKind, svkNilNode, svkMissingField, svkEmptyRequired, svkArrayLength,
      svkFieldParserFailed, svkConflictingFields, svkEnumNotRecognised,
      svkDepthExceeded, svkInvalidUtf8, svkSyntax, svkTrailingData:
    jmapProtocol(protocolDecode(v))

func toJmapError*(e: DecodeError, callId: MethodCallId): JmapError =
  ## Leaf lift: a failed decode of one method call's arguments, localised to
  ## that call when it is a malformed response.
  let v = e.violation
  case v.kind
  of svkLimit:
    jmapLimit(limitFault(v.limit, v.configured, v.path, e.offset))
  of svkWrongKind, svkNilNode, svkMissingField, svkEmptyRequired, svkArrayLength,
      svkFieldParserFailed, svkConflictingFields, svkEnumNotRecognised,
      svkDepthExceeded, svkInvalidUtf8, svkSyntax, svkTrailingData:
    jmapProtocol(protocolDecode(callId, v))
