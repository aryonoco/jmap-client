# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of an Email's body structure and decoded body values (RFC 8621
## §4.1.4): the part identifier, the disposition, the body part and the
## body value.
##
## Whether a part is a container decides which of its members are read: a
## container's children, a leaf's ``partId``, ``blobId`` and required
## ``size``. That is the part's ``type``, which may stand anywhere among its
## members, so the scanner looks it up before the part is walked. What the
## other kind would carry is skipped unread, as the std/json decoder never read
## it.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/identifiers
import ../types/primitives
import ../types/validation
import ../serialisation/read_core
import ../serialisation/read_primitives
import ./body
import ./headers
import ./read_headers

# The generic list reader finds the header reader by mixin where it is
# instantiated; an instance made earlier elsewhere is reused, so the import
# alone may count as unused. Re-exported, it always counts.
export read_headers

{.pragma: rd, raises: [IOError, JmapReadError].}

const
  messageOctets = 96 ## Longer than any message the disposition's constructor composes.
  decimalOctets = 20
    ## The longest decimal rendering of an ``int64``, which an integer
    ## constructor puts into its refusal.
  tooDeep = "body parts nested more than " & $MaxBodyPartDepth & " deep"
  partCap = $MaxBodyPartDepth
    ## The refusal's value: the cap is a constructor refusal, not a
    ## violation kind of its own, so the value names the bound passed. A
    ## constant, so the refusal allocates nothing for it.

defineStringReader(PartId, parsePartIdFromServer)

# =============================================================================
# ContentDisposition
# =============================================================================

func dispositionWork(rawLen: int): int =
  ## What the disposition's constructor may allocate: its lower-cased copy
  ## and the normalised copy its kind lookup makes, or a refusal holding the
  ## token and its message.
  let one = stringOctets(rawLen)
  let copies =
    if one > int.high div 2:
      int.high
    else:
      2 * one
  if copies > int.high - stringOctets(messageOctets):
    int.high
  else:
    copies + stringOctets(messageOctets)

proc readValue*(r: var JmapReader, v: var ContentDisposition) {.rd.} =
  ## An RFC 2183 disposition, lower-cased; an extension keeps its
  ## lower-cased token.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let work = dispositionWork(raw.len)
  r.charge(work)
  var outcome = parseContentDisposition(raw)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  let kept =
    case v.kind
    of cdExtension:
      stringOctets(raw.len)
    of cdInline, cdAttachment:
      0
  raw = ""
  r.refund(work - kept + rawOctets)

template expectedKind*(T: type ContentDisposition): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# EmailBodyPart
# =============================================================================

const
  multipartPrefix = "multipart/"
  textPrefix = "text/"
  implicitCharset = "us-ascii"
    ## RFC 8621 §4.1.4: a ``text/*`` part that names no charset is
    ## ``us-ascii``.

type
  PartWire = object ## The members every part may carry, whatever its kind, as sent.
    `type`*: string
    headers*: Opt[seq[EmailHeader]]
    name*: Opt[string]
    disposition*: Opt[ContentDisposition]
    cid*: Opt[string]
    language*: Opt[seq[string]]
    location*: Opt[string]
    charset*: Opt[string]

  PartTail = object ## The members of one kind of part, read only for that kind.
    subParts*: seq[EmailBodyPart]
    partId*: PartId
    blobId*: BlobId
    size*: UnsignedInt

  TailMember = enum
    tmSubParts
    tmPartId
    tmBlobId
    tmSize

func startsWithFolded(s, prefix: string): bool =
  ## Whether ``s`` begins with the small-letter ``prefix``, ASCII letters
  ## compared without regard to case, as ``toLowerAscii`` would compare
  ## them; nothing is allocated.
  if s.len < prefix.len:
    return false
  for i, c in prefix:
    let folded =
      if s[i] in {'A' .. 'Z'}:
        char(ord(s[i]) + (ord('a') - ord('A')))
      else:
        s[i]
    if folded != c:
      return false
  true

template tailMember(
    r: var JmapReader, field: untyped, name: string, held: var int, reading: untyped
) =
  ## Reads one member of the part's kind with ``reading``. As a record's
  ## member: a repeat replaces the value and refunds the old one; ``held``
  ## is what it holds charged, plus one, and zero until it is seen.
  if held > 0:
    field = default(typeof(field))
    r.refund(held - 1)
  let before = r.heldOctets
  r.withMember(name):
    reading
  held = max(r.heldOctets - before, 0) + 1

proc readPart(r: var JmapReader, depth: int, v: var EmailBodyPart) {.rd.}
  ## A part and its children; defined below, as it recurses through
  ## ``readSubParts``.

proc readSubParts(r: var JmapReader, depth: int, v: var seq[EmailBodyPart]) {.rd.} =
  ## A container's children, counted, charged and allocated once; ``null``
  ## or another kind reads as no children, as the std/json decoder read it.
  if r.kind() != jkArray:
    r.skipValue()
    v = @[]
    return
  let count = r.countAhead()
  r.charge(seqOctets(count, sizeof(EmailBodyPart)))
  var items = newSeqOfCap[EmailBodyPart](count)
  r.forElements(i):
    if i >= count:
      r.failWith(
        SerdeViolation(
          kind: svkSyntax, syntaxDetail: "more items than the scanner counted"
        )
      )
    var item = default(EmailBodyPart)
    r.withIndex(i):
      r.readPart(depth, item)
    items.add move(item)
  v = move(items)

proc readContainerSize(r: var JmapReader, v: var UnsignedInt) {.rd.} =
  ## A container's size, which RFC 8621 §4.1.4 gives every part but servers
  ## omit: anything but an integer reads as zero, as does an integer too wide
  ## for 64 bits, which ``std/json`` kept as text. Only a refusal allocates,
  ## the rendered number, so that is charged for the call and given back.
  v = default(UnsignedInt)
  if r.kind() != jkInteger:
    r.skipValue()
    return
  var raw = Opt.none(int64)
  r.readInt64OrNone(raw)
  for n in raw:
    r.charge(stringOctets(decimalOctets))
    var outcome = parseUnsignedInt(n)
    case outcome.isOk
    of true:
      v = outcome.unsafeValue
    of false:
      r.failInner(move(outcome.unsafeError))
    r.refund(stringOctets(decimalOctets))

template readTail(
    r: var JmapReader,
    key: string,
    container: bool,
    depth: int,
    tail: var PartTail,
    held: var array[TailMember, int],
) =
  ## A member the part's record does not name: one of its kind, read; one of
  ## the other kind, or unknown, skipped.
  case key
  of "subParts":
    if container:
      r.tailMember(tail.subParts, key, held[tmSubParts]):
        r.readSubParts(depth - 1, tail.subParts)
    else:
      r.skipValue()
  of "partId":
    if container:
      r.skipValue()
    else:
      r.tailMember(tail.partId, key, held[tmPartId]):
        readValue(r, tail.partId)
  of "blobId":
    if container:
      r.skipValue()
    else:
      r.tailMember(tail.blobId, key, held[tmBlobId]):
        readValue(r, tail.blobId)
  of "size":
    r.tailMember(tail.size, key, held[tmSize]):
      if container:
        r.readContainerSize(tail.size)
      else:
        readValue(r, tail.size)
  else:
    r.skipValue()

proc requireLeaf(
    r: var JmapReader, held: array[TailMember, int]
) {.raises: [JmapReadError].} =
  ## A leaf's own members, each required, in the order the std/json decoder
  ## checked them.
  if held[tmSize] == 0:
    r.failMissing("size")
  if held[tmPartId] == 0:
    r.failMissing("partId")
  if held[tmBlobId] == 0:
    r.failMissing("blobId")

proc charsetOf(
    r: var JmapReader, wire: var PartWire, v: var Opt[string]
) {.raises: [JmapReadError].} =
  ## The charset sent, or the implicit one of a ``text/*`` part. The
  ## implicit one is charged as a copy, though a literal may share its
  ## octets.
  if wire.charset.isSome or not startsWithFolded(wire.`type`, textPrefix):
    v = move(wire.charset)
    return
  r.charge(stringOctets(implicitCharset.len))
  v = Opt.some(implicitCharset)

func orEmpty[T](o: sink Opt[seq[T]]): seq[T] =
  ## The list held, moved out, or the empty list.
  var held = o
  case held.isOk
  of true:
    move(held.unsafeValue)
  of false:
    @[]

proc build(
    r: var JmapReader,
    container: bool,
    wire: sink PartWire,
    tail: sink PartTail,
    v: var EmailBodyPart,
) {.raises: [JmapReadError].} =
  ## The part from its pieces, moved in. Its kind is the one the scanner
  ## found; the ``type`` the lexer read names it too, as both keep the last
  ## of a repeated member.
  var pieces = wire
  # No input is known to reach this: both read the last ``type`` the same
  # way. Were they ever to differ, the input is at fault, not the library,
  # so it is refused as a violation rather than ending the host as a Defect.
  if startsWithFolded(pieces.`type`, multipartPrefix) != container:
    r.failAt(
      "type",
      SerdeViolation(
        kind: svkSyntax, syntaxDetail: "the scanner and the lexer read the type apart"
      ),
    )
  var charset = Opt.none(string)
  r.charsetOf(pieces, charset)
  if container:
    v = EmailBodyPart(
      headers: orEmpty(move(pieces.headers)),
      name: move(pieces.name),
      contentType: move(pieces.`type`),
      charset: move(charset),
      disposition: move(pieces.disposition),
      cid: move(pieces.cid),
      language: move(pieces.language),
      location: move(pieces.location),
      size: tail.size,
      isMultipart: true,
      subParts: move(tail.subParts),
    )
  else:
    v = EmailBodyPart(
      headers: orEmpty(move(pieces.headers)),
      name: move(pieces.name),
      contentType: move(pieces.`type`),
      charset: move(charset),
      disposition: move(pieces.disposition),
      cid: move(pieces.cid),
      language: move(pieces.language),
      location: move(pieces.location),
      size: tail.size,
      isMultipart: false,
      partId: move(tail.partId),
      blobId: move(tail.blobId),
    )

proc readPart(r: var JmapReader, depth: int, v: var EmailBodyPart) {.rd.} =
  ## A part ``depth`` levels above the deepest allowed. A level costs this
  ## frame and its children's list, two frames for the two JSON levels of
  ## the part and the list, so the cap of 128 parts holds within the stack.
  r.expectKind(jkObject)
  if depth <= 0:
    r.failInner(validationError("EmailBodyPart", tooDeep, partCap))
  let container = r.lastMemberStartsAhead("type", multipartPrefix)
  var wire = default(PartWire)
  var tail = default(PartTail)
  var held = default(array[TailMember, int])
  r.readRecordAnd(wire, wireKey):
    r.readTail(wireKey, container, depth, tail, held)
  if not container:
    r.requireLeaf(held)
  r.build(container, move(wire), move(tail), v)

proc readValue*(r: var JmapReader, v: var EmailBodyPart) {.rd.} =
  ## A body part and everything beneath it, at most ``MaxBodyPartDepth``
  ## parts deep.
  r.readPart(MaxBodyPartDepth, v)

template expectedKind*(T: type EmailBodyPart): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# EmailBodyValue
# =============================================================================

type BodyValueWire = object ## A body value's members as sent.
  value*: string
  isEncodingProblem*: Opt[bool]
  isTruncated*: Opt[bool]

proc readValue*(r: var JmapReader, v: var EmailBodyValue) {.rd.} =
  ## A decoded body value. Both flags default to false: absent, ``null`` or
  ## of the wrong kind, each reads as its default.
  var wire = default(BodyValueWire)
  r.readRecord(wire)
  v = EmailBodyValue(
    value: move(wire.value),
    isEncodingProblem: wire.isEncodingProblem.valueOr(false),
    isTruncated: wire.isTruncated.valueOr(false),
  )

template expectedKind*(T: type EmailBodyValue): JsonKind =
  ## An object.
  discard $T
  jkObject
