# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Test-side decode helper: the tests reach the typed reader through the
## same door the library does, from either a ``JsonNode`` literal (the
## shape the existing fixtures hold) or wire text.

{.push raises: [].}

import std/json
import std/strutils

import results

import jmap_client/internal/mail/decode_mail
import jmap_client/internal/protocol/dispatch
import jmap_client/internal/types/envelope
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/primitives
import jmap_client/internal/serialisation/serde_envelope
import jmap_client/internal/types/account_capability_schemas
import jmap_client/internal/types/capabilities
import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/types/limits
import jmap_client/internal/mail/headers

export decode_mail, limits

func prefixed(path: JsonPath, v: SerdeViolation): SerdeViolation =
  ## ``v`` with ``path`` in front of its own path, as if the literal had
  ## been decoded where ``path`` points.
  result = v
  result.path = JsonPath(rawValue: path.rawValue & v.path.rawValue)

const byteOrderMark = "\xEF\xBB\xBF"

proc wholeText[T](
    target: typedesc[T], text: string, limits: Limits
): Result[T, DecodeError] =
  ## The text through ``decodeMethod``, the door dispatch takes, over a span
  ## of all of it but a leading byte-order mark.
  discard $target
  let first = if text.startsWith(byteOrderMark): byteOrderMark.len else: 0
  decodeMethod(T, text, Span(a: first, b: text.len), limits)

proc fromWire*[T](
    target: typedesc[T], node: JsonNode, path = emptyJsonPath()
): Result[T, SerdeViolation] =
  ## Renders the literal, decodes it under ``defaultLimits()`` and puts
  ## ``path`` in front of a violation's own path. A nil node, which the tree
  ## decoders refused as absent, renders as an empty body: on the wire there
  ## is nothing else it could be.
  let text =
    if node.isNil:
      ""
    else:
      $node
  let decoded = wholeText(target, text, defaultLimits())
  if decoded.isOk:
    let value = decoded.get()
    ok(value)
  else:
    err(prefixed(path, decoded.error().violation))

proc fromWireText*[T](
    target: typedesc[T], text: string, limits = defaultLimits()
): Result[T, DecodeError] =
  ## Decodes wire text as it stands, octet for octet.
  wholeText(target, text, limits)

type UriKeyed[T] = object
  ## A capability as it travels: the one member of an object, named by its
  ## URI. It has no reader of its own without that URI.
  value*: T

proc readValue*[T](
    r: var JmapReader, v: var UriKeyed[T]
) {.raises: [IOError, JmapReadError].} =
  ## The capability in the object's one member.
  r.forMembers(wireKey):
    let uri = wireKey
    r.withMember(uri):
      r.readCapability(uri, v.value)

proc fromWire*[T: ServerCapability | AccountCapabilityEntry](
    target: typedesc[T], uri: string, node: JsonNode, path = emptyJsonPath()
): Result[T, SerdeViolation] =
  ## The capability ``uri`` whose data is the literal, read as the member it
  ## is on the wire; a violation's path starts inside the data, after
  ## ``path``. A nil node, data no wire can carry, renders as an empty body.
  let text =
    if node.isNil:
      ""
    else:
      $(%*{uri: node})
  let decoded = decodeBody[UriKeyed[target]](text, defaultLimits())
  if decoded.isOk:
    let value = decoded.get().value.value
    ok(value)
  else:
    var v = decoded.error().violation
    if v.path.rawValue.len > 0:
      v.path = JsonPath(rawValue: v.path.rawValue[1 .. ^1])
    err(prefixed(path, v))

type FormKeyed = object
  ## A parsed header value as it travels: the value of a member that names
  ## its form. It has no reader of its own without that form.
  value*: HeaderValue

proc readValue*(
    r: var JmapReader, v: var FormKeyed
) {.raises: [IOError, JmapReadError].} =
  ## The header value in the object's one member, named by its form.
  r.forMembers(wireKey):
    let form = parseHeaderForm(wireKey).valueOr:
      r.failInner(error)
    r.withMember($form):
      r.readHeaderValue(form, v.value)

proc fromWire*(
    target: typedesc[HeaderValue],
    form: HeaderForm,
    node: JsonNode,
    path = emptyJsonPath(),
): Result[HeaderValue, SerdeViolation] =
  ## The literal read as a header value of ``form``; a violation's path
  ## starts at the value, after ``path``.
  discard $target
  let text = $(%*{$form: node})
  let decoded = decodeBody[FormKeyed](text, defaultLimits())
  if decoded.isOk:
    let value = decoded.get().value.value
    ok(value)
  else:
    var v = decoded.error().violation
    if v.path.rawValue.len > 0:
      v.path = JsonPath(rawValue: v.path.rawValue[1 .. ^1])
    err(prefixed(path, v))

proc fromWireText*[T: ServerCapability | AccountCapabilityEntry](
    target: typedesc[T], uri: string, data: string
): Result[T, DecodeError] =
  ## The capability ``uri`` whose data is ``data``, octet for octet, read as
  ## the member it is on the wire.
  let text = "{" & $(%uri) & ":" & data & "}"
  let decoded = decodeBody[UriKeyed[target]](text, defaultLimits())
  if decoded.isOk:
    let value = decoded.get().value.value
    ok(value)
  else:
    err(decoded.error())

proc dispatchedFrom*(
    node: JsonNode, builderId: BuilderId, limits = defaultLimits()
): DispatchedResponse =
  ## Renders the literal, decodes it through the envelope door and wraps it
  ## as ``client.send`` would. The literal must be a well-formed response: a
  ## test of a broken envelope calls ``decodeResponse`` itself.
  let decoded = decodeResponse($node, limits)
  doAssert decoded.isOk, "dispatchedFrom: " & $decoded.error().violation.kind
  initDispatchedResponse(decoded.get(), builderId, limits)

proc fromWire*(
    target: typedesc[Response], node: JsonNode, path = emptyJsonPath()
): Result[Response, SerdeViolation] =
  ## Renders the literal and decodes it through the envelope door, which
  ## keeps the arguments as text; a violation's path follows ``path``. A
  ## nil node renders as an empty body, as for every other ``fromWire``.
  discard $target
  let text =
    if node.isNil:
      ""
    else:
      $node
  let decoded = decodeResponse(text, defaultLimits())
  if decoded.isOk:
    let value = decoded.get()
    ok(value)
  else:
    err(prefixed(path, decoded.error().violation))

proc responseFrom*(
    invocations: openArray[Invocation],
    createdIds: Opt[WireMap[CreationId, Id]],
    state: JmapState,
): Response =
  ## The invocations rendered as a response body and decoded through the
  ## envelope door, so the response keeps text and spans as a received one
  ## does.
  var calls = newJArray()
  for inv in invocations:
    calls.add(inv.toJson())
  var node = %*{"methodResponses": calls, "sessionState": $state}
  for ids in createdIds:
    var m = newJObject()
    for k, v in ids:
      m[$k] = %($v)
    node["createdIds"] = m
  let decoded = decodeResponse($node, defaultLimits())
  doAssert decoded.isOk, "responseFrom: " & $decoded.error().violation.kind
  decoded.get()

proc argumentsNode*(r: Response, index: int): JsonNode =
  ## The arguments of invocation ``index`` parsed as a tree, for a test that
  ## reads them member by member; nil when they are not JSON ``std/json``
  ## reads.
  try:
    parseJson(r.argumentsText(index))
  except CatchableError:
    nil
