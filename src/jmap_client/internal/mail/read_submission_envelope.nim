# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the EmailSubmission envelope (RFC 8621 §7): an SMTP mailbox,
## the parameters of an address, an address, the reverse path, the list of
## recipients and the envelope itself.
##
## A parameter's value is read by its name: each of the eleven registered
## names (matched without regard to case) has its own grammar on the wire,
## and any other name is an extension whose value is a string or ``null``.
## A name sent twice, octet for octet, keeps its first position and its
## last value, as a repeated member does anywhere; two spellings of one
## name are the repeated key the parameters' constructor refuses.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import std/hashes
import std/strutils

import ../types/primitives
import ../types/submission_atoms
import ../types/validation
import ../types/wire_containers
import ../serialisation/read_core
import ../serialisation/read_primitives
import ./submission_envelope
import ./submission_mailbox
import ./submission_param

{.pragma: rd, raises: [IOError, JmapReadError].}

const
  messageOctets = 96 ## Longer than any message a constructor here composes.
  decimalOctets = 20 ## The longest decimal rendering of an ``int64``.
  labelOctets = 10 ## What a repeated extension's label adds to its name.
  firstSlots = 128
    ## The slots of a hash set as ``initHashSet`` first allocates them: the
    ## duplicate check's two sets each start at this size.

func sumOctets(parts: openArray[int]): int =
  ## The parts added, held at ``int.high``: a figure no budget admits.
  result = 0
  for part in parts:
    result =
      if result > int.high - max(part, 0):
        int.high
      else:
        result + max(part, 0)

func timesOctets(factor, octets: int): int =
  ## ``factor`` copies of ``octets``, held at ``int.high``.
  if factor > 0 and octets > int.high div factor:
    int.high
  else:
    factor * max(octets, 0)

template settle(r: var JmapReader, v, outcome: untyped) =
  ## Takes the constructor's outcome: the value, or the refusal raised at the
  ## current path. Both are moved.
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))

template build(r: var JmapReader, v: untyped, work, kept: int, call: untyped) =
  ## Charges ``work`` for what ``call`` allocates, builds, then gives back all
  ## but ``kept``, what the value holds of it.
  let owed = work
  r.charge(owed)
  var outcome = call
  r.settle(v, outcome)
  r.refund(owed - kept)

proc failExtra(r: var JmapReader) {.noreturn, raises: [JmapReadError].} =
  ## The lexer found a member the scanner did not count. The two agree on
  ## well-formed input; this keeps the lists the size that was charged.
  r.failWith(
    SerdeViolation(kind: svkSyntax, syntaxDetail: "more items than the scanner counted")
  )

# =============================================================================
# RFC5321Mailbox
# =============================================================================

defineStringReader(RFC5321Mailbox, parseRFC5321MailboxFromServer)

# =============================================================================
# One parameter's value
# =============================================================================

func scalarWork(raw: string): int =
  ## What ``parseParamValue`` may allocate: the pieces cut
  ## from the value and their copies, or a refusal holding a piece, a
  ## rendered number and a message.
  sumOctets(
    [
      timesOctets(5, stringOctets(raw.len)),
      timesOctets(2, stringOctets(messageOctets)),
      timesOctets(2, stringOctets(decimalOctets)),
    ]
  )

func scalarKept(kind: SubmissionParamKind, raw: string): int =
  ## What the built parameter holds of that: the strings it keeps.
  case kind
  of spkEnvid, spkHoldUntil:
    stringOctets(raw.len)
  of spkOrcpt:
    let semi = raw.find(';')
    stringOctets(semi) + stringOctets(raw.len - semi - 1)
  of spkBody, spkSmtpUtf8, spkSize, spkRet, spkNotify, spkHoldFor, spkBy, spkMtPriority,
      spkExtension:
    0

# =============================================================================
# SubmissionParams
# =============================================================================

type
  PieceKind = enum
    ## What a parameter's value was sent as.
    pkNull
    pkString
    pkOther

  Piece = object
    ## A parameter's value as sent, not yet parsed: a repeated name keeps
    ## only its last, so an earlier one is never parsed at all.
    case kind*: PieceKind
    of pkNull:
      discard
    of pkString:
      text*: string
    of pkOther:
      actual*: JsonKind

  Member = object
    ## One member of the parameters: its name, its value as sent, and what
    ## the value holds charged.
    name*: string
    piece*: Piece
    held*: int

  WireName = distinct string ## A member name as sent, compared octet for octet.

  ParamsRead = object
    ## The members in wire order, counted first, and where the last of each
    ## name stands among them; ``extra`` is what the names hold, ``held``
    ## what the values do.
    members*: seq[Member]
    names*: seq[(WireName, int)]
    count*: int
    extra*: int
    held*: int

func `==`(a, b: WireName): bool {.borrow, used.}
  ## Octet for octet: the name as the lexer decoded it.

func hash(a: WireName): Hash {.borrow, used.} ## Agrees with ``==``.

proc readPiece(r: var JmapReader, v: var Piece) {.rd.} =
  ## A value as sent: ``null``, a string, or the kind of anything else,
  ## which is skipped.
  let k = r.kind()
  case k
  of jkNull:
    r.readNull()
    v = Piece(kind: pkNull)
  of jkString:
    var raw = ""
    readValue(r, raw)
    v = Piece(kind: pkString, text: move(raw))
  of jkBool, jkInteger, jkNumber, jkArray, jkObject:
    r.skipValue()
    v = Piece(kind: pkOther, actual: k)

func actualKind(piece: Piece): JsonKind =
  ## The kind the value was sent as.
  case piece.kind
  of pkNull: jkNull
  of pkString: jkString
  of pkOther: piece.actual

proc failPiece(
    r: var JmapReader, expected: JsonKind, piece: Piece
) {.noreturn, raises: [JmapReadError].} =
  ## The value kept for a name is not of the ``expected`` kind.
  r.failWith(
    SerdeViolation(
      kind: svkWrongKind, expectedKind: expected, actualKind: actualKind(piece)
    )
  )

proc readMembers(r: var JmapReader, v: var ParamsRead) {.rd.} =
  ## Every member as sent. Its name is copied twice, once to parse it by and
  ## once to find its repeats by, before its value is read.
  r.expectKind(jkObject)
  v.count = r.countAhead()
  r.charge(
    sumOctets(
      [seqOctets(v.count, sizeof(Member)), wireMapOctets(WireName, int, v.count)]
    )
  )
  v.members = newSeqOfCap[Member](v.count)
  v.names = newSeqOfCap[(WireName, int)](v.count)
  r.forMembers(wireKey):
    if v.members.len >= v.count:
      r.failExtra()
    let nameOctets = stringOctets(wireKey.len)
    r.charge(timesOctets(2, nameOctets))
    v.extra = sumOctets([v.extra, nameOctets])
    var member = Member(name: wireKey, piece: Piece(kind: pkNull), held: 0)
    v.names.add (WireName(wireKey), v.members.len)
    let before = r.heldOctets
    r.withMember(member.name):
      r.readPiece(member.piece)
    member.held = r.heldOctets - before
    v.held = sumOctets([v.held, member.held])
    v.members.add move(member)

proc lastOfEach(
    r: var JmapReader, read: var ParamsRead, v: var seq[Member]
) {.raises: [JmapReadError].} =
  ## The members as the wire leaves them: one per name, at its first
  ## position, with its last value. What a replaced value and its name, the
  ## index and its names held is given back once they are dropped.
  var lastOf = wireMapFromOwned(move(read.names))
  r.charge(seqOctets(lastOf.len, sizeof(Member)))
  var kept = newSeqOfCap[Member](lastOf.len)
  var keptOctets = 0
  for at in lastOf.values:
    keptOctets = sumOctets(
      [keptOctets, read.members[at].held, stringOctets(read.members[at].name.len)]
    )
    kept.add move(read.members[at])
  lastOf = default(WireMap[WireName, int])
  read.members = @[]
  r.refund(
    sumOctets(
      [
        wireMapOctets(WireName, int, read.count),
        seqOctets(read.count, sizeof(Member)),
        timesOctets(2, read.extra),
        read.held,
      ]
    ) - keptOctets
  )
  v = move(kept)

proc scalarOf(
    r: var JmapReader, kind: SubmissionParamKind, piece: Piece, v: var SubmissionParam
) {.raises: [JmapReadError].} =
  ## A registered parameter whose value is a string, parsed by its grammar.
  case piece.kind
  of pkString:
    r.build(v, scalarWork(piece.text), scalarKept(kind, piece.text)):
      parseParamValue(kind, piece.text)
  of pkNull, pkOther:
    r.failPiece(jkString, piece)

proc extensionOf(
    r: var JmapReader, name: string, piece: Piece, v: var SubmissionParam
) {.raises: [JmapReadError].} =
  ## An extension (RFC 8621 §7 ¶5): its name is an esmtp-keyword, its value
  ## a string or ``null``. The parameter keeps a copy of both.
  r.charge(stringOctets(name.len))
  var keyword = default(RFC5321Keyword)
  var named = parseRFC5321Keyword(name)
  r.settle(keyword, named)
  var copyOctets = 0
  var value = Opt.none(string)
  case piece.kind
  of pkNull:
    discard
  of pkString:
    # The value is copied out of the piece, and the parameter copies it
    # again.
    copyOctets = stringOctets(piece.text.len)
    r.charge(copyOctets)
    value = Opt.some(piece.text)
  of pkOther:
    r.failPiece(jkString, piece)
  # The parameter copies the name and the value; the keyword and the value
  # copied out are dropped.
  r.charge(sumOctets([stringOctets(name.len), copyOctets]))
  v = extensionParam(keyword, value)
  value = Opt.none(string)
  keyword = default(RFC5321Keyword)
  r.refund(sumOctets([stringOctets(name.len), copyOctets]))

proc paramOf(
    r: var JmapReader, m: var Member, v: var SubmissionParam
) {.raises: [JmapReadError].} =
  ## The parameter a kept member names, parsed at its path. The value and
  ## the name read are then dropped.
  r.withMember(m.name):
    let kind = paramKindOf(m.name)
    case kind
    of spkSmtpUtf8:
      # SMTPUTF8 has no value (RFC 6531 §3.4): only ``null`` stands for it.
      case m.piece.kind
      of pkNull:
        v = smtpUtf8Param()
      of pkString, pkOther:
        r.failPiece(jkNull, m.piece)
    of spkExtension:
      r.extensionOf(m.name, m.piece, v)
    of spkBody, spkSize, spkEnvid, spkRet, spkNotify, spkOrcpt, spkHoldFor,
        spkHoldUntil, spkBy, spkMtPriority:
      r.scalarOf(kind, m.piece, v)
  m.piece = Piece(kind: pkNull)
  r.refund(sumOctets([m.held, stringOctets(m.name.len)]))
  m.name = ""

proc paramsOf(
    r: var JmapReader,
    members: var seq[Member],
    v: var seq[SubmissionParam],
    keyed: var int,
) {.raises: [JmapReadError].} =
  ## The kept members parsed, in order; ``keyed`` is what the extensions'
  ## names will hold as keys of the map.
  r.charge(seqOctets(members.len, sizeof(SubmissionParam)))
  v = newSeqOfCap[SubmissionParam](members.len)
  keyed = 0
  for m in members.mitems:
    if paramKindOf(m.name) == spkExtension:
      keyed = sumOctets([keyed, stringOctets(m.name.len)])
    var param = default(SubmissionParam)
    r.paramOf(m, param)
    v.add move(param)
  r.refund(seqOctets(members.len, sizeof(Member)))
  members = @[]

func duplicateCheckOctets(count, keyed: int): int =
  ## What ``submissionParamsFromOwned``'s refusal of repeated keys may
  ## allocate: its two hash sets, each at most one and a half times its
  ## final slots while it grows, the keys copied into them and the refusals
  ## with their labels, copied once more into the list they are returned in.
  let slots = max(firstSlots, 5 * count + 16)
  sumOctets(
    [
      timesOctets(2, seqOctets(slots, sizeof((Hash, SubmissionParamKey)))),
      timesOctets(4, keyed),
      timesOctets(4, seqOctets(2 * count, sizeof(ValidationError))),
      timesOctets(4, sumOctets([keyed, timesOctets(count, stringOctets(labelOctets))])),
    ]
  )

proc readValue*(r: var JmapReader, v: var SubmissionParams) {.rd.} =
  ## The ``parameters`` object of an address (RFC 8621 §7.3.2). The
  ## parameters read are moved into the map; the constructor allocates the
  ## map's keys and index, and the hash sets of its check for repeats.
  var read = ParamsRead(members: @[], names: @[], count: 0, extra: 0, held: 0)
  r.readMembers(read)
  var members: seq[Member] = @[]
  r.lastOfEach(read, members)
  var items: seq[SubmissionParam] = @[]
  var keyed = 0
  r.paramsOf(members, items, keyed)
  let count = items.len
  let stored =
    sumOctets([wireMapOctets(SubmissionParamKey, SubmissionParam, count), keyed])
  let work = sumOctets([duplicateCheckOctets(count, keyed), stored])
  r.charge(work)
  var outcome = submissionParamsFromOwned(move(items))
  r.refund(seqOctets(count, sizeof(SubmissionParam)))
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
    r.refund(work - stored)
  of false:
    # The first repeat, as the std/json decoder reported it: at the object.
    r.failInner(outcome.unsafeError.head)

template expectedKind*(T: type SubmissionParams): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# SubmissionAddress, ReversePath
# =============================================================================

type
  AddressWire = object ## An address's members as sent (RFC 8621 §7.3).
    email*: RFC5321Mailbox
    parameters*: Opt[SubmissionParams]

  MailFrom = object
    ## The ``email`` of a reverse path: the empty string is the SMTP null
    ## path ``<>`` (RFC 5321 §4.1.1.2), anything else a mailbox, which is
    ## left at its default for the null path.
    kind*: ReversePathKind
    mailbox*: RFC5321Mailbox

  ReverseWire = object ## A reverse path's members as sent.
    email*: MailFrom
    parameters*: Opt[SubmissionParams]

proc readValue*(r: var JmapReader, v: var SubmissionAddress) {.rd.} =
  ## An address: a mailbox, read leniently, and its parameters, which
  ## ``null`` leaves unset.
  var wire = default(AddressWire)
  r.readRecord(wire)
  v = SubmissionAddress(mailbox: move(wire.email), parameters: move(wire.parameters))

template expectedKind*(T: type SubmissionAddress): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue(r: var JmapReader, v: var MailFrom) {.rd.} =
  ## The empty string, or a mailbox through its lenient constructor. The
  ## string read is dropped once the constructor has its copy.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  if raw.len == 0:
    v = MailFrom(kind: rpkNullPath, mailbox: default(RFC5321Mailbox))
    return
  var mailbox = default(RFC5321Mailbox)
  r.build(mailbox, stringOctets(raw.len), stringOctets(raw.len)):
    parseRFC5321MailboxFromServer(raw)
  v = MailFrom(kind: rpkMailbox, mailbox: move(mailbox))
  raw = ""
  r.refund(rawOctets)

proc readValue*(r: var JmapReader, v: var ReversePath) {.rd.} =
  ## ``mailFrom``: the null path, which may still carry parameters, or an
  ## address. Built from its arms rather than through ``reversePath`` and
  ## ``nullReversePath``, which copy what they are given: the members read
  ## are moved in, so nothing is held that was not charged.
  var wire = default(ReverseWire)
  r.readRecord(wire)
  case wire.email.kind
  of rpkMailbox:
    v = ReversePath(
      kind: rpkMailbox,
      sender: SubmissionAddress(
        mailbox: move(wire.email.mailbox), parameters: move(wire.parameters)
      ),
    )
  of rpkNullPath:
    v = ReversePath(kind: rpkNullPath, nullPathParams: move(wire.parameters))

template expectedKind*(T: type ReversePath): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# NonEmptyRcptList, Envelope
# =============================================================================

proc readValue*(r: var JmapReader, v: var NonEmptyRcptList) {.rd.} =
  ## ``rcptTo``: at least one address. The constructor copies the list, so
  ## the copy is charged at what the list read holds; once that is dropped,
  ## its charge stands for the copy.
  let before = r.heldOctets
  var items: seq[SubmissionAddress] = @[]
  readValue(r, items)
  let listOctets = r.heldOctets - before
  r.build(v, listOctets, 0):
    parseNonEmptyRcptListFromServer(items)

template expectedKind*(T: type NonEmptyRcptList): JsonKind =
  ## An array.
  discard $T
  jkArray

proc readValue*(r: var JmapReader, v: var Envelope) {.rd.} =
  ## The SMTP envelope: ``mailFrom`` and ``rcptTo``, both required.
  r.readRecord(v)

template expectedKind*(T: type Envelope): JsonKind =
  ## An object.
  discard $T
  jkObject
