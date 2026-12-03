# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the JMAP Session resource (Layer 2): the core capability, the
## server and account capabilities, accounts, URI templates and the session
## itself (RFC 8620 §2, RFC 8621 §1.3).
##
## A capability is a member of an object keyed by its URI, so it has no
## reader of its own: ``readCapability`` reads its value given the URI, and
## the object of them is read into a list in which a repeated URI keeps its
## first position and its last value. The data of a capability the library
## does not model is kept as the octets the server sent.
##
## Every constructor here copies what it is given. What it copies is charged
## at a multiple of what the wire pieces hold, with what it allocates on its
## own besides, before the call; once built, the wire pieces are dropped and
## the charge settles to what the value holds.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/account_capability_schemas
import ../types/capabilities
import ../types/collation
import ../types/identifiers
import ../types/primitives
import ../types/session as types_session
import ../types/submission_atoms
import ../types/validation
import ./read_core
import ./read_primitives

{.pragma: rd, raises: [IOError, JmapReadError].}

const
  stringOverhead = stringOctets(1) - 1
    ## What a string requests beyond its octets: the capacity word and the
    ## terminator.
  messageOctets = 96
    ## Longer than any message a constructor here composes; a composed one is
    ## built by concatenation, so up to three are live at once.
  decimalOctets = 20 ## The longest decimal rendering of an ``int64``.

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
    factor * octets

func stringsOctets(count, total: int): int =
  ## What ``count`` strings of ``total`` octets in all request at most, each
  ## allocated at its own length.
  sumOctets([total, timesOctets(count, stringOverhead)])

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
  ## but ``kept``, the part of ``work`` the value holds besides its copy of
  ## the wire pieces. The caller's wire pieces stay charged until they die,
  ## and stand from then on for the value's copy of them.
  let owed = work
  r.charge(owed)
  var outcome = call
  r.settle(v, outcome)
  r.refund(owed - kept)

proc kindOf(
    r: var JmapReader, uri: string
): CapabilityKind {.raises: [JmapReadError].} =
  ## The capability kind of ``uri``. The lookup normalises a copy of it.
  r.charge(stringOctets(uri.len))
  result = parseCapabilityKind(uri)
  r.refund(stringOctets(uri.len))

proc failExtra(r: var JmapReader) {.noreturn, raises: [JmapReadError].} =
  ## The lexer found a member the scanner did not count. The two agree on
  ## well-formed input; this keeps the list the size that was charged.
  r.failWith(
    SerdeViolation(kind: svkSyntax, syntaxDetail: "more items than the scanner counted")
  )

# =============================================================================
# CollationAlgorithm
# =============================================================================

proc readValue*(r: var JmapReader, v: var CollationAlgorithm) {.rd.} =
  ## An RFC 4790 identifier. The kind lookup normalises a copy, and a refusal
  ## holds the identifier twice over before its error is built; a vendor
  ## identifier is kept.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let one = stringOctets(raw.len)
  let work = sumOctets([timesOctets(4, one), stringOctets(messageOctets)])
  r.charge(work)
  var outcome = parseCollationAlgorithm(raw)
  r.settle(v, outcome)
  let kept = if v.kind == caOther: one else: 0
  raw = ""
  r.refund(work - kept + rawOctets)

template expectedKind*(T: type CollationAlgorithm): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# CoreCapabilities
# =============================================================================

type
  CoreMember = enum
    ## The members of the core capability; ``cmOther`` is any other.
    cmMaxSizeUpload = "maxSizeUpload"
    cmMaxConcurrentUpload = "maxConcurrentUpload"
    cmMaxSizeRequest = "maxSizeRequest"
    cmMaxConcurrentRequests = "maxConcurrentRequests"
    cmMaxConcurrentRequest = "maxConcurrentRequest"
    cmMaxCallsInRequest = "maxCallsInRequest"
    cmMaxObjectsInGet = "maxObjectsInGet"
    cmMaxObjectsInSet = "maxObjectsInSet"
    cmCollationAlgorithms = "collationAlgorithms"
    cmOther

  RequestsSpelling = enum
    ## How the server spells the concurrent-requests limit. RFC 8620 §2
    ## names it ``maxConcurrentRequests``; its example once dropped the final
    ## ``s``, and some servers followed it.
    rsPlural
    rsSingular

  CoreWire = object ## The core capability's members as sent.
    limits*: array[CoreMember, UnsignedInt]
    collations*: WireSet[CollationAlgorithm]

const
  leadingLimits = [cmMaxSizeUpload, cmMaxConcurrentUpload, cmMaxSizeRequest]
  trailingLimits = [cmMaxCallsInRequest, cmMaxObjectsInGet, cmMaxObjectsInSet]

func coreMember(key: string, spelling: RequestsSpelling): CoreMember =
  ## Which member ``key`` names. When the plural is sent the singular is not
  ## read at all, as the std/json decoder ignored it.
  case key
  of "maxSizeUpload":
    cmMaxSizeUpload
  of "maxConcurrentUpload":
    cmMaxConcurrentUpload
  of "maxSizeRequest":
    cmMaxSizeRequest
  of "maxConcurrentRequests":
    cmMaxConcurrentRequests
  of "maxConcurrentRequest":
    case spelling
    of rsPlural: cmOther
    of rsSingular: cmMaxConcurrentRequest
  of "maxCallsInRequest":
    cmMaxCallsInRequest
  of "maxObjectsInGet":
    cmMaxObjectsInGet
  of "maxObjectsInSet":
    cmMaxObjectsInSet
  of "collationAlgorithms":
    cmCollationAlgorithms
  else:
    cmOther

proc readCoreMember(
    r: var JmapReader, w: var CoreWire, member: CoreMember, held: var int
) {.rd.} =
  ## Reads one member; a repeat replaces the earlier value.
  case member
  of cmCollationAlgorithms:
    r.readMember(w.collations, $member, held)
  of cmOther:
    r.skipValue()
  of cmMaxSizeUpload, cmMaxConcurrentUpload, cmMaxSizeRequest, cmMaxConcurrentRequests,
      cmMaxConcurrentRequest, cmMaxCallsInRequest, cmMaxObjectsInGet, cmMaxObjectsInSet:
    r.readMember(w.limits[member], $member, held)

proc requireCore(
    r: var JmapReader, held: array[CoreMember, int], requests: CoreMember
) {.raises: [JmapReadError].} =
  ## Every member must have appeared, checked in the std/json decoder's order. A
  ## limit sent in neither spelling is missing by its RFC name.
  for member in leadingLimits:
    if held[member] == 0:
      r.failMissing($member)
  if held[requests] == 0:
    r.failMissing($cmMaxConcurrentRequests)
  for member in trailingLimits:
    if held[member] == 0:
      r.failMissing($member)
  if held[cmCollationAlgorithms] == 0:
    r.failMissing($cmCollationAlgorithms)

proc readValue*(r: var JmapReader, v: var CoreCapabilities) {.rd.} =
  ## ``urn:ietf:params:jmap:core`` capability data (RFC 8620 §2).
  r.expectKind(jkObject)
  let spelling =
    if r.hasMemberAhead($cmMaxConcurrentRequests): rsPlural else: rsSingular
  let requests =
    case spelling
    of rsPlural: cmMaxConcurrentRequests
    of rsSingular: cmMaxConcurrentRequest
  let before = r.heldOctets
  var wire = default(CoreWire)
  var held = default(array[CoreMember, int])
  r.forMembers(key):
    let member = coreMember(key, spelling)
    r.readCoreMember(wire, member, held[member])
  r.requireCore(held, requests)
  let wireOctets = r.heldOctets - before
  r.build(v, timesOctets(2, wireOctets), 0):
    parseCoreCapabilities(
      wire.limits[cmMaxSizeUpload],
      wire.limits[cmMaxConcurrentUpload],
      wire.limits[cmMaxSizeRequest],
      wire.limits[requests],
      wire.limits[cmMaxCallsInRequest],
      wire.limits[cmMaxObjectsInGet],
      wire.limits[cmMaxObjectsInSet],
      wire.collations,
    )

template expectedKind*(T: type CoreCapabilities): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# MailAccountCapabilities, SubmissionAccountCapabilities
# =============================================================================

type
  MailWire = object
    ## The mail account capability's members as sent (RFC 8621 §1.3.1). The
    ## three limits are ``null`` when there is none; Cyrus omits
    ## ``maxSizeMailboxName``. An absent list of sort options is empty.
    maxMailboxesPerEmail*: Opt[UnsignedInt]
    maxMailboxDepth*: Opt[UnsignedInt]
    maxSizeMailboxName*: Opt[UnsignedInt]
    maxSizeAttachmentsPerEmail*: UnsignedInt
    emailQuerySortOptions*: Opt[WireSet[string]]
    mayCreateTopLevelMailbox*: bool

  SubmissionWire = object
    ## The submission account capability's members as sent (RFC 8621 §1.3.2).
    maxDelayedSend*: UnsignedInt
    submissionExtensions*: WireMap[RFC5321Keyword, seq[string]]

proc readKey*(
    r: var JmapReader, raw: string, v: var RFC5321Keyword
) {.raises: [JmapReadError].} =
  ## An EHLO keyword (RFC 5321 §4.1.1.1). The constructor copies the name,
  ## into the value or into its refusal.
  r.build(v, stringOctets(raw.len), stringOctets(raw.len)):
    parseRFC5321Keyword(raw)

proc readValue*(r: var JmapReader, v: var MailAccountCapabilities) {.rd.} =
  ## ``urn:ietf:params:jmap:mail`` account data. A refusal renders the
  ## number it refuses.
  let before = r.heldOctets
  var wire = default(MailWire)
  r.readRecord(wire)
  # An absent list of sort options is the empty one: the default lives
  # here, the one place it is decided.
  let sortOptions = wire.emailQuerySortOptions.valueOr:
    default(WireSet[string])
  let wireOctets = r.heldOctets - before
  let work = sumOctets([timesOctets(2, wireOctets), stringOctets(decimalOctets)])
  r.build(v, work, 0):
    parseMailAccountCapabilities(
      wire.maxMailboxesPerEmail, wire.maxMailboxDepth, wire.maxSizeMailboxName,
      wire.maxSizeAttachmentsPerEmail, sortOptions, wire.mayCreateTopLevelMailbox,
    )

template expectedKind*(T: type MailAccountCapabilities): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var SubmissionAccountCapabilities) {.rd.} =
  ## ``urn:ietf:params:jmap:submission`` account data. The map read is
  ## handed over whole; the constructor copies it.
  let before = r.heldOctets
  var wire = default(SubmissionWire)
  r.readRecord(wire)
  let extensions = submissionExtensionMapFromOwned(move(wire.submissionExtensions))
  let wireOctets = r.heldOctets - before
  r.build(v, timesOctets(2, wireOctets), 0):
    parseSubmissionAccountCapabilities(wire.maxDelayedSend, extensions)

template expectedKind*(T: type SubmissionAccountCapabilities): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# ServerCapability, AccountCapabilityEntry
# =============================================================================

proc rawData(r: var JmapReader, v: var Opt[RawJson]) {.raises: [JmapReadError].} =
  ## The value at the cursor, octet for octet as sent.
  var text = default(RawJson)
  readValue(r, text)
  v = Opt.some(move(text))

proc capabilityWork(r: JmapReader, before: int, uri: string): int =
  ## What a capability constructor allocates: two copies of the payload read
  ## since ``before``, the URI it keeps and the copy its kind lookup
  ## normalises.
  sumOctets(
    [timesOctets(2, r.heldOctets - before), timesOctets(2, stringOctets(uri.len))]
  )

proc readCapability*(r: var JmapReader, uri: string, v: var ServerCapability) {.rd.} =
  ## The data of the server capability ``uri``. RFC 8621 §1.3 declares the
  ## mail, submission and vacation capabilities empty at this scope:
  ## whatever is sent for them is dropped, unread.
  let before = r.heldOctets
  var core = Opt.none(CoreCapabilities)
  var raw = Opt.none(RawJson)
  case r.kindOf(uri)
  of ckCore:
    var data = default(CoreCapabilities)
    readValue(r, data)
    core = Opt.some(move(data))
  of ckMail, ckSubmission, ckVacationResponse:
    r.skipValue()
  of ckWebsocket, ckMdn, ckSmimeVerify, ckBlob, ckQuota, ckContacts, ckCalendars,
      ckSieve, ckUnknown:
    r.rawData(raw)
  r.build(v, r.capabilityWork(before, uri), stringOctets(uri.len)):
    parseServerCapability(uri, core, raw)

proc readCapability*(
    r: var JmapReader, uri: string, v: var AccountCapabilityEntry
) {.rd.} =
  ## The data of the account capability ``uri``. The vacation capability is
  ## presence only (RFC 8621 §1.3.3): whatever is sent for it is dropped.
  if uri.len == 0:
    r.failWith(
      SerdeViolation(kind: svkEmptyRequired, emptyFieldLabel: "capability URI")
    )
  let before = r.heldOctets
  var mail = Opt.none(MailAccountCapabilities)
  var submission = Opt.none(SubmissionAccountCapabilities)
  var raw = Opt.none(RawJson)
  case r.kindOf(uri)
  of ckMail:
    var data = default(MailAccountCapabilities)
    readValue(r, data)
    mail = Opt.some(move(data))
  of ckSubmission:
    var data = default(SubmissionAccountCapabilities)
    readValue(r, data)
    submission = Opt.some(move(data))
  of ckVacationResponse:
    r.skipValue()
  of ckCore, ckWebsocket, ckMdn, ckSmimeVerify, ckBlob, ckQuota, ckContacts,
      ckCalendars, ckSieve, ckUnknown:
    r.rawData(raw)
  r.build(v, r.capabilityWork(before, uri), stringOctets(uri.len)):
    parseAccountCapabilityEntry(uri, mail, submission, raw)

proc keepLast[T](r: var JmapReader, items: var seq[T]) {.raises: [JmapReadError].} =
  ## A URI repeated in one object keeps the position of its first member and
  ## the value of its last, as for any member. The URIs are indexed once in a
  ## map; a list with no repeat is left as it is.
  if items.len < 2:
    return
  var keyOctets = wireMapOctets(string, int, items.len)
  for item in items:
    keyOctets = sumOctets([keyOctets, stringOctets(item.uri.len)])
  r.charge(keyOctets)
  var entries = newSeqOfCap[(string, int)](items.len)
  for i, item in items:
    entries.add (item.uri, i)
  let byUri = wireMapFromOwned(move(entries))
  if byUri.len < items.len:
    let keptOctets = seqOctets(byUri.len, sizeof(T))
    r.charge(keptOctets)
    var kept = newSeqOfCap[T](byUri.len)
    for at in byUri.values:
      kept.add move(items[at])
    let dropped = seqOctets(items.len, sizeof(T))
    items = move(kept)
    r.refund(dropped)
  r.refund(keyOctets)

proc readByUri[T](r: var JmapReader, v: var seq[T]) {.rd.} =
  ## An object of capabilities keyed by URI, counted, charged and allocated
  ## once. The URI is copied out of the reader's buffer, which the value's
  ## own read reuses.
  r.expectKind(jkObject)
  let count = r.countAhead()
  r.charge(seqOctets(count, sizeof(T)))
  var items = newSeqOfCap[T](count)
  r.forMembers(wireKey):
    if items.len >= count:
      r.failExtra()
    var uri = ""
    readKey(r, wireKey, uri)
    let uriOctets = stringOctets(uri.len)
    var item = default(T)
    r.withMember(uri):
      r.readCapability(uri, item)
    items.add move(item)
    uri = ""
    r.refund(uriOctets)
  r.keepLast(items)
  v = move(items)

# =============================================================================
# Account
# =============================================================================

type
  AccountCapabilities = object ## An account's capabilities, keyed by URI on the wire.
    items*: seq[AccountCapabilityEntry]

  AccountWire = object ## An account's members as sent.
    name*: string
    isPersonal*: bool
    isReadOnly*: bool
    accountCapabilities*: AccountCapabilities

proc readValue(r: var JmapReader, v: var AccountCapabilities) {.rd.} =
  ## The object of account capabilities.
  r.readByUri(v.items)

proc readValue*(r: var JmapReader, v: var Account) {.rd.} =
  ## An account the user may use (RFC 8620 §2). The display name's
  ## constructor copies the name, into the value or into its refusal.
  let before = r.heldOctets
  var wire = default(AccountWire)
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  r.build(v, timesOctets(2, wireOctets), 0):
    parseAccount(
      wire.name, wire.isPersonal, wire.isReadOnly, wire.accountCapabilities.items
    )

template expectedKind*(T: type Account): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# UriTemplate
# =============================================================================

type TemplateShape = object
  ## What a template's octets bound: its length and the number of variables
  ## it may hold, one per opening brace.
  octets*: int
  braces*: int

func shapeOf(raw: string): TemplateShape =
  ## The bound of ``raw``.
  result = TemplateShape(octets: raw.len, braces: 0)
  for c in raw:
    if c == '{':
      inc result.braces

func templateHeld(s: TemplateShape): int =
  ## The most a template of shape ``s`` holds: its source, its literals and
  ## names, its list of parts at the capacity growth leaves, and its set of
  ## names.
  let parts = 2 * s.braces + 1
  sumOctets(
    [
      stringOctets(s.octets),
      stringsOctets(s.braces + 1, s.octets),
      stringsOctets(s.braces, s.octets),
      seqOctets(2 * parts + 4, sizeof(UriPart)),
      wireSetOctets(string, s.braces),
      stringsOctets(s.braces, s.octets),
    ]
  )

func templateWork(s: TemplateShape): int =
  ## The most the parse of a template of shape ``s`` allocates: what the
  ## value holds; a working copy of each literal and two of each name; a
  ## list of parts and one of names each grown by doubling, old and new
  ## live together; and a refusal holding the source and its message.
  let parts = 2 * s.braces + 1
  sumOctets(
    [
      templateHeld(s),
      stringsOctets(s.braces + 1, s.octets),
      timesOctets(2, stringsOctets(s.braces, s.octets)),
      timesOctets(2, seqOctets(2 * parts + 4, sizeof(UriPart))),
      timesOctets(2, seqOctets(2 * s.braces + 4, sizeof(string))),
      stringOctets(s.octets),
      timesOctets(3, stringOctets(messageOctets)),
    ]
  )

proc readValue*(r: var JmapReader, v: var UriTemplate) {.rd.} =
  ## An RFC 6570 level 1 template (RFC 8620 §2), parsed once.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let shape = shapeOf(raw)
  let held = templateHeld(shape)
  r.build(v, templateWork(shape), held):
    parseUriTemplate(raw)
  raw = ""
  r.refund(rawOctets)

template expectedKind*(T: type UriTemplate): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# Session
# =============================================================================

type
  ServerCapabilities = object ## The server's capabilities, keyed by URI on the wire.
    items*: seq[ServerCapability]

  SessionWire = object ## The session's members as sent.
    capabilities*: ServerCapabilities
    accounts*: WireMap[AccountId, Account]
    primaryAccounts*: WireMap[string, AccountId]
    username*: string
    apiUrl*: string
    downloadUrl*: UriTemplate
    uploadUrl*: UriTemplate
    eventSourceUrl*: UriTemplate
    state*: JmapState

const requiredVariableCount = 4
  ## The longest list of variables one template must hold (RFC 8620 §2,
  ## ``downloadUrl``); the check builds the list each time.

proc readValue(r: var JmapReader, v: var ServerCapabilities) {.rd.} =
  ## The object of server capabilities.
  r.readByUri(v.items)

func sourceLen(t: UriTemplate): int =
  ## The length of the template's source, counted from its parts so that
  ## nothing is copied: each variable was written in braces.
  result = 0
  for part in t.parts:
    case part.kind
    of upLiteral:
      result += part.text.len
    of upVariable:
      result += part.name.len + 2

func sessionWork(w: SessionWire, wireOctets: int): int =
  ## What the session's constructor allocates: the pieces copied as the core
  ## capability is split from the rest, then copied again into the value,
  ## with the rest's list grown by doubling; the list of variables each
  ## check builds; and a refusal holding a URL or template and its message.
  let rest = 2 * w.capabilities.items.len + 4
  let longest = max(
    [
      w.apiUrl.len,
      sourceLen(w.downloadUrl),
      sourceLen(w.uploadUrl),
      sourceLen(w.eventSourceUrl),
    ]
  )
  sumOctets(
    [
      timesOctets(3, wireOctets),
      timesOctets(2, seqOctets(rest, sizeof(ServerCapability))),
      seqOctets(requiredVariableCount, sizeof(string)),
      timesOctets(2, stringOctets(longest)),
      timesOctets(3, stringOctets(messageOctets)),
    ]
  )

proc readValue*(r: var JmapReader, v: var Session) {.rd.} =
  ## The Session resource (RFC 8620 §2). Every member is required.
  let before = r.heldOctets
  var wire = default(SessionWire)
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  let rest = seqOctets(2 * wire.capabilities.items.len + 4, sizeof(ServerCapability))
  r.build(v, sessionWork(wire, wireOctets), rest):
    parseSession(
      capabilities = wire.capabilities.items,
      accounts = wire.accounts,
      primaryAccounts = wire.primaryAccounts,
      username = wire.username,
      apiUrl = wire.apiUrl,
      downloadUrl = wire.downloadUrl,
      uploadUrl = wire.uploadUrl,
      eventSourceUrl = wire.eventSourceUrl,
      state = wire.state,
    )

template expectedKind*(T: type Session): JsonKind =
  ## An object.
  discard $T
  jkObject
