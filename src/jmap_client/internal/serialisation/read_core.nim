# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The typed reader (Layer 2): one nim-serialization format, ``JmapJson``,
## whose reader drives the lexer of json-serialization directly and carries
## beside it the limits, the memory budget and the path.
##
## A reader module is ``proc`` under ``{.push raises: [].}``, because the
## stream it reads is not pure. It is reached only through the pure doors,
## which enter it inside nim-serialization's ``decode``.
##
## Every reader fills its value through a ``var`` parameter. Nim 2.2.14
## leaks a heap value returned through ``result`` by a proc that raises.
##
## Memory is charged by capacity, before it is allocated: a string is
## measured and a list counted by the structural scanner first, then
## allocated once at that size. An unknown member is skipped by the scanner,
## so what it holds is never refused, and skipping it uses no stack.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import results
import serialization
import json_serialization/lexer
from stew/ptrops import makeUncheckedArray

import ../types/field_echo
import ../types/limits
import ../types/raw_json
import ../types/span
import ../types/utf8
import ../types/validation
import ../types/wire_containers
import ./scan
import ./serde

export results, serialization, limits, span, raw_json, wire_containers, serde

type
  JmapReadError* = object of SerializationError
    ## A decode that cannot go on: the violation at the path where it was
    ## met, and the octet offset in the whole body.
    violation*: SerdeViolation
    offset*: int

  SliceOrigin* = enum
    ## Where the input's bounds came from. The zero value is the cautious
    ## one, so a context that does not say is checked.
    soCaller ## from the caller: it may hold anything, a second value too
    soScanner
      ## delimited by the scanner as one value inside a body already read,
      ## so a second value after it cannot be there

  ReadContext* = object
    ## What a door hands the reader through ``decode``: the limits, the
    ## budget and, for a slice, where it starts and who bounded it.
    limits*: Limits
    budget*: int ## octets this call may still charge; zero is legal
    baseOffset*: int ## added to offsets when the input is a slice
    slice*: SliceOrigin

  Decoded*[T] = object
    ## The carrier: ``decode`` returns only the record, so what the reader
    ## counted leaves inside it.
    value*: T
    charged*: int
      ## charged for the value and still held when the decode ended; the
      ## reader's own buffers die with the reader and are not counted
    peakCharged*: int
      ## the most that was charged at any one moment, the reader's own
      ## buffers included

  JmapReader* {.ruleOff: "objects".} = object
    ## Sealed Pattern-A object; every field is module-private, because a
    ## reader that could reset its own budget would bound nothing. The
    ## library's lexer, the limits, the budget and the path. Built only by
    ## ``init``, which ``decode`` calls.
    lex: JsonLexer
    limits: Limits
    budget: int
    remaining: int
    lowWater: int ## the least ``remaining`` has been; refunds leave it
    own: int
      ## Of what is charged, the octets the reader's own buffers hold. They
      ## outlive any one member, so a repeated member never refunds them.
    baseOffset: int
    slice: SliceOrigin
    path: string
      ## One buffer for the path, appended to on the way in and truncated on
      ## the way out. A segment is ``k<len>:<octets>`` for a member name or
      ## ``i<index>;`` for an element, so a key never reads as an index.
    key: string ## the name of the member being read, reused member to member
    keyAt: int ## where that name's opening quote stands in the input
    origin: ptr byte
      ## The input's first octet. A memory input is one contiguous span, so a
      ## member already passed can still be copied as it was sent.

serializationFormat JmapJson
JmapJson.setReader JmapReader

{.pragma: rd, raises: [IOError, JmapReadError].}

const
  readerFlags = {
    JsonReaderFlag.allowUnknownFields, JsonReaderFlag.trailingComma,
    JsonReaderFlag.allowComments, JsonReaderFlag.leadingFraction,
    JsonReaderFlag.rawControlChars, JsonReaderFlag.leadingZeros,
  }
    ## Ours, stated whole: the library's default set is never passed, so a
    ## version bump cannot change the grammar.
  digitsCeiling = 128
    ## A number is lexed only when an integer is read, and the 64-bit
    ## overflow refuses one past twenty significant digits, so this bounds
    ## only a run of leading zeros.
  capacityWordOctets = 8
    ## Nim's string and sequence payloads begin with a capacity word.
  terminatorOctets = 1 ## A string payload ends with a NUL beyond its capacity.
  segmentOverhead = 22
    ## Octets a path segment adds beyond its name: a tag, at most twenty
    ## digits and a separator.

func lexerConf(l: Limits): JsonReaderConf =
  ## The lexer enforces depth and the members of a record; the reader
  ## enforces the rest before it allocates.
  JsonReaderConf(
    nestedDepthLimit: l.maxDepth,
    arrayElementsLimit: l.maxListLength,
    objectMembersLimit: l.maxListLength,
    integerDigitsLimit: digitsCeiling,
    fractionDigitsLimit: digitsCeiling,
    exponentDigitsLimit: digitsCeiling,
    stringLengthLimit: l.maxStringBytes,
  )

proc init*(T: type JmapReader, stream: InputStream, ctx: ReadContext): T =
  ## The reader over ``stream``, which must be a memory input: the scanner
  ## reads ahead of the lexer in the one span such an input holds.
  T(
    lex: JsonLexer.init(stream, readerFlags, lexerConf(ctx.limits)),
    limits: ctx.limits,
    budget: ctx.budget,
    remaining: ctx.budget,
    lowWater: ctx.budget,
    own: 0,
    baseOffset: ctx.baseOffset,
    slice: ctx.slice,
    path: "",
    key: "",
    keyAt: 0,
    origin: stream.span.startAddr,
  )

# ---------------------------------------------------------------------------
# Octet counts
# ---------------------------------------------------------------------------

func plusSaturating(a, b: int): int =
  ## ``a + b`` for non-negative operands, held at ``int.high``.
  if a > int.high - b:
    int.high
  else:
    a + b

func stringOctets*(cap: int): int =
  ## What a string of capacity ``cap`` requests; an empty one requests nothing.
  if cap <= 0:
    0
  else:
    plusSaturating(cap, capacityWordOctets + terminatorOctets)

func seqOctets*(count, elem: int): int =
  ## What a sequence of ``count`` elements of ``elem`` octets requests.
  if count <= 0:
    0
  elif count > (int.high - capacityWordOctets) div max(elem, 1):
    int.high
  else:
    capacityWordOctets + count * elem

# ---------------------------------------------------------------------------
# The path
# ---------------------------------------------------------------------------

func digitRun(buf: string, start: int, stop: var int): int =
  ## The decimal number at ``start``; ``stop`` is left one past its last digit.
  var n = 0
  stop = start
  while stop < buf.len and buf[stop] in {'0' .. '9'}:
    let digit = ord(buf[stop]) - ord('0')
    n =
      if n > (int.high - digit) div 10:
        int.high
      else:
        n * 10 + digit
    inc stop
  n

type Segment = object
  ## One segment of the path buffer: a member name at ``[first, first +
  ## size)`` of the buffer, or an element index.
  kind*: JsonPathElementKind
  first*: int
  size*: int
  index*: int

iterator segments(buf: string): Segment =
  ## The path buffer's segments, outermost first.
  var i = 0
  while i < buf.len:
    let tag = buf[i]
    var stop = i + 1
    let n = digitRun(buf, i + 1, stop)
    i = stop + 1
    if tag == 'k':
      let last = min(buf.len, plusSaturating(i, n))
      yield Segment(kind: jpeKey, first: i, size: last - i, index: 0)
      i = last
    else:
      yield Segment(kind: jpeIndex, first: i, size: 0, index: n)

func segmentCount(buf: string): int =
  ## How many segments the path holds.
  result = 0
  for _ in segments(buf):
    inc result

func pathOctets(buf: string, count: int): int =
  ## What a ``JsonPath`` of the first ``count`` segments requests: its
  ## sequence, allocated once at that size, and a copy of each name.
  result = seqOctets(count, sizeof(JsonPathElement))
  var seen = 0
  for seg in segments(buf):
    if seen >= count:
      break
    if seg.kind == jpeKey:
      result = plusSaturating(result, stringOctets(seg.size))
    inc seen

func toJsonPath(buf: string, count: int): JsonPath =
  ## The first ``count`` segments as a ``JsonPath``; built only when a
  ## violation is, and allocated as ``pathOctets`` counts.
  var path = JsonPath(rawValue: newSeqOfCap[JsonPathElement](count))
  for seg in segments(buf):
    if path.rawValue.len >= count:
      break
    case seg.kind
    of jpeKey:
      path.rawValue.add JsonPathElement(
        kind: jpeKey, key: buf[seg.first ..< seg.first + seg.size]
      )
    of jpeIndex:
      path.rawValue.add JsonPathElement(kind: jpeIndex, idx: seg.index)
  path

func offset(r: JmapReader): int =
  ## Where the lexer stands, in the whole body.
  r.baseOffset + r.lex.stream.pos

# ---------------------------------------------------------------------------
# Failing
# ---------------------------------------------------------------------------

proc raiseAt(
    r: var JmapReader, v: sink SerdeViolation, count: int
) {.noreturn, raises: [JmapReadError].} =
  ## Raises ``v`` with the first ``count`` segments of the path. Moved, not
  ## copied: a refused value can be as long as a string may be.
  let e = (ref JmapReadError)(msg: $v.kind, violation: move(v), offset: r.offset)
  e.violation.path = toJsonPath(r.path, count)
  raise e

proc failWith*(
    r: var JmapReader, v: sink SerdeViolation
) {.noreturn, raises: [JmapReadError].} =
  ## Raises ``v`` at the current path and offset; ``v``'s own path is
  ## overwritten. The rendered path is memory like any other: when what is
  ## left of the budget cannot hold it, the failure is the memory limit
  ## instead, at the longest outer part of the path that fits.
  let total = segmentCount(r.path)
  if pathOctets(r.path, total) <= r.remaining:
    r.raiseAt(move(v), total)
  var fits = total
  while fits > 0 and pathOctets(r.path, fits) > r.remaining:
    dec fits
  r.raiseAt(
    SerdeViolation(
      kind: svkLimit, limit: lkMemoryBytes, configured: r.limits.maxMemoryBytes
    ),
    fits,
  )

proc failLimit(r: var JmapReader, k: LimitKind) {.noreturn, raises: [JmapReadError].} =
  ## A configured limit was met.
  r.failWith(SerdeViolation(kind: svkLimit, limit: k, configured: r.limits.value(k)))

proc failSyntax(
    r: var JmapReader, detail: string
) {.noreturn, raises: [JmapReadError].} =
  ## The text is not JSON.
  r.failWith(SerdeViolation(kind: svkSyntax, syntaxDetail: detail))

proc failUtf8(r: var JmapReader) {.noreturn, raises: [JmapReadError].} =
  ## A string, a name or raw text is not strict UTF-8.
  r.failWith(SerdeViolation(kind: svkInvalidUtf8))

proc failLex(r: var JmapReader) {.noreturn, raises: [JmapReadError].} =
  ## The lexer reports by a sticky error, not by raising; this is the one
  ## place that turns it into a violation. A lone surrogate escape is
  ## invalid UTF-8 whichever way the lexer met it.
  let e = r.lex.err
  case e
  of errNestedDepthLimit:
    r.failLimit(lkDepth)
  of errArrayElementsLimit, errObjectMembersLimit:
    r.failLimit(lkListLength)
  of errStringLengthLimit:
    r.failLimit(lkStringBytes)
  of errOrphanSurrogate:
    r.failUtf8()
  else:
    r.failSyntax($e)

proc failMissing*(
    r: var JmapReader, member: sink string
) {.noreturn, raises: [JmapReadError].} =
  ## A required member never appeared in the object at the current path.
  ## The name is moved through, as a caller may have built it to name more
  ## than one member.
  r.failWith(SerdeViolation(kind: svkMissingField, missingFieldName: move(member)))

proc failInner*(
    r: var JmapReader, e: sink ValidationError
) {.noreturn, raises: [JmapReadError].} =
  ## A smart constructor refused what was read at the current path. The
  ## refusal holds the rejected value, which the caller charged before the
  ## constructor ran; it is moved through, never copied.
  r.failWith(SerdeViolation(kind: svkFieldParserFailed, inner: move(e)))

# ---------------------------------------------------------------------------
# The budget
# ---------------------------------------------------------------------------

proc charge*(r: var JmapReader, octets: int) {.raises: [JmapReadError].} =
  ## Takes ``octets`` from the budget, before the caller allocates them.
  if octets > r.remaining:
    r.failLimit(lkMemoryBytes)
  r.remaining -= max(octets, 0)
  r.lowWater = min(r.lowWater, r.remaining)

proc refund*(r: var JmapReader, octets: int) =
  ## Gives back what a freed allocation was charged.
  r.remaining = min(r.budget, plusSaturating(r.remaining, max(octets, 0)))

func charged(r: JmapReader): int =
  ## Charged for values and still held: everything but the reader's own
  ## buffers.
  r.budget - r.remaining - r.own

func heldOctets*(r: JmapReader): int =
  ## What the values read so far hold charged. A reader that copies what it
  ## read into a constructor measures the difference across the read, so it
  ## can charge the copy and refund the original once that is dropped.
  r.charged

template reserveIn(r: var JmapReader, buf: untyped, extra: int) =
  ## Makes room in one of the reader's own buffers for ``extra`` more
  ## octets: charged first, grown by doubling, the old payload refunded.
  let cap = buf.capacity
  let need = plusSaturating(buf.len, extra)
  if need > cap:
    let grownCap = max(need, plusSaturating(cap, cap))
    r.charge(stringOctets(grownCap))
    r.own += stringOctets(grownCap)
    var grown = newStringOfCap(grownCap)
    grown.add buf
    buf = move(grown)
    r.refund(stringOctets(cap))
    r.own -= stringOctets(cap)

# ---------------------------------------------------------------------------
# The path, pushed and popped
# ---------------------------------------------------------------------------

proc pushMember(r: var JmapReader, name: string): int {.raises: [JmapReadError].} =
  ## Appends a member segment; returns the length to truncate back to.
  result = r.path.len
  r.reserveIn(r.path, plusSaturating(name.len, segmentOverhead))
  r.path.add 'k'
  r.path.addInt name.len
  r.path.add ':'
  r.path.add name

proc pushIndex(r: var JmapReader, index: int): int {.raises: [JmapReadError].} =
  ## Appends an element segment; returns the length to truncate back to.
  result = r.path.len
  r.reserveIn(r.path, segmentOverhead)
  r.path.add 'i'
  r.path.addInt index
  r.path.add ';'

proc popTo(r: var JmapReader, mark: int) =
  ## Truncates the path; the buffer keeps its capacity.
  r.path.setLen(min(mark, r.path.len))

proc failAt*(
    r: var JmapReader, member: string, v: sink SerdeViolation
) {.noreturn, raises: [JmapReadError].} =
  ## Raises ``v`` at ``member`` of the object at the current path: for a
  ## fault found once the whole object has been read.
  discard r.pushMember(member)
  r.failWith(move(v))

proc failAtItem*(
    r: var JmapReader, member: string, index: int, v: sink SerdeViolation
) {.noreturn, raises: [JmapReadError].} =
  ## Raises ``v`` at element ``index`` of ``member`` of the object at the
  ## current path.
  discard r.pushMember(member)
  discard r.pushIndex(index)
  r.failWith(move(v))

template withMember*(r: var JmapReader, name: string, body: untyped) =
  ## Runs ``body`` with ``name`` on the path.
  let mark = r.pushMember(name)
  body
  r.popTo(mark)

template withIndex*(r: var JmapReader, index: int, body: untyped) =
  ## Runs ``body`` with ``index`` on the path.
  let mark = r.pushIndex(index)
  body
  r.popTo(mark)

# ---------------------------------------------------------------------------
# Looking ahead with the scanner
# ---------------------------------------------------------------------------

template ahead(r: JmapReader, n: int): untyped =
  ## The unread input, which a memory input holds in its one span. Valid
  ## only for ``n`` equal to that span's length and above zero.
  makeUncheckedArray(r.lex.stream.span.startAddr).toOpenArray(0, n - 1).toOpenArrayChar(
    0, n - 1
  )

proc unread(r: var JmapReader): int {.raises: [JmapReadError].} =
  ## How many octets the scanner may look at.
  if not r.lex.stream.vtable.isNil:
    r.failSyntax("the reader reads only from memory")
  r.lex.stream.span.len

proc spanAhead(r: var JmapReader): Span {.raises: [JmapReadError].} =
  ## The next value, relative to the cursor.
  let n = r.unread()
  let found =
    if n > 0:
      valueSpan(r.ahead(n), 0)
    else:
      Opt.none(Span)
  found.valueOr:
    r.failSyntax("value expected")

func isIntegerToken(s: openArray[char], token: Span): bool =
  ## A number token without fraction or exponent.
  for i in max(token.a, 0) ..< min(token.b, s.len):
    if s[i] in {'.', 'e', 'E'}:
      return false
  true

proc numberKind(r: var JmapReader): JsonKind {.raises: [JmapReadError].} =
  ## Integer or number, by the token's text.
  let token = r.spanAhead()
  if isIntegerToken(r.ahead(r.unread()), token): jkInteger else: jkNumber

proc stringAhead(r: var JmapReader): int {.raises: [JmapReadError].} =
  ## Octets between the quotes of the string at the cursor.
  let n = r.unread()
  let found =
    if n > 0:
      stringLen(r.ahead(n), 0)
    else:
      Opt.none(int)
  found.valueOr:
    r.failSyntax("unterminated string")

proc countAhead*(r: var JmapReader): int {.raises: [JmapReadError].} =
  ## Items of the container at the cursor, by the scanner; more than
  ## ``maxListLength`` is refused before anything is allocated for them.
  let n = r.unread()
  let found =
    if n > 0:
      countItems(r.ahead(n), 0)
    else:
      Opt.none(int)
  let count = found.valueOr:
    r.failSyntax("unterminated container")
  if count > r.limits.maxListLength:
    r.failLimit(lkListLength)
  count

# ---------------------------------------------------------------------------
# Looking and walking
# ---------------------------------------------------------------------------

proc kind*(r: var JmapReader): JsonKind {.rd.} =
  ## The kind of the value at the cursor, which is left on its first octet.
  let token = r.lex.tokKind()
  if r.lex.isErr:
    r.failLex()
  case token
  of JsonValueKind.String:
    jkString
  of JsonValueKind.Number:
    r.numberKind()
  of JsonValueKind.Object:
    jkObject
  of JsonValueKind.Array:
    jkArray
  of JsonValueKind.Bool:
    jkBool
  of JsonValueKind.Null:
    jkNull

proc failWrongKind*(r: var JmapReader, expected: JsonKind) {.noreturn, rd.} =
  ## The value at the cursor is not of the ``expected`` kind.
  let actual = r.kind()
  r.failWith(
    SerdeViolation(kind: svkWrongKind, expectedKind: expected, actualKind: actual)
  )

proc expectKind*(r: var JmapReader, expected: JsonKind) {.rd.} =
  ## Refuses any other kind of value at the cursor.
  if r.kind() != expected:
    r.failWrongKind(expected)

proc skipValue*(r: var JmapReader) {.raises: [JmapReadError].} =
  ## Advances the stream past the value at the cursor, by the scanner. The
  ## lexer keeps no look-ahead, so it carries on from wherever the stream
  ## stands. Nothing inside the value is examined.
  let n = r.unread()
  let found =
    if n > 0:
      valueEnd(r.ahead(n), 0)
    else:
      Opt.none(int)
  let stop = found.valueOr:
    r.failSyntax("value expected")
  r.lex.stream.advance(stop)

proc hasMemberAhead*(
    r: var JmapReader, name: string
): bool {.raises: [JmapReadError].} =
  ## Whether the object at the cursor has a member called ``name``, found by
  ## the scanner; nothing is consumed. Names are compared with their escapes
  ## decoded, as the lexer reads them.
  let n = r.unread()
  n > 0 and memberNamed(r.ahead(n), 0, name)

proc lastMemberStartsAhead*(
    r: var JmapReader, name, prefix: string
): bool {.raises: [JmapReadError].} =
  ## Whether the last member called ``name`` of the object at the cursor is
  ## a string beginning with the small-letter ASCII ``prefix``, ASCII
  ## letters compared without regard to case, found by the scanner; nothing
  ## is consumed. For a member whose value decides how others are read,
  ## wherever it stands among them.
  let n = r.unread()
  n > 0 and lastMemberStarts(r.ahead(n), 0, name, prefix)

proc memberStart*(r: JmapReader): int =
  ## Where the member being walked starts in the input: its name's opening
  ## quote. Valid in a walk's body until a nested object is walked, so taken
  ## before the value is read.
  r.keyAt

proc consumed*(r: JmapReader): int =
  ## How far into the input the lexer has read.
  r.lex.stream.pos

func isPassed(r: JmapReader, piece: Span): bool =
  ## A non-empty stretch of the input the lexer has already passed.
  piece.a >= 0 and piece.a < piece.b and piece.b <= r.lex.stream.pos

func joinedSize(r: JmapReader, pieces: openArray[Span]): int =
  ## Octets of the pieces joined in braces; zero when no piece is kept.
  result = 0
  for piece in pieces:
    if r.isPassed(piece):
      result = plusSaturating(result, piece.b - piece.a + 1)
  if result > 0:
    result = plusSaturating(result, 1)

proc copyPieces(r: JmapReader, pieces: openArray[Span], text: var string) =
  ## Appends each piece as sent, a comma before all but the first.
  for piece in pieces:
    if r.isPassed(piece):
      if text.len > 1:
        text.add ','
      for octet in makeUncheckedArray(r.origin).toOpenArray(piece.a, piece.b - 1):
        text.add char(octet)

proc rawObject*(
    r: var JmapReader, pieces: openArray[Span], v: var Opt[RawJson]
) {.raises: [JmapReadError].} =
  ## The members at ``pieces``, octet for octet as sent and in that order,
  ## joined by commas inside one pair of braces; none when there are none. The
  ## text is measured, charged and allocated once, and checked as UTF-8.
  let size = r.joinedSize(pieces)
  if size == 0:
    v = Opt.none(RawJson)
    return
  if size > r.limits.maxStringBytes:
    r.failLimit(lkStringBytes)
  r.charge(stringOctets(size))
  var text = newStringOfCap(size)
  text.add '{'
  r.copyPieces(pieces, text)
  text.add '}'
  if not isStrictUtf8(text):
    r.failUtf8()
  var parsed = parseRawJson(move(text))
  case parsed.isOk
  of true:
    v = Opt.some(move(parsed.unsafeValue))
  of false:
    r.failInner(move(parsed.unsafeError))

proc lexer(r: var JmapReader): var JsonLexer =
  ## The lexer, for the walking templates.
  r.lex

proc memberKey(r: JmapReader): lent string =
  ## The name of the member being read.
  r.key

proc readKeyText(r: var JmapReader) {.rd.} =
  ## Reads a member name into the reused buffer, measured and charged first.
  let cap = min(r.stringAhead(), r.limits.maxStringBytes)
  r.key.setLen(0)
  r.reserveIn(r.key, cap)
  r.lex.scanString(r.key, r.limits.maxStringBytes)
  if r.lex.isErr:
    r.failLex()
  if not isStrictUtf8(r.key):
    r.failUtf8()

template forMembers*(r: var JmapReader, key: untyped, body: untyped) =
  ## Walks the object at the cursor. ``key`` names the member; it is valid
  ## until ``body`` reads a value, and ``body`` must read or skip the value.
  r.expectKind(jkObject)
  parseObjectImpl(r.lexer, false):
    discard
  do:
    discard
  do:
    discard
  do:
    r.keyAt = r.lex.stream.pos
    r.readKeyText()
  do:
    template key(): string {.used.} =
      ## The name of the member being read.
      r.memberKey

    body
  do:
    r.failLex()

template forElements*(r: var JmapReader, index: untyped, body: untyped) =
  ## Walks the array at the cursor; ``index`` counts from zero, and ``body``
  ## must read or skip the element.
  r.expectKind(jkArray)
  parseArrayImpl(r.lexer, index):
    discard
  do:
    discard
  do:
    discard
  do:
    body
  do:
    r.failLex()

# ---------------------------------------------------------------------------
# Scalars
# ---------------------------------------------------------------------------

proc readValue*(r: var JmapReader, v: var string) {.rd.} =
  ## Measured by the scanner and allocated once. The lexer stops at
  ## ``maxStringBytes`` decoded octets, so no more is ever allocated, and an
  ## escape never decodes longer than it is written.
  r.expectKind(jkString)
  let cap = min(r.stringAhead(), r.limits.maxStringBytes)
  r.charge(stringOctets(cap))
  v = newStringOfCap(cap)
  r.lex.scanString(v, r.limits.maxStringBytes)
  if r.lex.isErr:
    r.failLex()
  if not isStrictUtf8(v):
    r.failUtf8()

proc readValue*(r: var JmapReader, v: var bool) {.rd.} =
  ## ``true`` or ``false``.
  r.expectKind(jkBool)
  v = r.lex.scanBool()
  if r.lex.isErr:
    r.failLex()

proc refuseRange(r: var JmapReader) {.noreturn, raises: [JmapReadError].} =
  ## An integer the 64-bit target cannot hold.
  r.failInner(validationError("int64", "integer outside the 64-bit range", ""))

proc toInt64(
    r: var JmapReader, n: JsonNumber[uint64], v: var int64
) {.raises: [JmapReadError].} =
  ## The magnitude and sign as a signed value, the range checked first.
  const magnitude = uint64(int64.high)
  if n.sign == JsonSign.Neg:
    if n.integer > magnitude + 1:
      r.refuseRange()
    v =
      if n.integer == magnitude + 1:
        int64.low
      else:
        -int64(n.integer)
  else:
    if n.integer > magnitude:
      r.refuseRange()
    v = int64(n.integer)

proc readValue*(r: var JmapReader, v: var int64) {.rd.} =
  ## Read from the lexer's token: a fraction or an exponent is a number of
  ## the wrong kind, never truncated. Range rules beyond 64 bits belong to
  ## the smart constructors.
  r.expectKind(jkInteger)
  var n = JsonNumber[uint64](
    sign: JsonSign.None, integer: 0, fraction: "", expSign: JsonSign.None, exponent: 0
  )
  r.lex.scanNumber(n)
  case r.lex.err
  of errNone:
    discard
  of errU64Overflow, errIntDigitLimit:
    r.refuseRange()
  else:
    r.failLex()
  r.toInt64(n, v)

func magnitudeStart(token: openArray[char]): int =
  ## Where the significant digits of a sign and a run of digits begin, past
  ## any leading zeros; -1 when the token is not such a run.
  let first = ord(token.len > 0 and token[0] == '-')
  if first >= token.len:
    return -1
  for i in first ..< token.len:
    if token[i] notin {'0' .. '9'}:
      return -1
  result = first
  while result < token.len - 1 and token[result] == '0':
    inc result

func beyondInt64(token: openArray[char]): bool =
  ## A sign and a run of digits whose value no ``int64`` holds. Anything
  ## that is not such a run answers false and is left to the lexer to judge.
  let first = magnitudeStart(token)
  if first < 0:
    return false
  let negative = token.len > 0 and token[0] == '-'
  let ceiling = if negative: "9223372036854775808" else: "9223372036854775807"
  let digits = token.len - first
  if digits != ceiling.len:
    return digits > ceiling.len
  for i, c in ceiling:
    let at = first + i
    if token[at] != c:
      return token[at] > c
  false

proc readInt64OrNone*(r: var JmapReader, v: var Opt[int64]) {.rd.} =
  ## An integer, or none when it is too wide for 64 bits: ``std/json`` kept
  ## such a number as text, so a member that forgave every other kind
  ## forgave it too. The caller has seen an integer at the cursor.
  let token = r.spanAhead()
  if beyondInt64(r.ahead(r.unread()).toOpenArray(token.a, token.b - 1)):
    r.skipValue()
    v = Opt.none(int64)
  else:
    var n = 0'i64
    readValue(r, n)
    v = Opt.some(n)

proc readValue*(r: var JmapReader, v: var Span) {.raises: [JmapReadError].} =
  ## Where the value sits in the whole body; nothing is copied, and nothing
  ## is checked but its bounds: the lexer is not asked, so text that is not
  ## JSON fails only where the value is read from its span.
  let here = r.offset
  let token = r.spanAhead()
  r.lex.stream.advance(token.b)
  v = Span(a: here + token.a, b: here + token.b)

func grownFor(held, limit: int): int =
  ## The next capacity of a list growing one element at a time: doubled,
  ## never past what the limit lets it hold.
  min(max(4, held * 2), max(limit, held + 1))

proc readValue*(r: var JmapReader, v: var seq[Span]) {.rd.} =
  ## Where each element of the array sits in the whole body, in one pass of
  ## the scanner: no count ahead, and the lexer never walks the array. The
  ## list grows by doubling, each capacity charged before it is allocated
  ## and the one it replaces refunded once dropped.
  r.expectKind(jkArray)
  let here = r.offset
  let n = r.unread()
  var stop = -1
  var spans: seq[Span] = @[]
  var held = 0
  for element in elements(r.ahead(n), 0, stop):
    if spans.len >= r.limits.maxListLength:
      r.failLimit(lkListLength)
    if spans.len == held:
      let grown = grownFor(held, r.limits.maxListLength)
      r.charge(seqOctets(grown, sizeof(Span)))
      var wider = newSeqOfCap[Span](grown)
      for kept in spans:
        wider.add kept
      spans = move(wider)
      if held > 0:
        r.refund(seqOctets(held, sizeof(Span)))
      held = grown
    spans.add Span(a: here + element.a, b: here + element.b)
  if stop < 0:
    r.failSyntax("malformed or unterminated array")
  r.lex.stream.advance(stop)
  v = move(spans)

proc readValue*(r: var JmapReader, v: var RawJson) {.raises: [JmapReadError].} =
  ## The value's octets as sent, checked to be UTF-8 and nothing more.
  let token = r.spanAhead()
  let size = token.b - token.a
  if size > r.limits.maxStringBytes:
    r.failLimit(lkStringBytes)
  if not isStrictUtf8(r.ahead(r.unread()).toOpenArray(token.a, token.b - 1)):
    r.failUtf8()
  r.charge(stringOctets(size))
  var text = newStringOfCap(size)
  r.lex.stream.advance(token.a)
  for _ in 0 ..< size:
    text.add char(r.lex.stream.read())
  var parsed = parseRawJson(move(text))
  case parsed.isOk
  of true:
    v = move(parsed.unsafeValue)
  of false:
    r.failInner(parsed.unsafeError)

proc readNull*(r: var JmapReader) {.rd.} =
  ## ``null``, checked.
  r.lex.scanNull()
  if r.lex.isErr:
    r.failLex()

proc readKey*(
    r: var JmapReader, raw: string, v: var string
) {.raises: [JmapReadError].} =
  ## A map key that is a plain string; ``raw`` is already UTF-8.
  r.charge(stringOctets(raw.len))
  v = raw

# ---------------------------------------------------------------------------
# What an optional expects
# ---------------------------------------------------------------------------

template expectedKind*(T: type string): JsonKind =
  ## A string.
  discard $T
  jkString

template expectedKind*(T: type bool): JsonKind =
  ## A boolean.
  discard $T
  jkBool

template expectedKind*(T: type int64): JsonKind =
  ## An integer: a number with a fraction or exponent reads as none.
  discard $T
  jkInteger

template expectedKind*[E](T: type seq[E]): JsonKind =
  ## An array.
  discard $T
  jkArray

template expectedKind*[K, V](T: type WireMap[K, V]): JsonKind =
  ## An object.
  discard $T
  jkObject

template expectedKind*[E](T: type WireSet[E]): JsonKind =
  ## An array.
  discard $T
  jkArray

# ---------------------------------------------------------------------------
# Containers
# ---------------------------------------------------------------------------

proc refuseExtra(r: var JmapReader) {.noreturn, raises: [JmapReadError].} =
  ## The lexer found an item the scanner did not count. The two agree on
  ## well-formed input; this keeps the allocation the size that was charged.
  r.failSyntax("more items than the scanner counted")

proc readValue*[T](r: var JmapReader, v: var seq[T]) {.rd.} =
  ## Counted, charged and allocated once.
  mixin readValue
  r.expectKind(jkArray)
  let count = r.countAhead()
  r.charge(seqOctets(count, sizeof(T)))
  var items = newSeqOfCap[T](count)
  r.forElements(i):
    if i >= count:
      r.refuseExtra()
    var item = default(T)
    r.withIndex(i):
      readValue(r, item)
    items.add move(item)
  v = move(items)

proc readValue*[K, V](r: var JmapReader, v: var WireMap[K, V]) {.rd.} =
  ## Counted, charged for the entries and the index together, and built once;
  ## a repeated key keeps its last value.
  mixin readValue, readKey
  r.expectKind(jkObject)
  let count = r.countAhead()
  r.charge(wireMapOctets(K, V, count))
  var entries = newSeqOfCap[(K, V)](count)
  r.forMembers(wireKey):
    if entries.len >= count:
      r.refuseExtra()
    var k = default(K)
    var item = default(V)
    r.withMember(wireKey):
      readKey(r, wireKey, k)
      readValue(r, item)
    entries.add (move(k), move(item))
  v = wireMapFromOwned(move(entries))

proc readValue*[T](r: var JmapReader, v: var WireSet[T]) {.rd.} =
  ## An array, counted, charged for the items and the index together, and
  ## built once; a repeated item collapses to the first.
  mixin readValue
  r.expectKind(jkArray)
  let count = r.countAhead()
  r.charge(wireSetOctets(T, count))
  var items = newSeqOfCap[T](count)
  r.forElements(i):
    if i >= count:
      r.refuseExtra()
    var item = default(T)
    r.withIndex(i):
      readValue(r, item)
    items.add move(item)
  v = wireSetFromOwned(move(items))

proc readValue*[T](r: var JmapReader, v: var Opt[T]) {.rd.} =
  ## None when the value is ``null`` or not of ``expectedKind(T)``, which
  ## is then skipped; a value of the right kind must read.
  mixin readValue, expectedKind
  let k = r.kind()
  if k == jkNull:
    r.readNull()
    v = Opt.none(T)
  elif k != expectedKind(T):
    r.skipValue()
    v = Opt.none(T)
  else:
    var item = default(T)
    readValue(r, item)
    v = Opt.some(move(item))

# ---------------------------------------------------------------------------
# Records
# ---------------------------------------------------------------------------

func memberCount[T](probe: T): int {.compileTime.} =
  ## The number of members of the record type.
  result = 0
  for _, _ in fieldPairs(probe):
    inc result

func requiredCount[T](probe: T): int {.compileTime.} =
  ## The number of members the wire must send: all but the ``Opt`` and
  ## ``FieldEcho`` ones.
  result = 0
  for _, field in fieldPairs(probe):
    when typeof(field) isnot Opt and typeof(field) isnot FieldEcho:
      inc result

func memberAt[T](v: T, key: string): int =
  ## The position of the member named ``key``, or -1.
  result = -1
  var at = 0
  for name, _ in fieldPairs(v):
    if result < 0 and key == name:
      result = at
    inc at

template readMember*(r: var JmapReader, field: untyped, name: string, held: var int) =
  ## Reads one member. ``held`` is what it holds charged, plus one, and zero
  ## until it is seen; a repeat replaces the value and refunds the old one. A
  ## template, because what a member's reader can raise depends on its type.
  if held > 0:
    field = default(typeof(field))
    r.refund(held - 1)
  let before = r.charged
  r.withMember(name):
    readValue(r, field)
  held = max(r.charged - before, 0) + 1

proc requireMembers[T](
    r: var JmapReader, v: T, held: openArray[int]
) {.raises: [JmapReadError].} =
  ## Every member that is not an ``Opt`` or a ``FieldEcho`` must have
  ## appeared; absence is one of a ``FieldEcho``'s three states.
  var at = 0
  for name, field in fieldPairs(v):
    when typeof(field) isnot Opt and typeof(field) isnot FieldEcho:
      if at < held.len and held[at] == 0:
        r.failMissing(name)
    inc at

template readRecordAnd*(r: var JmapReader, v, key, other: untyped) =
  ## As ``readRecord``, for a record with members, but a member the record
  ## does not name is handed to ``other``, with its name as ``key``; ``other``
  ## must read or skip its value. For an object whose member names are not
  ## all known in advance. A template, so that it costs no frame of its own.
  mixin readValue
  const count = memberCount(default(typeof(v)))
  var held = default(array[count, int])
  r.forMembers(key):
    let wanted = memberAt(v, key)
    var at = 0
    for name, field in fieldPairs(v):
      if at == wanted:
        r.readMember(field, name, held[at])
      inc at
    if wanted < 0:
      other
  when requiredCount(default(typeof(v))) > 0:
    r.requireMembers(v, held)

proc readRecord*[T: object](r: var JmapReader, v: var T) {.rd.} =
  ## For a plain record whose member names are its wire names. Unknown
  ## members are skipped, a repeated member keeps its last value, and an
  ## ``Opt`` member may be absent.
  mixin readValue
  when memberCount(default(T)) == 0:
    # A record with no members still walks its object, so the object is
    # checked and every member skipped.
    r.forMembers(key):
      r.skipValue()
  else:
    r.readRecordAnd(v, key):
      r.skipValue()

# ---------------------------------------------------------------------------
# The carrier
# ---------------------------------------------------------------------------

proc refuseSecondValue(r: var JmapReader) {.raises: [JmapReadError].} =
  ## A second value after the first is trailing data, whatever the first
  ## turns out to be. The scanner finds it before anything is typed.
  let n = r.unread()
  if n > 0:
    for stop in valueEnd(r.ahead(n), 0):
      if valueEnd(r.ahead(n), stop).isSome:
        r.failWith(SerdeViolation(kind: svkTrailingData))

proc expectEnd(r: var JmapReader) {.rd.} =
  ## Only white space and comments may follow the value; the library does
  ## not check.
  discard r.lex.nonws()
  if r.lex.isErr:
    r.failLex()
  if r.lex.stream.readable:
    r.failWith(SerdeViolation(kind: svkTrailingData))

proc readValue*[T](r: var JmapReader, v: var Decoded[T]) {.rd.} =
  ## The whole input: one value of ``T`` and nothing after it.
  mixin readValue
  case r.slice
  of soCaller:
    r.refuseSecondValue()
  of soScanner:
    discard
  readValue(r, v.value)
  r.expectEnd()
  v.charged = r.charged
  v.peakCharged = r.budget - r.lowWater
