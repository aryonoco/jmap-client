# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## L2-internal envelope emitters (RFC 8620 §3.2-3.4, 3.7): ``Invocation``,
## ``Request``, ``ResultReference``, plus ``referencableKey``. A ``Response``
## is decoded by the envelope door, ``decode.decodeResponse``, which keeps
## its arguments as text; nothing here decodes.
##
## Application-facing wire-shape diagnostics are NOT here.
## The supported send-side diagnostic is ``BuiltRequest.toJson``
## (``internal/protocol/builder.nim``), modelled after SQLite's
## ``sqlite3_expanded_sql(stmt)``. The receive-side diagnostic is
## the per-handle ``setDebugCallback`` on ``JmapClient``,
## modelled after libcurl's ``CURLOPT_DEBUGFUNCTION``. This
## module retains ``*`` on ``Invocation.toJson``,
## ``Request.toJson``, and ``ResultReference.toJson`` for cross-
## internal use; the hub filter at ``internal/protocol.nim``
## keeps them out of ``import jmap_client``. ``Response.toJson``
## is deleted.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../types
import ../types/envelope

func toJson*(inv: Invocation): JsonNode =
  ## Serialise Invocation as 3-element JSON array (RFC 8620 section 3.2).
  ## Uses ``rawName`` so forward-compatible unknown method names round-trip
  ## losslessly — ``$inv.name`` would collapse them to the ``mnUnknown``
  ## symbol name. Hub-private after A16 (filtered out of
  ## ``internal/protocol.nim``); reachable to in-tree callers under
  ## direct H10 import.
  return %*[inv.rawName, inv.arguments, $inv.methodCallId]

func toJson*(r: Request): JsonNode =
  ## Serialise Request to JSON (RFC 8620 section 3.3). Hub-private
  ## after A16; reachable to ``client.performSend`` (HTTP-body
  ## construction) and to ``BuiltRequest.toJson`` (the application-
  ## facing diagnostic seam).
  var node = newJObject()
  node["using"] = %r.`using`
  var calls = newJArray()
  for inv in r.methodCalls:
    calls.add(inv.toJson())
  node["methodCalls"] = calls
  for createdIds in r.createdIds:
    var ids = newJObject()
    for k, v in createdIds:
      ids[$k] = %($v)
    node["createdIds"] = ids
  return node

func toJson*(r: ResultReference): JsonNode =
  ## Serialise ResultReference to JSON (RFC 8620 section 3.7). Hub-
  ## private after A16; reachable to ``methods.nim``'s back-reference
  ## emission paths (``GetRequest`` ``ids`` and ``SetRequest``
  ## ``destroy`` rkReference arms). Uses ``rawName`` / ``rawPath`` to
  ## preserve verbatim wire strings, including any forward-compatible
  ## unknown variants.
  return %*{"resultOf": $r.resultOf, "name": r.rawName, "path": r.rawPath}

func referencableKey*[T](fieldName: string, r: Referencable[T]): string =
  ## Returns the JSON key: plain for direct, #-prefixed for reference.
  for _ in r.asReference:
    return "#" & fieldName
  return fieldName
