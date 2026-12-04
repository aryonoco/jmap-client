# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Tree decoders of the two types the library only sends: ``Request`` and
## the request-side ``Invocation``. Both hold their arguments as a
## ``JsonNode``, and nothing the library's decoder returns may reach a
## ``std/json`` value, so these left ``src/`` with the other tree decoders.
## The tests that take a built request apart, or round-trip one, use them.

{.push raises: [].}

import std/json
import std/tables

import results

import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/types/envelope
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/primitives
import jmap_client/internal/types/validation

func kindOf(k: JsonNodeKind): JsonKind =
  ## The tree's node kind as a violation names it.
  case k
  of JNull: jkNull
  of JBool: jkBool
  of JInt: jkInteger
  of JFloat: jkNumber
  of JString: jkString
  of JArray: jkArray
  of JObject: jkObject

func expectKind(
    node: JsonNode, expected: JsonNodeKind, path: JsonPath
): Result[void, SerdeViolation] =
  ## ``node`` is of ``expected`` kind; an absent node reads as ``null``.
  let actual = if node.isNil: JNull else: node.kind
  if actual != expected:
    return err(
      SerdeViolation(
        kind: svkWrongKind,
        path: path,
        expectedKind: kindOf(expected),
        actualKind: kindOf(actual),
      )
    )
  ok()

func member(
    node: JsonNode, key: string, expected: JsonNodeKind, path: JsonPath
): Result[JsonNode, SerdeViolation] =
  ## A required member of ``expected`` kind.
  let child = node{key}
  if child.isNil:
    return err(SerdeViolation(kind: svkMissingField, path: path, missingFieldName: key))
  ?expectKind(child, expected, path / key)
  ok(child)

func nonEmpty(s, label: string, path: JsonPath): Result[void, SerdeViolation] =
  ## A string the wire may not leave empty.
  if s.len == 0:
    return
      err(SerdeViolation(kind: svkEmptyRequired, path: path, emptyFieldLabel: label))
  ok()

func inner[T](
    r: Result[T, ValidationError], path: JsonPath
): Result[T, SerdeViolation] =
  ## A constructor's refusal, at ``path``.
  if r.isOk:
    return ok(r.get())
  err(SerdeViolation(kind: svkFieldParserFailed, path: path, inner: r.error))

func fromJson*(
    T: typedesc[Invocation], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[Invocation, SerdeViolation] =
  ## A 3-element JSON array as an Invocation (RFC 8620 §3.2).
  discard $T
  ?expectKind(node, JArray, path)
  if node.len != 3:
    return err(
      SerdeViolation(
        kind: svkArrayLength, path: path, expectedLen: 3, actualLen: node.len
      )
    )
  let elems = node.getElems(@[])
  ?expectKind(elems[0], JString, path / 0)
  ?expectKind(elems[2], JString, path / 2)
  ?expectKind(elems[1], JObject, path / 1)
  let name = elems[0].getStr("")
  let callIdRaw = elems[2].getStr("")
  ?nonEmpty(name, "method name", path / 0)
  ?nonEmpty(callIdRaw, "method call ID", path / 2)
  let mcid = ?inner(parseMethodCallId(callIdRaw), path / 2)
  inner(parseInvocation(name, elems[1], mcid), path)

func createdIdsOf(
    node: JsonNode, path: JsonPath
): Result[Opt[Table[CreationId, Id]], SerdeViolation] =
  ## The optional ``createdIds``: absent and ``null`` are none, another kind
  ## is refused. Grown from ``initTable``'s default, as an application-built
  ## table is, so a decoded request compares equal to the one built.
  let cnode = node{"createdIds"}
  if cnode.isNil or cnode.kind == JNull:
    return ok(Opt.none(Table[CreationId, Id]))
  ?expectKind(cnode, JObject, path / "createdIds")
  var t = initTable[CreationId, Id]()
  for k, v in cnode.pairs:
    let cid = ?inner(parseCreationId(k), path / "createdIds" / k)
    ?expectKind(v, JString, path / "createdIds" / k)
    t[cid] = ?inner(parseIdFromServer(v.getStr("")), path / "createdIds" / k)
  ok(Opt.some(t))

func fromJson*(
    T: typedesc[Request], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[Request, SerdeViolation] =
  ## A JSON object as a Request (RFC 8620 §3.3).
  discard $T
  ?expectKind(node, JObject, path)
  let usingNode = ?member(node, "using", JArray, path)
  var usingSeq: seq[string] = @[]
  for i, elem in usingNode.getElems(@[]):
    ?expectKind(elem, JString, path / "using" / i)
    usingSeq.add(elem.getStr(""))
  let callsNode = ?member(node, "methodCalls", JArray, path)
  var methodCalls: seq[Invocation] = @[]
  for i, callNode in callsNode.getElems(@[]):
    methodCalls.add(?Invocation.fromJson(callNode, path / "methodCalls" / i))
  let createdIds = ?createdIdsOf(node, path)
  inner(parseRequest(usingSeq, methodCalls, createdIds), path)
