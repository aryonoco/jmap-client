# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## L2-internal canonical envelope SerDe (RFC 8620 §3.2-3.4, 3.7):
## ``Invocation``, ``Request``, ``Response``, ``ResultReference``.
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

import ./serde
import ./serde_diagnostics
import ./serde_helpers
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

func fromJson*(
    T: typedesc[Invocation], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[Invocation, SerdeViolation] =
  ## Deserialise a 3-element JSON array to Invocation (RFC 8620 section 3.2).
  discard $T # consumed for nimalyzer params rule
  ?expectKind(node, JArray, path)
  ?expectLen(node, 3, path)
  let elems = node.getElems(@[])
  let nameNode = elems[0]
  ?expectKind(nameNode, JString, path / 0)
  let name = nameNode.getStr("")
  let arguments = elems[1]
  let callIdNode = elems[2]
  ?expectKind(callIdNode, JString, path / 2)
  let callIdRaw = callIdNode.getStr("")
  ?expectKind(arguments, JObject, path / 1)
  ?nonEmptyStr(name, "method name", path / 0)
  ?nonEmptyStr(callIdRaw, "method call ID", path / 2)
  let mcid = ?wrapInner(parseMethodCallId(callIdRaw), path / 2)
  return wrapInner(parseInvocation(name, arguments, mcid), path)

func parseCreatedIds(
    node: JsonNode, path: JsonPath
): Result[Opt[seq[(CreationId, Id)]], SerdeViolation] =
  ## Parse optional createdIds from a Request or Response JSON object, as
  ## entries in wire order; each envelope keeps them in its own container.
  ## Container-strict: wrong container kind raises (design doc section 9).
  let cnode = node{"createdIds"}
  if cnode.isNil:
    return ok(Opt.none(seq[(CreationId, Id)]))
  if cnode.kind == JNull:
    return ok(Opt.none(seq[(CreationId, Id)]))
  if cnode.kind != JObject:
    return err(
      SerdeViolation(
        kind: svkWrongKind,
        path: path / "createdIds",
        expectedKind: jkObject,
        actualKind: toJsonKind(cnode.kind),
      )
    )
  var entries: seq[(CreationId, Id)] = @[]
  for k, v in cnode.pairs:
    let cid = ?wrapInner(parseCreationId(k), path / "createdIds" / k)
    ?expectKind(v, JString, path / "createdIds" / k)
    let id = ?wrapInner(parseIdFromServer(v.getStr("")), path / "createdIds" / k)
    entries.add((cid, id))
  return ok(Opt.some(entries))

func asTable(entries: Opt[seq[(CreationId, Id)]]): Opt[Table[CreationId, Id]] =
  ## A request's ``createdIds`` is the application's own map. ``Request`` has
  ## no ``==`` of its own, so two requests compare field by field, the
  ## table's capacity included; growing from ``initTable``'s default, as an
  ## application-built table does, keeps a decoded request equal to it.
  for e in entries:
    var t = initTable[CreationId, Id]()
    for (cid, id) in e:
      t[cid] = id
    return Opt.some(t)
  Opt.none(Table[CreationId, Id])

func asWireMap(entries: Opt[seq[(CreationId, Id)]]): Opt[WireMap[CreationId, Id]] =
  ## A response's ``createdIds`` is filled by the decoder.
  for e in entries:
    return Opt.some(toWireMap(e))
  Opt.none(WireMap[CreationId, Id])

func fromJson*(
    T: typedesc[Request], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[Request, SerdeViolation] =
  ## Deserialise JSON to Request (RFC 8620 section 3.3).
  discard $T # consumed for nimalyzer params rule
  ?expectKind(node, JObject, path)
  let usingNode = ?fieldJArray(node, "using", path)
  var usingSeq: seq[string] = @[]
  for i, elem in usingNode.getElems(@[]):
    ?expectKind(elem, JString, path / "using" / i)
    usingSeq.add(elem.getStr(""))
  let callsNode = ?fieldJArray(node, "methodCalls", path)
  var methodCalls: seq[Invocation] = @[]
  for i, callNode in callsNode.getElems(@[]):
    let inv = ?Invocation.fromJson(callNode, path / "methodCalls" / i)
    methodCalls.add(inv)
  let createdIds = (?parseCreatedIds(node, path)).asTable
  return wrapInner(parseRequest(usingSeq, methodCalls, createdIds), path)

func fromJson*(
    T: typedesc[Response], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[Response, SerdeViolation] =
  ## Deserialise JSON to Response (RFC 8620 section 3.4).
  discard $T # consumed for nimalyzer params rule
  ?expectKind(node, JObject, path)
  let responsesNode = ?fieldJArray(node, "methodResponses", path)
  var methodResponses: seq[Invocation] = @[]
  for i, respNode in responsesNode.getElems(@[]):
    let inv = ?Invocation.fromJson(respNode, path / "methodResponses" / i)
    methodResponses.add(inv)
  let sessionStateNode = ?fieldJString(node, "sessionState", path)
  let sessionState =
    ?wrapInner(parseJmapState(sessionStateNode.getStr("")), path / "sessionState")
  let createdIds = (?parseCreatedIds(node, path)).asWireMap
  return ok(initResponse(methodResponses, createdIds, sessionState))

func fromJson*(
    T: typedesc[ResultReference], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[ResultReference, SerdeViolation] =
  ## Deserialise JSON to ResultReference (RFC 8620 section 3.7).
  discard $T # consumed for nimalyzer params rule
  ?expectKind(node, JObject, path)
  let resultOfNode = ?fieldJString(node, "resultOf", path)
  let resultOfRaw = resultOfNode.getStr("")
  let nameNode = ?fieldJString(node, "name", path)
  let name = nameNode.getStr("")
  let pathNode = ?fieldJString(node, "path", path)
  let pathValue = pathNode.getStr("")
  let resultOf = ?wrapInner(parseMethodCallId(resultOfRaw), path / "resultOf")
  return wrapInner(parseResultReference(resultOf, name, pathValue), path)

func referencableKey*[T](fieldName: string, r: Referencable[T]): string =
  ## Returns the JSON key: plain for direct, #-prefixed for reference.
  for _ in r.asReference:
    return "#" & fieldName
  return fieldName

func fromJsonField*[T](
    fieldName: string,
    node: JsonNode,
    fromDirect: proc(n: JsonNode): T {.noSideEffect, raises: [].},
    path: JsonPath = emptyJsonPath(),
): Result[Referencable[T], SerdeViolation] =
  ## Parse a Referencable field from a JSON object.
  ## Checks "#fieldName" (reference) first, then "fieldName" (direct).
  ## Rejects when both forms are present (RFC 8620 §3.7).
  let refKey = "#" & fieldName
  let refNode = node{refKey}
  let directNode = node{fieldName}
  # RFC 8620 §3.7: reject when both direct and referenced forms are present
  if not refNode.isNil and not directNode.isNil:
    return err(
      SerdeViolation(
        kind: svkConflictingFields,
        path: path,
        conflictKeyA: fieldName,
        conflictKeyB: refKey,
        conflictRule: "RFC 8620 §3.7",
      )
    )
  if not refNode.isNil:
    ?expectKind(refNode, JObject, path / refKey)
    let resultRef = ?ResultReference.fromJson(refNode, path / refKey)
    return ok(referenceTo[T](resultRef))
  if directNode.isNil:
    return err(
      SerdeViolation(
        kind: svkMissingField, path: path, missingFieldName: fieldName & " or " & refKey
      )
    )
  let value = fromDirect(directNode)
  return ok(direct[T](value))
