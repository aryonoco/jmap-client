# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the Email entity (RFC 8621 §4): the full record, the sparse
## projection, the parsed message of Email/parse, the payload of a created
## email, and the email sort criterion.
##
## The three email shapes share one walk. Members with fixed names are read
## into a wire record; a member named ``header:...`` is a header the request
## asked for by name (§4.1.3), parsed in the form its name gives, and the
## rest are skipped. Every member the wire may omit reads as none or as the
## default the type holds when it is absent, ``null`` or of the wrong kind.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import std/strutils

import ../types/collation
import ../types/field_echo
import ../types/identifiers
import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_field_echo
import ../serialisation/read_framework
import ../serialisation/read_primitives
import ../serialisation/sort_direction
import ./addresses
import ./body
import ./email
import ./headers
import ./keyword
import ./mailbox
import ./read_addresses
import ./read_body
import ./read_headers
import ./read_keyword
import ./read_mailbox

# The generic list, optional and map readers find these readers by mixin
# where they are instantiated; an instance made earlier elsewhere is reused,
# so an import alone may count as unused. Re-exported, they always count.
export read_addresses, read_body, read_headers, read_keyword, read_mailbox

{.pragma: rd, raises: [IOError, JmapReadError].}

const
  headerPrefix = "header:"
  messageOctets = 96
    ## Longer than any message the header name's constructor composes, less
    ## the segment it quotes.

# =============================================================================
# Headers asked for by name
# =============================================================================

type DynamicHeaders = object
  ## The ``header:...`` members of one email, in wire order: those that ask
  ## for one instance and those that ask for all of them (``:all``).
  single*: seq[(HeaderPropertyKey, HeaderValue)]
  all*: seq[(HeaderPropertyKey, seq[HeaderValue])]

func plus(a, b: int): int =
  ## ``a + b`` for counts of octets, saturating at ``int.high``.
  if a > int.high - b:
    int.high
  else:
    a + b

func times(k, n: int): int =
  ## ``k * n`` for counts of octets, saturating at ``int.high``.
  if n > 0 and k > int.high div n:
    int.high
  else:
    k * n

func headerKeyWork(raw: string): int =
  ## A bound on what the header name's constructor allocates for ``raw``:
  ## the copy past the prefix, its segments, one per colon and one more,
  ## and their list (grown by doubling, the old block and the new live
  ## together), the lower-cased name and a normalised copy of the form, or
  ## a refusal holding the name and a message joined twice around a quoted
  ## segment.
  var colons = 0
  for c in raw:
    if c == ':':
      inc colons
  let strings = times(6, stringOctets(plus(raw.len, messageOctets)))
  let segments = times(9, plus(colons, 1))
  let list = times(3, seqOctets(plus(times(2, colons), 6), sizeof(string)))
  plus(strings, plus(segments, list))

proc headerKeyOf(
    r: var JmapReader, raw: string, v: var HeaderPropertyKey
) {.raises: [JmapReadError].} =
  ## ``raw`` through the header name's constructor, charged first. What it
  ## keeps is its lower-cased name, shorter than ``raw``.
  let work = headerKeyWork(raw)
  r.charge(work)
  var outcome = parseHeaderPropertyName(raw)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  r.refund(work - stringOctets(raw.len))

proc readAllInstances(
    r: var JmapReader, form: HeaderForm, v: var seq[HeaderValue]
) {.rd.} =
  ## Every instance of a header, in ``form``. RFC 8621 §4.1.3 sends an
  ## empty list for a header the message lacks. ``null`` reads as that
  ## empty list, as the std/json decoder read it; another kind is refused, as
  ## only the map of headers is optional, not the list a requested header
  ## maps to.
  if r.kind() == jkNull:
    r.skipValue()
    v = @[]
    return
  r.expectKind(jkArray)
  let count = r.countAhead()
  r.charge(seqOctets(count, sizeof(HeaderValue)))
  var items = newSeqOfCap[HeaderValue](count)
  r.forElements(i):
    if i >= count:
      r.failWith(
        SerdeViolation(
          kind: svkSyntax, syntaxDetail: "more items than the scanner counted"
        )
      )
    var item = default(HeaderValue)
    r.withIndex(i):
      r.readHeaderValue(form, item)
    items.add move(item)
  v = move(items)

proc makeRoom[T](r: var JmapReader, s: var seq[T]) {.raises: [JmapReadError].} =
  ## Room for one more entry. How many headers an email names is not known
  ## until its members are walked, so a full list is replaced by one twice
  ## as long, charged before it is allocated; the old one is refunded once
  ## its entries are moved out.
  let cap = s.capacity
  if s.len < cap:
    return
  let grown = max(4, times(2, cap))
  r.charge(seqOctets(grown, sizeof(T)))
  var bigger = newSeqOfCap[T](grown)
  for item in s.mitems:
    bigger.add move(item)
  s = move(bigger)
  r.refund(seqOctets(cap, sizeof(T)))

proc readNamedHeader(r: var JmapReader, raw: string, v: var DynamicHeaders) {.rd.} =
  ## A ``header:...`` member: its name parsed, then its value in the form
  ## the name gives. The name is the reader's buffer, valid until the value
  ## is read, so it is parsed first.
  r.withMember(raw):
    var key = default(HeaderPropertyKey)
    r.headerKeyOf(raw, key)
    let form = key.form
    if key.isAll:
      var values: seq[HeaderValue] = @[]
      r.readAllInstances(form, values)
      r.makeRoom(v.all)
      v.all.add (move(key), move(values))
    else:
      var value = default(HeaderValue)
      r.readHeaderValue(form, value)
      r.makeRoom(v.single)
      v.single.add (move(key), move(value))

proc promote[K, V](
    r: var JmapReader, entries: sink seq[(K, V)], v: var Opt[WireMap[K, V]]
) {.raises: [JmapReadError].} =
  ## None when no header was named, which keeps "not asked for" apart from
  ## "asked for and absent" (§4.1.3); otherwise the map, whose index is
  ## charged before it is built. The entries are already charged.
  var owned = entries
  let n = owned.len
  if n == 0:
    v = Opt.none(WireMap[K, V])
    return
  r.charge(wireMapOctets(K, V, n) - seqOctets(n, sizeof((K, V))))
  v = Opt.some(wireMapFromOwned(move(owned)))

template readShape(r: var JmapReader, wire: untyped, dyn: var DynamicHeaders) =
  ## One of the email shapes: its fixed members into ``wire``, the headers
  ## named by its members into ``dyn``, anything else skipped.
  r.readRecordAnd(wire, wireKey):
    if wireKey.startsWith(headerPrefix):
      r.readNamedHeader(wireKey, dyn)
    else:
      r.skipValue()

func orDefault[T](o: sink Opt[T]): T =
  ## The value held, moved out, or the type's default: the empty list, map
  ## or string, or false.
  var held = o
  case held.isOk
  of true:
    move(held.unsafeValue)
  of false:
    default(T)

# =============================================================================
# Email
# =============================================================================

type EmailWire = object ## A full email's fixed members as sent.
  id*: Opt[Id]
  blobId*: Opt[BlobId]
  threadId*: Opt[Id]
  mailboxIds*: Opt[MailboxIdSet]
  keywords*: Opt[KeywordSet]
  size*: Opt[UnsignedInt]
  receivedAt*: Opt[UTCDate]
  messageId*: Opt[seq[string]]
  inReplyTo*: Opt[seq[string]]
  references*: Opt[seq[string]]
  sender*: Opt[seq[EmailAddress]]
  `from`*: Opt[seq[EmailAddress]]
  to*: Opt[seq[EmailAddress]]
  cc*: Opt[seq[EmailAddress]]
  bcc*: Opt[seq[EmailAddress]]
  replyTo*: Opt[seq[EmailAddress]]
  subject*: Opt[string]
  sentAt*: Opt[Date]
  headers*: Opt[seq[EmailHeader]]
  bodyStructure*: Opt[EmailBodyPart]
  bodyValues*: Opt[WireMap[PartId, EmailBodyValue]]
  textBody*: Opt[seq[EmailBodyPart]]
  htmlBody*: Opt[seq[EmailBodyPart]]
  attachments*: Opt[seq[EmailBodyPart]]
  hasAttachment*: Opt[bool]
  preview*: Opt[string]

proc readValue*(r: var JmapReader, v: var Email) {.rd.} =
  ## An email, sparse or whole: every member may be omitted, as a
  ## property-filtered Email/get sends it.
  var wire = default(EmailWire)
  var dyn = default(DynamicHeaders)
  r.readShape(wire, dyn)
  var requested = Opt.none(WireMap[HeaderPropertyKey, HeaderValue])
  var requestedAll = Opt.none(WireMap[HeaderPropertyKey, seq[HeaderValue]])
  r.promote(move(dyn.single), requested)
  r.promote(move(dyn.all), requestedAll)
  v = Email(
    id: move(wire.id),
    blobId: move(wire.blobId),
    threadId: move(wire.threadId),
    mailboxIds: move(wire.mailboxIds),
    keywords: move(wire.keywords),
    size: wire.size,
    receivedAt: move(wire.receivedAt),
    messageId: move(wire.messageId),
    inReplyTo: move(wire.inReplyTo),
    references: move(wire.references),
    sender: move(wire.sender),
    fromAddr: move(wire.`from`),
    to: move(wire.to),
    cc: move(wire.cc),
    bcc: move(wire.bcc),
    replyTo: move(wire.replyTo),
    subject: move(wire.subject),
    sentAt: move(wire.sentAt),
    headers: move(wire.headers),
    requestedHeaders: move(requested),
    requestedHeadersAll: move(requestedAll),
    bodyStructure: move(wire.bodyStructure),
    bodyValues: orDefault(move(wire.bodyValues)),
    textBody: orDefault(move(wire.textBody)),
    htmlBody: orDefault(move(wire.htmlBody)),
    attachments: orDefault(move(wire.attachments)),
    hasAttachment: orDefault(wire.hasAttachment),
    preview: orDefault(move(wire.preview)),
  )

template expectedKind*(T: type Email): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# PartialEmail
# =============================================================================

type PartialEmailWire = object
  ## A sparse projection's fixed members as sent: those whose ``null``
  ## means something keep it apart from absent.
  id*: Opt[Id]
  blobId*: Opt[BlobId]
  threadId*: Opt[Id]
  mailboxIds*: Opt[MailboxIdSet]
  keywords*: Opt[KeywordSet]
  size*: Opt[UnsignedInt]
  receivedAt*: Opt[UTCDate]
  messageId*: FieldEcho[seq[string]]
  inReplyTo*: FieldEcho[seq[string]]
  references*: FieldEcho[seq[string]]
  sender*: FieldEcho[seq[EmailAddress]]
  `from`*: FieldEcho[seq[EmailAddress]]
  to*: FieldEcho[seq[EmailAddress]]
  cc*: FieldEcho[seq[EmailAddress]]
  bcc*: FieldEcho[seq[EmailAddress]]
  replyTo*: FieldEcho[seq[EmailAddress]]
  subject*: FieldEcho[string]
  sentAt*: FieldEcho[Date]
  headers*: Opt[seq[EmailHeader]]
  bodyStructure*: FieldEcho[EmailBodyPart]
  bodyValues*: Opt[WireMap[PartId, EmailBodyValue]]
  textBody*: Opt[seq[EmailBodyPart]]
  htmlBody*: Opt[seq[EmailBodyPart]]
  attachments*: Opt[seq[EmailBodyPart]]
  hasAttachment*: Opt[bool]
  preview*: Opt[string]

proc readValue*(r: var JmapReader, v: var PartialEmail) {.rd.} =
  ## A sparse projection, as Email/set echoes an update: every member may
  ## be omitted.
  var wire = default(PartialEmailWire)
  var dyn = default(DynamicHeaders)
  r.readShape(wire, dyn)
  var requested = Opt.none(WireMap[HeaderPropertyKey, HeaderValue])
  var requestedAll = Opt.none(WireMap[HeaderPropertyKey, seq[HeaderValue]])
  r.promote(move(dyn.single), requested)
  r.promote(move(dyn.all), requestedAll)
  v = PartialEmail(
    id: move(wire.id),
    blobId: move(wire.blobId),
    threadId: move(wire.threadId),
    mailboxIds: move(wire.mailboxIds),
    keywords: move(wire.keywords),
    size: wire.size,
    receivedAt: move(wire.receivedAt),
    messageId: move(wire.messageId),
    inReplyTo: move(wire.inReplyTo),
    references: move(wire.references),
    sender: move(wire.sender),
    fromAddr: move(wire.`from`),
    to: move(wire.to),
    cc: move(wire.cc),
    bcc: move(wire.bcc),
    replyTo: move(wire.replyTo),
    subject: move(wire.subject),
    sentAt: move(wire.sentAt),
    headers: move(wire.headers),
    requestedHeaders: move(requested),
    requestedHeadersAll: move(requestedAll),
    bodyStructure: move(wire.bodyStructure),
    bodyValues: move(wire.bodyValues),
    textBody: move(wire.textBody),
    htmlBody: move(wire.htmlBody),
    attachments: move(wire.attachments),
    hasAttachment: wire.hasAttachment,
    preview: move(wire.preview),
  )

template expectedKind*(T: type PartialEmail): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# ParsedEmail
# =============================================================================

type ParsedEmailWire = object
  ## A parsed message's fixed members as sent. Of the metadata only
  ## ``threadId`` may come; the rest are not read.
  threadId*: Opt[Id]
  messageId*: Opt[seq[string]]
  inReplyTo*: Opt[seq[string]]
  references*: Opt[seq[string]]
  sender*: Opt[seq[EmailAddress]]
  `from`*: Opt[seq[EmailAddress]]
  to*: Opt[seq[EmailAddress]]
  cc*: Opt[seq[EmailAddress]]
  bcc*: Opt[seq[EmailAddress]]
  replyTo*: Opt[seq[EmailAddress]]
  subject*: Opt[string]
  sentAt*: Opt[Date]
  headers*: Opt[seq[EmailHeader]]
  bodyStructure*: Opt[EmailBodyPart]
  bodyValues*: Opt[WireMap[PartId, EmailBodyValue]]
  textBody*: Opt[seq[EmailBodyPart]]
  htmlBody*: Opt[seq[EmailBodyPart]]
  attachments*: Opt[seq[EmailBodyPart]]
  hasAttachment*: Opt[bool]
  preview*: Opt[string]

proc readValue*(r: var JmapReader, v: var ParsedEmail) {.rd.} =
  ## A message parsed from a blob by Email/parse: an email without the
  ## metadata a stored one has.
  var wire = default(ParsedEmailWire)
  var dyn = default(DynamicHeaders)
  r.readShape(wire, dyn)
  var requested = Opt.none(WireMap[HeaderPropertyKey, HeaderValue])
  var requestedAll = Opt.none(WireMap[HeaderPropertyKey, seq[HeaderValue]])
  r.promote(move(dyn.single), requested)
  r.promote(move(dyn.all), requestedAll)
  v = ParsedEmail(
    threadId: move(wire.threadId),
    messageId: move(wire.messageId),
    inReplyTo: move(wire.inReplyTo),
    references: move(wire.references),
    sender: move(wire.sender),
    fromAddr: move(wire.`from`),
    to: move(wire.to),
    cc: move(wire.cc),
    bcc: move(wire.bcc),
    replyTo: move(wire.replyTo),
    subject: move(wire.subject),
    sentAt: move(wire.sentAt),
    headers: move(wire.headers),
    requestedHeaders: move(requested),
    requestedHeadersAll: move(requestedAll),
    bodyStructure: move(wire.bodyStructure),
    bodyValues: orDefault(move(wire.bodyValues)),
    textBody: orDefault(move(wire.textBody)),
    htmlBody: orDefault(move(wire.htmlBody)),
    attachments: orDefault(move(wire.attachments)),
    hasAttachment: orDefault(wire.hasAttachment),
    preview: orDefault(move(wire.preview)),
  )

template expectedKind*(T: type ParsedEmail): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# EmailCreatedItem
# =============================================================================

proc readValue*(r: var JmapReader, v: var EmailCreatedItem) {.rd.} =
  ## What Email/set, Email/copy and Email/import send back for a created
  ## email: its four members are its wire names, and RFC 8621 requires each.
  r.readRecord(v)

template expectedKind*(T: type EmailCreatedItem): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# EmailComparator
# =============================================================================

type
  ComparatorWire = object ## An email sort criterion's fixed members as sent.
    property*: string
    isAscending*: Opt[bool]
    collation*: Opt[string]

  KeywordMember = object
    ## The ``keyword`` member: its text when it is a string, and otherwise
    ## the kind sent, which only a keyword sort refuses.
    text*: Opt[string]
    sentKind*: Opt[JsonKind]

proc readValue(r: var JmapReader, v: var KeywordMember) {.rd.} =
  ## A string is kept; any other value is skipped and its kind noted.
  let k = r.kind()
  if k == jkString:
    var text = ""
    readValue(r, text)
    v = KeywordMember(text: Opt.some(move(text)), sentKind: Opt.none(JsonKind))
  else:
    r.skipValue()
    v = KeywordMember(text: Opt.none(string), sentKind: Opt.some(k))

proc keywordOf(
    r: var JmapReader, member: KeywordMember, held: int, v: var Keyword
) {.raises: [JmapReadError].} =
  ## The keyword a keyword sort requires, through the lenient constructor;
  ## its copy was charged with the criterion.
  if held == 0:
    r.failMissing("keyword")
  for k in member.sentKind:
    r.failAt(
      "keyword",
      SerdeViolation(kind: svkWrongKind, expectedKind: jkString, actualKind: k),
    )
  for text in member.text:
    var outcome = parseKeywordFromServer(text)
    case outcome.isOk
    of true:
      v = move(outcome.unsafeValue)
    of false:
      r.failAt(
        "keyword",
        SerdeViolation(kind: svkFieldParserFailed, inner: move(outcome.unsafeError)),
      )

proc build(
    r: var JmapReader,
    wire: sink ComparatorWire,
    member: sink KeywordMember,
    held: int,
    v: var EmailComparator,
) {.raises: [JmapReadError].} =
  ## The criterion from its pieces, which die here. ``property`` names a
  ## keyword sort, which needs ``keyword``, or a plain one, which ignores it.
  let direction = sortDirectionFromWire(wire.isAscending)
  var collation = Opt.none(CollationAlgorithm)
  r.collationOf(wire.collation, collation)
  for ksp in KeywordSortProperty:
    if $ksp == wire.property:
      var keyword = default(Keyword)
      r.keywordOf(member, held, keyword)
      v = keywordComparator(ksp, keyword, direction, collation)
      return
  for psp in PlainSortProperty:
    if $psp == wire.property:
      v = plainComparator(psp, direction, collation)
      return
  r.failAt(
    "property",
    SerdeViolation(
      kind: svkEnumNotRecognised,
      enumTypeLabel: "sort property",
      rawValue: move(wire.property),
    ),
  )

proc readValue*(r: var JmapReader, v: var EmailComparator) {.rd.} =
  ## An email sort criterion (RFC 8621 §4.4.2). ``isAscending`` and
  ## ``collation`` of the wrong kind read as absent. The constructors copy
  ## the keyword and the collation, or a refusal copies what it refuses, so
  ## twice what was read is charged for the call.
  let before = r.heldOctets
  var wire = default(ComparatorWire)
  var member = default(KeywordMember)
  var held = 0
  r.readRecordAnd(wire, wireKey):
    if wireKey == "keyword":
      r.readMember(member, "keyword", held)
    else:
      r.skipValue()
  let wireOctets = r.heldOctets - before
  r.charge(2 * wireOctets)
  r.build(move(wire), move(member), held, v)
  r.refund(2 * wireOctets)

template expectedKind*(T: type EmailComparator): JsonKind =
  ## An object.
  discard $T
  jkObject
