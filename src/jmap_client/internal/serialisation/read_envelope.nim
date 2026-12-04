# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the envelope (Layer 2): the response envelope, which keeps
## each invocation's arguments as a span (RFC 8620 §3.4), ``ResultReference``
## and the member pair that holds a ``Referencable[T]`` (RFC 8620 §3.7).

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/envelope
import ../types/identifiers
import ../types/primitives
import ./read_core
import ./read_primitives

{.pragma: rd, raises: [IOError, JmapReadError].}

# =============================================================================
# The response envelope
# =============================================================================

const
  invocationArity = 3 ## name, arguments, call id (RFC 8620 §3.2)
  methodNameLabel = "method name"

proc refuseArity(r: var JmapReader, count: int) {.raises: [JmapReadError].} =
  ## An invocation is an array of exactly three.
  if count != invocationArity:
    r.failWith(
      SerdeViolation(
        kind: svkArrayLength, expectedLen: invocationArity, actualLen: count
      )
    )

proc readName(r: var JmapReader, v: var string) {.rd.} =
  ## A method name; an empty one is refused where it stands.
  readValue(r, v)
  if v.len == 0:
    r.charge(stringOctets(methodNameLabel.len))
    r.failWith(SerdeViolation(kind: svkEmptyRequired, emptyFieldLabel: methodNameLabel))

proc readArguments(r: var JmapReader, v: var Span) {.rd.} =
  ## The arguments must start as an object; where it ends is the scanner's
  ## finding, and nothing inside it is read now.
  r.expectKind(jkObject)
  readValue(r, v)

proc readValue*(r: var JmapReader, v: var ResponseInvocation) {.rd.} =
  ## ``[name, arguments, callId]``: the name and call id read, the
  ## arguments delimited. The name moves into the invocation uncopied.
  r.expectKind(jkArray)
  r.refuseArity(r.countAhead())
  var name = ""
  var callId = default(MethodCallId)
  var arguments = Span(a: 0, b: 0)
  r.forElements(i):
    r.withIndex(i):
      case i
      of 0:
        r.readName(name)
      of 1:
        r.readArguments(arguments)
      of 2:
        readValue(r, callId)
      else:
        r.refuseArity(i + 1)
  var made = parseResponseInvocation(move(name), callId, arguments)
  case made.isOk
  of true:
    v = move(made.unsafeValue)
  of false:
    r.failInner(move(made.unsafeError))

type ResponseEnvelope* = object
  ## A response's members as sent (RFC 8620 §3.4); the door moves them, with
  ## the body, into a ``Response``.
  methodResponses*: seq[ResponseInvocation]
  createdIds*: Opt[WireMap[CreationId, Id]]
  sessionState*: JmapState

proc readValue*(r: var JmapReader, v: var ResponseEnvelope) {.rd.} =
  ## Member names are wire names; unknown members are skipped.
  r.readRecord(v)

# =============================================================================
# ResultReference
# =============================================================================

type ReferenceWire = object
  ## A result reference's members as sent; all three are required.
  resultOf*: string
  name*: string
  path*: string

proc readValue(r: var JmapReader, v: var ReferenceWire) {.rd.} =
  ## Member names are wire names.
  r.readRecord(v)

proc build(
    r: var JmapReader, wire: sink ReferenceWire, v: var ResultReference
) {.raises: [JmapReadError].} =
  ## The reference from its wire pieces, which die here. A call id the
  ## constructor refuses is reported at ``resultOf``; an empty name or path
  ## at the reference itself.
  var callId = parseMethodCallId(wire.resultOf)
  case callId.isOk
  of true:
    var made = parseResultReference(callId.unsafeValue, wire.name, wire.path)
    case made.isOk
    of true:
      v = move(made.unsafeValue)
    of false:
      r.failInner(move(made.unsafeError))
  of false:
    r.failAt(
      "resultOf",
      SerdeViolation(kind: svkFieldParserFailed, inner: move(callId.unsafeError)),
    )

proc readValue*(r: var JmapReader, v: var ResultReference) {.rd.} =
  ## A back-reference to an earlier call's result. What the constructors
  ## copy is charged at twice the wire pieces: the call id, then the
  ## reference that copies it again.
  let before = r.heldOctets
  var wire = default(ReferenceWire)
  readValue(r, wire)
  let wireOctets = r.heldOctets - before
  r.charge(2 * wireOctets)
  r.build(move(wire), v)
  r.refund(2 * wireOctets)

template expectedKind*(T: type ResultReference): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# Referencable[T]
# =============================================================================

func seen[T](held: int, value: sink T): Opt[T] =
  ## ``value`` when its member appeared (``held`` above zero), else none.
  if held > 0:
    Opt.some(value)
  else:
    Opt.none(T)

proc pick[T](
    r: var JmapReader,
    name, refName: string,
    direct: sink Opt[T],
    reference: sink Opt[ResultReference],
    v: var Referencable[T],
) {.raises: [JmapReadError].} =
  ## The one form that was sent. Both forms, or neither, is refused at the
  ## object (RFC 8620 §3.7); what a refusal copies is charged first.
  if direct.isSome and reference.isSome:
    r.charge(stringOctets(name.len) + stringOctets(refName.len))
    r.failWith(
      SerdeViolation(
        kind: svkConflictingFields,
        conflictKeyA: name,
        conflictKeyB: refName,
        conflictRule: "RFC 8620 §3.7",
      )
    )
  for target in reference:
    v = referenceTo[T](target)
    return
  for value in direct:
    v = direct(value)
    return
  const between = " or "
  r.charge(stringOctets(name.len + between.len + refName.len))
  r.failMissing(name & between & refName)

proc readReferencable*[T](
    r: var JmapReader, name: string, v: var Referencable[T]
) {.rd.} =
  ## The object at the cursor holds ``name`` as a value of ``T``, or
  ## ``#name`` as a result reference; its other members are skipped.
  mixin readValue
  r.charge(stringOctets(name.len + 1))
  let refName = "#" & name
  let before = r.heldOctets
  var direct = default(T)
  var reference = default(ResultReference)
  var directHeld = 0
  var referenceHeld = 0
  r.forMembers(key):
    if key == name:
      r.readMember(direct, name, directHeld)
    elif key == refName:
      r.readMember(reference, refName, referenceHeld)
    else:
      r.skipValue()
  let formOctets = r.heldOctets - before
  r.charge(formOctets)
  r.pick(
    name,
    refName,
    seen(directHeld, move(direct)),
    seen(referenceHeld, move(reference)),
    v,
  )
  r.refund(formOctets + stringOctets(refName.len))
