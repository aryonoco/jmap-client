# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the error types (Layer 2): ``RequestError`` (RFC 7807 problem
## details), ``MethodError`` and ``SetError`` with its payload arms.
##
## Every member the type does not know is kept in ``extras`` as the server
## sent it: for each, in wire order, the octets from the opening quote of its
## name to the end of its value, joined by commas inside one pair of braces.
## A ``SetError`` member that names a payload is known only to the arm that
## carries it; under any other ``type`` it is kept with the unknown ones.
##
## Each object is read once into a record of its wire pieces. The type is
## known only when the walk ends, so every payload member is read as it
## comes, leniently: a member of the wrong kind, or one whose value its
## constructor refuses, makes the arm fall back to ``setUnknown``, as the
## std/json decoder did. A list element of the wrong kind is the one fault that
## stands, and only under the arm that reads the list.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/errors
import ../types/identifiers
import ../types/primitives
import ./read_core

{.pragma: rd, raises: [IOError, JmapReadError].}

type
  ErrorMember = enum
    ## The members an error object may carry; ``emOther`` is any other.
    emType = "type"
    emDescription = "description"
    emStatus = "status"
    emTitle = "title"
    emDetail = "detail"
    emLimit = "limit"
    emProperties = "properties"
    emExistingId = "existingId"
    emNotFound = "notFound"
    emMaxRecipients = "maxRecipients"
    emInvalidRecipients = "invalidRecipients"
    emMaxSize = "maxSize"
    emOther

  StrayItem = object ## The first element of a string list that is not a string.
    index*: int
    kind*: JsonKind

  StringItems = object
    ## A list of strings read leniently: none when the member is not a list.
    items*: Opt[seq[string]]
    stray*: Opt[StrayItem]

  WideInt = object
    ## An integer read leniently: none for any other kind, and for one wider
    ## than 64 bits.
    value*: Opt[int64]

  ErrorWire = object ## An error object's members as sent, and where each member stands.
    rawType*: string
    description*: Opt[string]
    status*: WideInt
    title*: Opt[string]
    detail*: Opt[string]
    limit*: Opt[string]
    properties*: StringItems
    existingId*: Opt[string]
    notFound*: StringItems
    maxRecipients*: WideInt
    invalidRecipients*: StringItems
    maxSize*: WideInt
    spans*: seq[Span] ## every member, in wire order
    members*: seq[ErrorMember] ## what each of ``spans`` is
    indexOctets*: int ## what ``spans`` and ``members`` were charged
    extras*: Opt[RawJson]

const
  requestMembers = {emType, emStatus, emTitle, emDetail, emLimit}
    ## RFC 7807 has no ``description``: it is kept in ``extras``.
  methodMembers = {emType, emDescription}
  setMembers = {
    emType, emDescription, emProperties, emExistingId, emNotFound, emMaxRecipients,
    emInvalidRecipients, emMaxSize,
  }

func errorMember(key: string): ErrorMember =
  ## Which member ``key`` names.
  case key
  of "type": emType
  of "description": emDescription
  of "status": emStatus
  of "title": emTitle
  of "detail": emDetail
  of "limit": emLimit
  of "properties": emProperties
  of "existingId": emExistingId
  of "notFound": emNotFound
  of "maxRecipients": emMaxRecipients
  of "invalidRecipients": emInvalidRecipients
  of "maxSize": emMaxSize
  else: emOther

# =============================================================================
# Lenient pieces
# =============================================================================

proc readValue(r: var JmapReader, v: var WideInt) {.rd.} =
  ## An integer, or none.
  if r.kind() == jkInteger:
    r.readInt64OrNone(v.value)
  else:
    r.skipValue()
    v.value = Opt.none(int64)

proc readItems(r: var JmapReader, v: var StringItems) {.rd.} =
  ## The strings of the list at the cursor; the first element of another
  ## kind is noted and skipped with the rest of its kind.
  let count = r.countAhead()
  r.charge(seqOctets(count, sizeof(string)))
  var items = newSeqOfCap[string](count)
  v.stray = Opt.none(StrayItem)
  r.forElements(i):
    let k = r.kind()
    if k == jkString and items.len < count:
      var item = ""
      r.withIndex(i):
        readValue(r, item)
      items.add move(item)
    else:
      if k != jkString and v.stray.isNone:
        v.stray = Opt.some(StrayItem(index: i, kind: k))
      r.skipValue()
  v.items = Opt.some(move(items))

proc readValue(r: var JmapReader, v: var StringItems) {.rd.} =
  ## A list of strings, or none when the member is not a list.
  if r.kind() == jkArray:
    r.readItems(v)
  else:
    r.skipValue()
    v = StringItems(items: Opt.none(seq[string]), stray: Opt.none(StrayItem))

# =============================================================================
# The walk
# =============================================================================

proc readMemberOf(
    r: var JmapReader, w: var ErrorWire, member: ErrorMember, held: var int
) {.rd.} =
  ## Reads one known member; a repeat replaces the earlier value.
  case member
  of emType:
    r.readMember(w.rawType, $emType, held)
  of emDescription:
    r.readMember(w.description, $emDescription, held)
  of emStatus:
    r.readMember(w.status, $emStatus, held)
  of emTitle:
    r.readMember(w.title, $emTitle, held)
  of emDetail:
    r.readMember(w.detail, $emDetail, held)
  of emLimit:
    r.readMember(w.limit, $emLimit, held)
  of emProperties:
    r.readMember(w.properties, $emProperties, held)
  of emExistingId:
    r.readMember(w.existingId, $emExistingId, held)
  of emNotFound:
    r.readMember(w.notFound, $emNotFound, held)
  of emMaxRecipients:
    r.readMember(w.maxRecipients, $emMaxRecipients, held)
  of emInvalidRecipients:
    r.readMember(w.invalidRecipients, $emInvalidRecipients, held)
  of emMaxSize:
    r.readMember(w.maxSize, $emMaxSize, held)
  of emOther:
    r.skipValue()

proc walk(r: var JmapReader, w: var ErrorWire, reads: set[ErrorMember]) {.rd.} =
  ## Reads the members in ``reads``, skips the rest, and notes where every
  ## member stands. ``type`` is required and must not be empty.
  r.expectKind(jkObject)
  let count = r.countAhead()
  w.indexOctets = seqOctets(count, sizeof(Span)) + seqOctets(count, sizeof(ErrorMember))
  r.charge(w.indexOctets)
  w.spans = newSeqOfCap[Span](count)
  w.members = newSeqOfCap[ErrorMember](count)
  var held = default(array[ErrorMember, int])
  r.forMembers(key):
    let first = r.memberStart
    let member = errorMember(key)
    if member in reads:
      r.readMemberOf(w, member, held[member])
    else:
      r.skipValue()
    if w.spans.len < count:
      w.spans.add Span(a: first, b: r.consumed)
      w.members.add member
  if held[emType] == 0:
    r.failMissing($emType)
  if w.rawType.len == 0:
    r.failAt(
      $emType, SerdeViolation(kind: svkEmptyRequired, emptyFieldLabel: "type field")
    )

proc keepUnknown(
    r: var JmapReader, w: var ErrorWire, known: set[ErrorMember]
) {.raises: [JmapReadError].} =
  ## ``extras`` from every member outside ``known``.
  for i, member in w.members:
    if member in known and i < w.spans.len:
      w.spans[i] = Span(a: 0, b: 0)
  r.rawObject(w.spans, w.extras)

template readThenBuild(
    r: var JmapReader, v: untyped, members: set[ErrorMember], build: untyped
) =
  ## Walks into a fresh wire record, keeps every member outside ``members``
  ## in ``extras``, then builds. What the constructor copies is charged at
  ## twice the record, and once more for the lower-cased copy of ``type``
  ## that the kind lookup makes.
  let before = r.heldOctets
  var wire = default(ErrorWire)
  r.walk(wire, members)
  r.keepUnknown(wire, members)
  let wireOctets = r.heldOctets - before
  let copies = 2 * wireOctets + stringOctets(wire.rawType.len)
  let index = wire.indexOctets
  r.charge(copies)
  v = build(move(wire))
  # The value holds copies of the pieces, never the index of where they were.
  r.refund(copies + index)

# =============================================================================
# RequestError
# =============================================================================

func toRequestError(w: sink ErrorWire): RequestError =
  ## The problem details from their wire pieces, which die here.
  var status = Opt.none(int)
  for n in w.status.value:
    status = Opt.some(int(n))
  requestError(
    rawType = w.rawType,
    status = status,
    title = w.title,
    detail = w.detail,
    limit = w.limit,
    extras = w.extras,
  )

proc readValue*(r: var JmapReader, v: var RequestError) {.rd.} =
  ## RFC 7807 problem details, as RFC 8620 §3.6.1 uses them.
  r.readThenBuild(v, requestMembers, toRequestError)

template expectedKind*(T: type RequestError): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# MethodError
# =============================================================================

func toMethodError(w: sink ErrorWire): MethodError =
  ## The method error from its wire pieces, which die here.
  methodError(rawType = w.rawType, description = w.description, extras = w.extras)

proc readValue*(r: var JmapReader, v: var MethodError) {.rd.} =
  ## The arguments of an ``error`` response (RFC 8620 §3.6.2).
  r.readThenBuild(v, methodMembers, toMethodError)

template expectedKind*(T: type MethodError): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# SetError
# =============================================================================

func payloadMember(kind: SetErrorKind): set[ErrorMember] =
  ## The payload member the arm of ``kind`` reads, if any.
  case kind
  of setInvalidProperties, setInvalidEmail:
    {emProperties}
  of setAlreadyExists:
    {emExistingId}
  of setBlobNotFound:
    {emNotFound}
  of setTooManyRecipients:
    {emMaxRecipients}
  of setInvalidRecipients:
    {emInvalidRecipients}
  of setTooLarge:
    {emMaxSize}
  else:
    {}

proc refuseStray(
    r: var JmapReader, member: ErrorMember, items: StringItems
) {.raises: [JmapReadError].} =
  ## A list element that is not a string is refused, at its own path, by the
  ## arm that reads the list.
  for stray in items.stray:
    r.failAtItem(
      $member,
      stray.index,
      SerdeViolation(kind: svkWrongKind, expectedKind: jkString, actualKind: stray.kind),
    )

proc blobIdsOf(
    r: var JmapReader, items: StringItems, v: var Opt[seq[BlobId]]
) {.raises: [JmapReadError].} =
  ## ``notFound``'s blob ids: none when it was not a list or an id is
  ## refused, which turns the arm into ``setUnknown``.
  r.refuseStray(emNotFound, items)
  v = Opt.none(seq[BlobId])
  for raws in items.items:
    var ids = newSeqOfCap[BlobId](raws.len)
    for raw in raws:
      var id = parseBlobId(raw).valueOr:
        return
      ids.add move(id)
    v = Opt.some(move(ids))

func unsignedOf(n: WideInt): Opt[UnsignedInt] =
  ## The integer as an ``UnsignedInt``; none when it is absent or refused.
  for raw in n.value:
    for ui in parseUnsignedInt(raw).optValue:
      return Opt.some(ui)
  Opt.none(UnsignedInt)

proc buildListArm(
    r: var JmapReader, w: sink ErrorWire, kind: SetErrorKind, v: var SetError
) {.raises: [JmapReadError].} =
  ## The arms whose payload is a list; a list that was not sent makes the arm
  ## ``setUnknown``.
  case kind
  of setInvalidProperties:
    r.refuseStray(emProperties, w.properties)
    for names in w.properties.items:
      v = setErrorInvalidProperties(w.rawType, names, w.description, w.extras)
      return
  of setInvalidEmail:
    r.refuseStray(emProperties, w.properties)
    for names in w.properties.items:
      v = setErrorInvalidEmail(w.rawType, names, w.description, w.extras)
      return
  of setInvalidRecipients:
    r.refuseStray(emInvalidRecipients, w.invalidRecipients)
    for addresses in w.invalidRecipients.items:
      v = setErrorInvalidRecipients(w.rawType, addresses, w.description, w.extras)
      return
  of setBlobNotFound:
    var ids = Opt.none(seq[BlobId])
    r.blobIdsOf(w.notFound, ids)
    for found in ids:
      v = setErrorBlobNotFound(w.rawType, found, w.description, w.extras)
      return
  else:
    discard
  v = setError(w.rawType, w.description, w.extras)

func buildScalarArm(w: sink ErrorWire, kind: SetErrorKind): SetError =
  ## The arms whose payload is one value, and those with none.
  case kind
  of setAlreadyExists:
    for raw in w.existingId:
      for id in parseIdFromServer(raw).optValue:
        return setErrorAlreadyExists(w.rawType, id, w.description, w.extras)
    setError(w.rawType, w.description, w.extras)
  of setTooManyRecipients:
    for cap in unsignedOf(w.maxRecipients):
      return setErrorTooManyRecipients(w.rawType, cap, w.description, w.extras)
    setError(w.rawType, w.description, w.extras)
  of setTooLarge:
    setErrorTooLarge(w.rawType, unsignedOf(w.maxSize), w.description, w.extras)
  else:
    setError(w.rawType, w.description, w.extras)

proc readSetError(r: var JmapReader, v: var SetError) {.rd.} =
  ## Walks with every payload member read, then keeps in ``extras`` those
  ## the arm does not carry, and builds the arm.
  let before = r.heldOctets
  var wire = default(ErrorWire)
  r.walk(wire, setMembers)
  # The kind lookup lower-cases a copy of ``type``.
  r.charge(stringOctets(wire.rawType.len))
  let kind = parseSetErrorKind(wire.rawType)
  r.refund(stringOctets(wire.rawType.len))
  r.keepUnknown(wire, {emType, emDescription} + payloadMember(kind))
  let wireOctets = r.heldOctets - before
  let copies = 2 * wireOctets + stringOctets(wire.rawType.len)
  let index = wire.indexOctets
  r.charge(copies)
  case kind
  of setInvalidProperties, setInvalidEmail, setInvalidRecipients, setBlobNotFound:
    r.buildListArm(move(wire), kind, v)
  else:
    v = buildScalarArm(move(wire), kind)
  # The value holds copies of the pieces, never the index of where they were.
  r.refund(copies + index)

proc readValue*(r: var JmapReader, v: var SetError) {.rd.} =
  ## A per-item ``/set`` failure (RFC 8620 §5.3, RFC 8621 §§2.3, 4.6, 7.5).
  r.readSetError(v)

template expectedKind*(T: type SetError): JsonKind =
  ## An object.
  discard $T
  jkObject
