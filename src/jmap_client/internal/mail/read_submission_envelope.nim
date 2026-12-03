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

func negatedDigits(raw: openArray[char]): Opt[int64] =
  ## A digit, then digits or underscores, and nothing else, as their value
  ## negated: ``int64.low`` has no positive counterpart, so the sum runs
  ## below zero. None on overflow.
  if raw.len == 0 or raw[0] notin {'0' .. '9'}:
    return Opt.none(int64)
  var b = 0'i64
  for ch in raw:
    if ch notin {'0' .. '9', '_'}:
      return Opt.none(int64)
    if ch != '_':
      let c = int64(ord(ch) - ord('0'))
      if b < (int64.low + c) div 10:
        return Opt.none(int64)
      b = b * 10 - c
  Opt.some(b)

func decimalOf(raw: openArray[char]): Opt[int64] =
  ## A decimal integer as ``strutils.parseBiggestInt`` reads one: an optional
  ## sign, then digits, each of which may be followed by underscores, and
  ## nothing else; none where that would raise.
  let start = if raw.len > 0 and raw[0] in {'+', '-'}: 1 else: 0
  let sign = if raw.len > 0 and raw[0] == '-': 1'i64 else: -1'i64
  let b = ?negatedDigits(raw.toOpenArray(start, raw.high))
  if sign == -1 and b == int64.low:
    Opt.none(int64)
  else:
    Opt.some(b * sign)

func decimalNumber(
    raw: string, typeName: string, signs: set[char]
): Result[int64, ValidationError] =
  ## A decimal integer that does not start with one of ``signs``.
  if raw.len == 0 or raw[0] in signs:
    return err(validationError(typeName, "not a valid decimal", raw))
  for n in decimalOf(raw):
    return ok(n)
  err(validationError(typeName, "not a valid decimal", raw))

func unsignedDecimal(raw: string, typeName: string): Result[int64, ValidationError] =
  ## SIZE and HOLDFOR carry a count as a string of digits (RFC 8621 §7.3.2).
  decimalNumber(raw, typeName, {'+', '-'})

func signedDecimal(raw: string, typeName: string): Result[int64, ValidationError] =
  ## A signed decimal; an explicit ``+`` is refused (RFC 6710 ABNF).
  decimalNumber(raw, typeName, {'+'})

func sameIgnoringCase(a, b: openArray[char]): bool =
  ## ASCII letters compared without regard to case.
  if a.len != b.len:
    return false
  for i in 0 ..< a.len:
    if toLowerAscii(a[i]) != toLowerAscii(b[i]):
      return false
  true

func enumByBacking[E: enum](raw, label: string): Result[E, ValidationError] =
  ## The member of ``E`` whose wire token is ``raw``, without regard to case.
  for e in E:
    if sameIgnoringCase($e, raw):
      return ok(e)
  err(validationError(label, "unrecognised value", raw))

func trimmed(raw: openArray[char], a, b: int): (int, int) =
  ## ``[a, b)`` without the white space ``strutils.strip`` removes.
  var first = a
  var last = b
  while first < last and raw[first] in Whitespace:
    inc first
  while last > first:
    let before = last - 1
    if raw[before] notin Whitespace:
      break
    last = before
  (first, last)

func notifyToken(raw: string, a, b: int): Result[DsnNotifyFlag, ValidationError] =
  ## The NOTIFY flag at ``[a, b)``, white space around it ignored.
  let (first, last) = trimmed(raw, a, b)
  for f in DsnNotifyFlag:
    if sameIgnoringCase($f, raw.toOpenArray(first, last - 1)):
      return ok(f)
  err(
    validationError("DsnNotifyFlag", "unrecognised NOTIFY token", raw[first ..< last])
  )

func notifyFlags(raw: string): Result[set[DsnNotifyFlag], ValidationError] =
  ## NOTIFY's comma-separated flags (RFC 3461 §4.1); which may stand
  ## together is ``notifyParam``'s rule.
  var flags: set[DsnNotifyFlag] = {}
  var a = 0
  for i in 0 .. raw.len:
    if i == raw.len or raw[i] == ',':
      flags.incl ?notifyToken(raw, a, i)
      a = i + 1
  ok(flags)

func sizeValue(raw: string): Result[SubmissionParam, ValidationError] =
  ## ``SIZE=<octets>`` (RFC 1870).
  ok(sizeParam(?parseUnsignedInt(?unsignedDecimal(raw, "UnsignedInt"))))

func holdForValue(raw: string): Result[SubmissionParam, ValidationError] =
  ## ``HOLDFOR=<seconds>`` (RFC 4865).
  let secs = ?parseUnsignedInt(?unsignedDecimal(raw, "UnsignedInt"))
  ok(holdForParam(?parseHoldForSeconds(secs)))

func mtPriorityValue(raw: string): Result[SubmissionParam, ValidationError] =
  ## ``MT-PRIORITY=<-9..9>`` (RFC 6710 §2). The range is checked on the
  ## wide value first, so the narrowing to ``int`` cannot overflow.
  let n = ?signedDecimal(raw, "MtPriority")
  if n < -9'i64 or n > 9'i64:
    return err(validationError("MtPriority", "must be in range -9..9", $n))
  ok(mtPriorityParam(?parseMtPriority(int(n))))

func orcptValue(raw: string): Result[SubmissionParam, ValidationError] =
  ## ``ORCPT=<addr-type>;<orig-recipient>`` (RFC 3461 §4.2).
  let semi = raw.find(';')
  if semi <= 0 or semi >= raw.high:
    return err(
      validationError(
        "SubmissionParam", "ORCPT must be '<addr-type>;<orig-recipient>'", raw
      )
    )
  let addrType = ?parseOrcptAddrType(raw[0 ..< semi])
  ok(orcptParam(addrType, raw[semi + 1 .. raw.high]))

func byValue(raw: string): Result[SubmissionParam, ValidationError] =
  ## ``BY=<deadline>;<mode>`` (RFC 2852 §3).
  let semi = raw.find(';')
  if semi < 0 or semi >= raw.high:
    return
      err(validationError("SubmissionParam", "BY must be '<deadline>;<mode>'", raw))
  let deadline = ?parseJmapInt(?signedDecimal(raw[0 ..< semi], "JmapInt"))
  let mode = ?enumByBacking[DeliveryByMode](raw[semi + 1 .. raw.high], "DeliveryByMode")
  ok(byParam(deadline, mode))

func scalarValue(
    kind: SubmissionParamKind, raw: string
): Result[SubmissionParam, ValidationError] =
  ## The value of a registered parameter other than SMTPUTF8.
  case kind
  of spkBody:
    ok(bodyParam(?enumByBacking[BodyEncoding](raw, "BodyEncoding")))
  of spkSize:
    sizeValue(raw)
  of spkEnvid:
    ok(envidParam(raw))
  of spkRet:
    ok(retParam(?enumByBacking[DsnRetType](raw, "DsnRetType")))
  of spkNotify:
    notifyParam(?notifyFlags(raw))
  of spkOrcpt:
    orcptValue(raw)
  of spkHoldFor:
    holdForValue(raw)
  of spkHoldUntil:
    ok(holdUntilParam(?parseUtcDate(raw)))
  of spkBy:
    byValue(raw)
  of spkMtPriority:
    mtPriorityValue(raw)
  of spkSmtpUtf8, spkExtension:
    err(validationError("SubmissionParam", "not a string-valued parameter", $kind))

func scalarWork(raw: string): int =
  ## What a registered parameter's constructors may allocate: the pieces cut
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

proc readScalar(
    r: var JmapReader, kind: SubmissionParamKind, v: var SubmissionParam
) {.rd.} =
  ## A registered parameter whose value is a string. The string read is
  ## dropped once the parameter is built.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  r.build(v, scalarWork(raw), scalarKept(kind, raw)):
    scalarValue(kind, raw)
  raw = ""
  r.refund(rawOctets)

proc readExtension(r: var JmapReader, name: string, v: var SubmissionParam) {.rd.} =
  ## An extension (RFC 8621 §7 ¶5): its name is an esmtp-keyword, its value
  ## a string or ``null``. The parameter keeps a copy of both.
  r.charge(stringOctets(name.len))
  var keyword = default(RFC5321Keyword)
  var named = parseRFC5321Keyword(name)
  r.settle(keyword, named)
  var value = Opt.none(string)
  var readOctets = 0
  var copyOctets = 0
  case r.kind()
  of jkNull:
    r.readNull()
  of jkString:
    let before = r.heldOctets
    var raw = ""
    readValue(r, raw)
    readOctets = r.heldOctets - before
    copyOctets = stringOctets(raw.len)
    value = Opt.some(move(raw))
  of jkBool, jkInteger, jkNumber, jkArray, jkObject:
    r.failWrongKind(jkString)
  # The parameter copies the name and the value; the ones read are dropped.
  r.charge(sumOctets([stringOctets(name.len), copyOctets]))
  v = extensionParam(keyword, value)
  value = Opt.none(string)
  keyword = default(RFC5321Keyword)
  r.refund(sumOctets([stringOctets(name.len), readOctets]))

func paramKindOf(name: string): SubmissionParamKind =
  ## The registered parameter ``name`` spells without regard to case, or
  ## ``spkExtension``.
  for k in SubmissionParamKind:
    if k != spkExtension and sameIgnoringCase($k, name):
      return k
  spkExtension

proc readParam(r: var JmapReader, name: string, v: var SubmissionParam) {.rd.} =
  ## The value of the parameter called ``name``.
  let kind = paramKindOf(name)
  case kind
  of spkSmtpUtf8:
    # SMTPUTF8 has no value (RFC 6531 §3.4): only ``null`` stands for it.
    r.expectKind(jkNull)
    r.readNull()
    v = smtpUtf8Param()
  of spkExtension:
    r.readExtension(name, v)
  of spkBody, spkSize, spkEnvid, spkRet, spkNotify, spkOrcpt, spkHoldFor, spkHoldUntil,
      spkBy, spkMtPriority:
    r.readScalar(kind, v)

# =============================================================================
# SubmissionParams
# =============================================================================

type
  WireName = distinct string ## A member name as sent, compared octet for octet.

  Seen = object
    ## Where the last member of one name stands among those read, and what
    ## its value and its key in the built map hold charged.
    at*: int
    held*: int
    keyed*: int

  ParamsRead = object
    ## The parameters in wire order and each one's name, counted first;
    ## ``extra`` is what the names themselves hold, ``held`` what the values
    ## do.
    params*: seq[SubmissionParam]
    names*: seq[(WireName, Seen)]
    count*: int
    extra*: int
    held*: int

func `==`(a, b: WireName): bool {.borrow, used.}
  ## Octet for octet: the name as the lexer decoded it.

func hash(a: WireName): Hash {.borrow, used.} ## Agrees with ``==``.

proc readMembers(r: var JmapReader, v: var ParamsRead) {.rd.} =
  ## Every member, its name copied before its value is read.
  r.expectKind(jkObject)
  v.count = r.countAhead()
  r.charge(
    sumOctets(
      [
        seqOctets(v.count, sizeof(SubmissionParam)),
        wireMapOctets(WireName, Seen, v.count),
      ]
    )
  )
  v.params = newSeqOfCap[SubmissionParam](v.count)
  v.names = newSeqOfCap[(WireName, Seen)](v.count)
  r.forMembers(wireKey):
    if v.params.len >= v.count:
      r.failExtra()
    r.charge(stringOctets(wireKey.len))
    v.extra = sumOctets([v.extra, stringOctets(wireKey.len)])
    let name = WireName(wireKey)
    let keyed =
      if paramKindOf(string(name)) == spkExtension:
        stringOctets(string(name).len)
      else:
        0
    let before = r.heldOctets
    var param = default(SubmissionParam)
    r.withMember(string(name)):
      r.readParam(string(name), param)
    let seen = Seen(at: v.params.len, held: r.heldOctets - before, keyed: keyed)
    v.held = sumOctets([v.held, seen.held])
    v.params.add move(param)
    v.names.add (name, seen)

proc lastOfEach(
    r: var JmapReader, read: var ParamsRead, v: var seq[SubmissionParam], keyed: var int
) {.raises: [JmapReadError].} =
  ## The parameters as the wire leaves them: one per name, at its first
  ## position, with its last value. What a replaced value, the names and
  ## the index held is given back once they are dropped.
  var lastOf = wireMapFromOwned(move(read.names))
  r.charge(seqOctets(lastOf.len, sizeof(SubmissionParam)))
  var kept = newSeqOfCap[SubmissionParam](lastOf.len)
  var keptHeld = 0
  keyed = 0
  for seen in lastOf.values:
    kept.add move(read.params[seen.at])
    keptHeld = sumOctets([keptHeld, seen.held])
    keyed = sumOctets([keyed, seen.keyed])
  lastOf = default(WireMap[WireName, Seen])
  read.params = @[]
  r.refund(
    sumOctets(
      [
        wireMapOctets(WireName, Seen, read.count),
        read.extra,
        seqOctets(read.count, sizeof(SubmissionParam)),
        read.held - keptHeld,
      ]
    )
  )
  v = move(kept)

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
  var read = ParamsRead(params: @[], names: @[], count: 0, extra: 0, held: 0)
  r.readMembers(read)
  var items: seq[SubmissionParam] = @[]
  var keyed = 0
  r.lastOfEach(read, items, keyed)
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
    # The first repeat, as the tree decoder reported it: at the object.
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
  ## address.
  var wire = default(ReverseWire)
  r.readRecord(wire)
  case wire.email.kind
  of rpkMailbox:
    v = reversePath(
      SubmissionAddress(
        mailbox: move(wire.email.mailbox), parameters: move(wire.parameters)
      )
    )
  of rpkNullPath:
    v = nullReversePath(move(wire.parameters))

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
