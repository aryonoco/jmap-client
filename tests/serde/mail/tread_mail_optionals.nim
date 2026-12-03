# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The sparse projections of RFC 8621 §2, §4, §6 and §7, and the email
## shapes: on ``PartialMailbox``, ``PartialIdentity``, ``PartialEmail``,
## ``Email``, ``ParsedEmail`` and ``PartialEmailSubmission`` every member the wire may omit, given each JSON kind
## it does not expect, reads as none (an ``Opt``), absent (a ``FieldEcho``)
## or the default the type holds; the right kind reads as a value; and the
## members whose ``null`` means something keep absent, ``null`` and a value
## apart.

import results

import jmap_client/internal/mail/email
import jmap_client/internal/mail/email_submission
import jmap_client/internal/mail/identity
import jmap_client/internal/mail/mailbox
import jmap_client/internal/types/field_echo
import jmap_client/internal/types/wire_containers

import ../../mdecode
import ../../mtestblock

type Member = object
  ## One member of a projection: its wire name, the JSON kind it expects
  ## and a value of that kind it accepts.
  name*: string
  expected*: JsonKind
  valid*: string

const samples = [
  (jkString, "\"x\""),
  (jkInteger, "7"),
  (jkNumber, "1.5"),
  (jkBool, "true"),
  (jkArray, "[1]"),
  (jkObject, """{"a":1}"""),
] ## One value of every JSON kind but ``null``.

const rights =
  """{"mayReadItems":true,"mayAddItems":true,"mayRemoveItems":true,""" &
  """"maySetSeen":true,"maySetKeywords":true,"mayCreateChild":true,""" &
  """"mayRename":true,"mayDelete":true,"maySubmit":true}"""

const mailboxMembers = [
  Member(name: "id", expected: jkString, valid: "\"m1\""),
  Member(name: "name", expected: jkString, valid: "\"Inbox\""),
  Member(name: "parentId", expected: jkString, valid: "\"m0\""),
  Member(name: "role", expected: jkString, valid: "\"inbox\""),
  Member(name: "sortOrder", expected: jkInteger, valid: "3"),
  Member(name: "totalEmails", expected: jkInteger, valid: "4"),
  Member(name: "unreadEmails", expected: jkInteger, valid: "5"),
  Member(name: "totalThreads", expected: jkInteger, valid: "6"),
  Member(name: "unreadThreads", expected: jkInteger, valid: "7"),
  Member(name: "myRights", expected: jkObject, valid: rights),
  Member(name: "isSubscribed", expected: jkBool, valid: "false"),
]

const identityMembers = [
  Member(name: "id", expected: jkString, valid: "\"i1\""),
  Member(name: "name", expected: jkString, valid: "\"Alice\""),
  Member(name: "email", expected: jkString, valid: "\"a@example.com\""),
  Member(name: "replyTo", expected: jkArray, valid: """[{"email":"r@example.com"}]"""),
  Member(name: "bcc", expected: jkArray, valid: """[{"email":"b@example.com"}]"""),
  Member(name: "textSignature", expected: jkString, valid: "\"-- a\""),
  Member(name: "htmlSignature", expected: jkString, valid: "\"<p>a</p>\""),
  Member(name: "mayDelete", expected: jkBool, valid: "true"),
]

const leafPart = """{"type":"text/plain","partId":"1","blobId":"b1","size":1}"""

const emailMembers = [
  Member(name: "id", expected: jkString, valid: "\"e1\""),
  Member(name: "blobId", expected: jkString, valid: "\"b1\""),
  Member(name: "threadId", expected: jkString, valid: "\"t1\""),
  Member(name: "mailboxIds", expected: jkObject, valid: """{"m1":true}"""),
  Member(name: "keywords", expected: jkObject, valid: """{"$seen":true}"""),
  Member(name: "size", expected: jkInteger, valid: "5"),
  Member(name: "receivedAt", expected: jkString, valid: "\"2026-01-15T09:00:00Z\""),
  Member(name: "messageId", expected: jkArray, valid: """["a@b"]"""),
  Member(name: "inReplyTo", expected: jkArray, valid: """["a@b"]"""),
  Member(name: "references", expected: jkArray, valid: """["a@b"]"""),
  Member(name: "sender", expected: jkArray, valid: """[{"email":"a@b"}]"""),
  Member(name: "from", expected: jkArray, valid: """[{"email":"a@b"}]"""),
  Member(name: "to", expected: jkArray, valid: """[{"email":"a@b"}]"""),
  Member(name: "cc", expected: jkArray, valid: """[{"email":"a@b"}]"""),
  Member(name: "bcc", expected: jkArray, valid: """[{"email":"a@b"}]"""),
  Member(name: "replyTo", expected: jkArray, valid: """[{"email":"a@b"}]"""),
  Member(name: "subject", expected: jkString, valid: "\"s\""),
  Member(name: "sentAt", expected: jkString, valid: "\"2026-01-15T09:00:00+01:00\""),
  Member(name: "headers", expected: jkArray, valid: """[{"name":"X","value":"y"}]"""),
  Member(name: "bodyStructure", expected: jkObject, valid: leafPart),
  Member(name: "bodyValues", expected: jkObject, valid: """{"1":{"value":"v"}}"""),
  Member(name: "textBody", expected: jkArray, valid: "[" & leafPart & "]"),
  Member(name: "htmlBody", expected: jkArray, valid: "[" & leafPart & "]"),
  Member(name: "attachments", expected: jkArray, valid: "[" & leafPart & "]"),
  Member(name: "hasAttachment", expected: jkBool, valid: "true"),
  Member(name: "preview", expected: jkString, valid: "\"p\""),
]

const envelopeJson =
  """{"mailFrom":{"email":"a@b.c","parameters":null},""" &
  """"rcptTo":[{"email":"b@c.d","parameters":{"RET":"FULL"}}]}"""

const submissionMembers = [
  Member(name: "id", expected: jkString, valid: "\"s1\""),
  Member(name: "identityId", expected: jkString, valid: "\"i1\""),
  Member(name: "emailId", expected: jkString, valid: "\"e1\""),
  Member(name: "threadId", expected: jkString, valid: "\"t1\""),
  Member(name: "envelope", expected: jkObject, valid: envelopeJson),
  Member(name: "sendAt", expected: jkString, valid: "\"2026-01-15T09:00:00Z\""),
  Member(name: "undoStatus", expected: jkString, valid: "\"final\""),
  Member(
    name: "deliveryStatus",
    expected: jkObject,
    valid: """{"b@c.d":{"smtpReply":"250 OK","delivered":"yes","displayed":"yes"}}""",
  ),
  Member(name: "dsnBlobIds", expected: jkArray, valid: """["b1"]"""),
  Member(name: "mdnBlobIds", expected: jkArray, valid: """["b2"]"""),
]

const namedHeaderMaps = 2
  ## ``requestedHeaders`` and ``requestedHeadersAll``, filled from members
  ## named ``header:...`` rather than from one member each.

const storedOnly = ["id", "blobId", "mailboxIds", "keywords", "size", "receivedAt"]
  ## The metadata of a stored email that a parsed one does not have.

func fieldName(member: string): string =
  ## The field a member is held in: ``from`` is a Nim keyword.
  if member == "from": "fromAddr" else: member

proc isUnset[T](v: T, member: string): bool =
  ## Whether ``member`` of ``v`` holds nothing: none, absent, or the
  ## default of a member held with one.
  result = false
  var found = false
  for name, field in fieldPairs(v):
    if name == fieldName(member):
      found = true
      when typeof(field) is FieldEcho:
        result = field.kind == fekAbsent
      elif typeof(field) is Opt:
        result = field.isNone
      elif typeof(field) is bool:
        result = not field
      else:
        result = field.len == 0
  doAssert found, "no member " & member

proc memberCount[T](v: T): int =
  ## How many members ``T`` has.
  result = 0
  for _, _ in fieldPairs(v):
    inc result

proc decodeOne[T](member, text: string): T =
  ## ``T`` from an object holding only ``member`` with the value ``text``.
  let body = "{\"" & member & "\":" & text & "}"
  let decoded = T.fromWireText(body)
  doAssert decoded.isOk, $T & " refused " & body
  decoded.get()

proc everyMemberListed[T](members: openArray[Member]) =
  ## The table covers every member of ``T``, so no member goes untried.
  doAssert memberCount(default(T)) == members.len, $T

proc wrongKindsReadAsNone[T](members: openArray[Member]) =
  ## Each member, given each kind it does not expect, is none or absent;
  ## the right kind is a value, so the check is not vacuous.
  for m in members:
    doAssert not decodeOne[T](m.name, m.valid).isUnset(m.name), $T & "." & m.name
    for (kind, text) in samples:
      if kind != m.expected:
        doAssert decodeOne[T](m.name, text).isUnset(m.name),
          $T & "." & m.name & " given " & text

proc threeStates[T](
    member, valid: string, read: proc(v: T): FieldEchoKind {.nimcall, raises: [].}
) =
  ## ``member`` absent, ``null`` and a value read as three states.
  doAssert read(T.fromWireText("{}").get()) == fekAbsent, member
  doAssert read(decodeOne[T](member, "null")) == fekNull, member
  doAssert read(decodeOne[T](member, valid)) == fekValue, member

testCase partialMailboxWrongKindsReadAsNone:
  everyMemberListed[PartialMailbox](mailboxMembers)
  wrongKindsReadAsNone[PartialMailbox](mailboxMembers)

testCase partialIdentityWrongKindsReadAsNone:
  everyMemberListed[PartialIdentity](identityMembers)
  wrongKindsReadAsNone[PartialIdentity](identityMembers)

testCase emailShapesWrongKindsReadAsNone:
  doAssert memberCount(default(PartialEmail)) == emailMembers.len + namedHeaderMaps
  doAssert memberCount(default(Email)) == emailMembers.len + namedHeaderMaps
  wrongKindsReadAsNone[PartialEmail](emailMembers)
  wrongKindsReadAsNone[Email](emailMembers)
  var parsed: seq[Member] = @[]
  for m in emailMembers:
    if m.name notin storedOnly:
      parsed.add m
  doAssert memberCount(default(ParsedEmail)) == parsed.len + namedHeaderMaps
  wrongKindsReadAsNone[ParsedEmail](parsed)

testCase partialEmailSubmissionWrongKindsReadAsNone:
  everyMemberListed[PartialEmailSubmission](submissionMembers)
  wrongKindsReadAsNone[PartialEmailSubmission](submissionMembers)

testCase partialEmailSubmissionKeepsThreeStates:
  threeStates[PartialEmailSubmission](
    "envelope",
    envelopeJson,
    proc(v: PartialEmailSubmission): FieldEchoKind =
      v.envelope.kind,
  )
  threeStates[PartialEmailSubmission](
    "deliveryStatus",
    """{}""",
    proc(v: PartialEmailSubmission): FieldEchoKind =
      v.deliveryStatus.kind,
  )

testCase partialEmailKeepsThreeStates:
  threeStates[PartialEmail](
    "subject",
    "\"s\"",
    proc(v: PartialEmail): FieldEchoKind =
      v.subject.kind,
  )
  threeStates[PartialEmail](
    "from",
    """[{"email":"a@b"}]""",
    proc(v: PartialEmail): FieldEchoKind =
      v.fromAddr.kind,
  )
  threeStates[PartialEmail](
    "bodyStructure",
    leafPart,
    proc(v: PartialEmail): FieldEchoKind =
      v.bodyStructure.kind,
  )

testCase partialMailboxKeepsThreeStates:
  threeStates[PartialMailbox](
    "parentId",
    "\"m0\"",
    proc(v: PartialMailbox): FieldEchoKind =
      v.parentId.kind,
  )
  threeStates[PartialMailbox](
    "role",
    "\"inbox\"",
    proc(v: PartialMailbox): FieldEchoKind =
      v.role.kind,
  )

testCase partialIdentityKeepsThreeStates:
  threeStates[PartialIdentity](
    "replyTo",
    """[{"email":"r@example.com"}]""",
    proc(v: PartialIdentity): FieldEchoKind =
      v.replyTo.kind,
  )
  threeStates[PartialIdentity](
    "bcc",
    """[{"email":"b@example.com"}]""",
    proc(v: PartialIdentity): FieldEchoKind =
      v.bcc.kind,
  )

testCase rightKindWrongInsideIsAViolation:
  # The leniency is about the JSON kind only (RFC 8621 §2: a role is a
  # string; this one holds a control character).
  let e = PartialMailbox.fromWireText("""{"role":"in\u0001box"}""").error()
  doAssert e.violation.kind == svkFieldParserFailed
  doAssert $e.violation.path == "/role"
  let f = PartialIdentity.fromWireText("""{"replyTo":[{"email":""}]}""").error()
  doAssert f.violation.kind == svkFieldParserFailed
  doAssert $f.violation.path == "/replyTo/0"
