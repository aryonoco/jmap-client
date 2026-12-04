# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Per-entity failure (RFC 8620 §5.1, §5.3). A fault inside one entity
## record costs that record, reported as an item failure with its position,
## its id when one can be recovered, and the violation at its path in the
## method result; the records beside it are delivered. A body that ends
## inside a record, or a budget that runs out, fails the call.
##
## Every row runs twice: on the ``list`` of a ``/get`` (by index) and on the
## ``created`` echoes of a ``/set`` (by key). A Mailbox nests no deeper than
## its rights and holds no list, so the depth and list rows run on body
## parts, whose ``subParts`` nest and are a list.

import std/strutils

import results

import jmap_client/internal/mail/body
import jmap_client/internal/mail/email
import jmap_client/internal/mail/mailbox
import jmap_client/internal/protocol/methods
import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/primitives
import jmap_client/internal/types/identifiers

import ../mdecode
import ../mtestblock

const rights =
  """{"mayReadItems":true,"mayAddItems":true,"mayRemoveItems":true,""" &
  """"maySetSeen":true,"maySetKeywords":true,"mayCreateChild":true,""" &
  """"mayRename":true,"mayDelete":true,"maySubmit":true}"""

func mailboxWith(members: string): string =
  ## A full mailbox whose leading members are ``members``.
  "{" & members & ",\"sortOrder\":0,\"totalEmails\":0,\"unreadEmails\":0," &
    "\"totalThreads\":0,\"unreadThreads\":0,\"myRights\":" & rights &
    ",\"isSubscribed\":true}"

func mailbox(id: string): string =
  ## A full mailbox that decodes.
  mailboxWith("\"id\":\"" & id & "\",\"name\":\"Box\"")

func getBody(second: string): string =
  ## A Mailbox/get result of three mailboxes, ``second`` between two good ones.
  "{\"accountId\":\"a\",\"state\":\"s\",\"list\":[" & mailbox("mb1") & "," & second & "," &
    mailbox("mb3") & "],\"notFound\":[]}"

func setBody(second: string): string =
  ## A Mailbox/set result creating three mailboxes, ``second`` under ``c2``.
  "{\"accountId\":\"a\",\"newState\":\"s\",\"created\":{\"c1\":{\"id\":\"m1\"}," &
    "\"c2\":" & second & ",\"c3\":{\"id\":\"m3\"}}}"

func leaf(): string =
  ## A body part that is a leaf.
  """{"partId":"1","blobId":"b1","size":1,"type":"text/plain"}"""

func partsGetBody(second: string): string =
  ## A ``/get`` result of three body parts.
  "{\"accountId\":\"a\",\"state\":\"s\",\"list\":[" & leaf() & "," & second & "," &
    leaf() & "],\"notFound\":[]}"

func partsSetBody(second: string): string =
  ## A ``/set`` result creating three body parts.
  "{\"accountId\":\"a\",\"created\":{\"c1\":" & leaf() & ",\"c2\":" & second & ",\"c3\":" &
    leaf() & "}}"

func limitsWith(
    maxDepth = 300,
    maxListLength = 1_000_000,
    maxStringBytes = Opt.none(int),
    maxMemoryBytes = Opt.none(int),
): Limits =
  ## The defaults but for the limits named; every value here is accepted.
  parseLimits(
    maxResponseBytes = 1_000_000,
    maxDepth = maxDepth,
    maxListLength = maxListLength,
    maxStringBytes = maxStringBytes,
    maxMemoryBytes = maxMemoryBytes,
  )
    .get()

type Expected = object ## What the one failure must hold.
  kind*: SerdeViolationKind
  limit*: LimitKind ## read only when ``kind`` is ``svkLimit``
  tail*: string ## how the violation's path must end

func expected(kind: SerdeViolationKind, tail = ""): Expected =
  ## A violation that is not a limit.
  Expected(kind: kind, limit: lkMemoryBytes, tail: tail)

func overLimit(limit: LimitKind): Expected =
  ## A limit met inside the record.
  Expected(kind: svkLimit, limit: limit, tail: "")

proc assertFailure(f: ItemFailure, prefix: string, e: Expected) =
  ## The violation is ``e``, at a path in the method result.
  let path = $f.violation.path
  doAssert path.startsWith(prefix), path
  doAssert path.endsWith(e.tail), path & " does not end " & e.tail
  doAssert f.violation.kind == e.kind, $f.violation.kind & " not " & $e.kind
  if e.kind == svkLimit:
    doAssert f.violation.limit == e.limit, $f.violation.limit

proc assertListRow[T](body: string, limits: Limits, e: Expected) =
  ## Records 1 and 3 delivered, record 2 the one failure, at index 1.
  let r = GetResponse[T].fromWireText(body, limits)
  doAssert r.isOk, $r.error().violation.kind & " at " & $r.error().violation.path
  let g = r.get()
  doAssert g.list.len == 2, $g.list.len
  doAssert g.failures.len == 1, $g.failures.len
  let f = g.failures[0]
  doAssert f.positionKind == ipIndex and f.index == 1
  assertFailure(f, "/list/1", e)

proc assertMapRow[T](body: string, limits: Limits, e: Expected) =
  ## ``c1`` and ``c3`` created, ``c2`` the one failure, by its key.
  let r = SetResponse[T, PartialMailbox].fromWireText(body, limits)
  doAssert r.isOk, $r.error().violation.kind & " at " & $r.error().violation.path
  let s = r.get()
  doAssert s.createResults.len == 2, $s.createResults.len
  for key in ["c1", "c3"]:
    let held = s.createResults.get(parseCreationId(key).get())
    doAssert held.isSome and held.get().isOk, key
  doAssert s.createResults.get(parseCreationId("c2").get()).isNone
  doAssert s.failures.len == 1, $s.failures.len
  let f = s.failures[0]
  doAssert f.positionKind == ipKey and f.key == "c2"
  assertFailure(f, "/created/c2", e)

proc assertRow(
    listSecond, createdSecond: string, limits: Limits, e: Expected, createdTail = ""
) =
  ## One row of the table, on both shapes. The created echo holds no
  ## ``name``, so where the mailbox's fault is in ``name`` the echo's is in
  ## ``id``, and its path ends ``createdTail``.
  assertListRow[Mailbox](getBody(listSecond), limits, e)
  var forEcho = e
  forEcho.tail = createdTail
  assertMapRow[MailboxCreatedItem](setBody(createdSecond), limits, forEcho)

proc assertPartsRow(second: string, limits: Limits, e: Expected) =
  ## One row of the table on body parts, on both shapes.
  assertListRow[EmailBodyPart](partsGetBody(second), limits, e)
  assertMapRow[EmailBodyPart](partsSetBody(second), limits, e)

testCase listedRecordsAreDeliveredInOrder:
  let g = GetResponse[Mailbox].fromWireText(getBody(mailbox("mb2"))).get()
  doAssert g.list.len == 3 and g.failures.len == 0
  doAssert $g.list[0].id == "mb1" and $g.list[2].id == "mb3"
  let r = GetResponse[Mailbox]
    .fromWireText(getBody(mailboxWith("\"id\":\"mb2\",\"name\":5")))
    .get()
  doAssert $r.list[0].id == "mb1" and $r.list[1].id == "mb3", "nothing else"

testCase wrongKind:
  assertRow(
    mailboxWith("\"id\":\"mb2\",\"name\":5"),
    "{\"id\":5}",
    defaultLimits(),
    expected(svkWrongKind, "/name"),
    createdTail = "/id",
  )

testCase missingMember:
  assertRow(
    mailboxWith("\"id\":\"mb2\""),
    "{\"totalEmails\":1}",
    defaultLimits(),
    expected(svkMissingField),
  )

testCase invalidUtf8:
  assertRow(
    mailboxWith("\"id\":\"mb2\",\"name\":\"a\xFFb\""),
    "{\"id\":\"m\xFF\"}",
    defaultLimits(),
    expected(svkInvalidUtf8),
  )
  assertRow(
    mailboxWith("\"id\":\"mb2\",\"name\":\"\\udc00\""),
    "{\"id\":\"\\udc00\"}",
    defaultLimits(),
    expected(svkInvalidUtf8),
  )

testCase stringOverItsLimit:
  let long = "\"" & repeat('x', 100) & "\""
  assertRow(
    mailboxWith("\"id\":\"mb2\",\"name\":" & long),
    "{\"id\":" & long & "}",
    limitsWith(maxStringBytes = Opt.some(64)),
    overLimit(lkStringBytes),
  )

testCase nestingOverItsLimit:
  let deep =
    "{\"type\":\"multipart/mixed\",\"subParts\":[" &
    "{\"type\":\"multipart/mixed\",\"subParts\":[" & leaf() & "]}]}"
  assertPartsRow(deep, limitsWith(maxDepth = 2), overLimit(lkDepth))

testCase listOverItsLimit:
  var five: seq[string] = @[]
  for _ in 1 .. 5:
    five.add leaf()
  let wide = "{\"type\":\"multipart/mixed\",\"subParts\":[" & five.join(",") & "]}"
  assertPartsRow(wide, limitsWith(maxListLength = 4), overLimit(lkListLength))

testCase valueItsConstructorRefuses:
  assertRow(
    mailboxWith("\"id\":\"mb2\",\"name\":\"Box\",\"totalEmails\":-1"),
    "{\"id\":\"m2\",\"totalEmails\":-1}",
    defaultLimits(),
    expected(svkFieldParserFailed, "/totalEmails"),
    createdTail = "/totalEmails",
  )

testCase textThatIsNotJson:
  assertRow(
    mailboxWith("\"id\":\"mb2\",\"name\": @@@"),
    "{\"id\": @@@}",
    defaultLimits(),
    expected(svkSyntax),
  )

testCase textThatIsNotJsonAtItsFirstOctet:
  # Garbage where the record starts costs the record alone, in a map as in a
  # list: the first read only finds where each record sits.
  for garbage in ["@@@", " @@@ "]:
    assertRow(garbage, garbage, defaultLimits(), expected(svkSyntax))
  # Its first octet starts ``null``, so the record's reader meets the wrong
  # kind before it meets the rest.
  assertRow("nul", "nul", defaultLimits(), expected(svkWrongKind))

proc assertOneFailureUnder(failures: seq[ItemFailure], key, prefix: string) =
  ## The one failure is the record under ``key``, at a path under ``prefix``.
  doAssert failures.len == 1, $failures.len
  doAssert failures[0].positionKind == ipKey and failures[0].key == key
  doAssert ($failures[0].violation.path).startsWith(prefix), $failures[0].violation.path
  doAssert failures[0].violation.kind == svkSyntax, $failures[0].violation.kind

testCase updatedEchoThatIsNotJson:
  # An ``updated`` echo that is not JSON is an item failure, not "confirmed,
  # no echo": only a value that is JSON of another kind carries no echo.
  for garbage in ["@@@", "nul"]:
    let r = SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(
      "{\"accountId\":\"a\",\"updated\":{\"m1\":{\"name\":\"A\"},\"m2\":" & garbage &
        ",\"m3\":null}}"
    )
    doAssert r.isOk, garbage & ": " & $r.error().violation.kind
    let s = r.get()
    doAssert s.updateResults.len == 2, $s.updateResults.len
    doAssert s.updateResults.get(parseIdFromServer("m1").get()).get().get().isSome
    doAssert s.updateResults.get(parseIdFromServer("m3").get()).get().get().isNone
    doAssert s.updateResults.get(parseIdFromServer("m2").get()).isNone
    assertOneFailureUnder(s.failures, "m2", "/updated/m2")

testCase copyCreatedThatIsNotJson:
  let r = CopyResponse[MailboxCreatedItem].fromWireText(
    "{\"fromAccountId\":\"f\",\"accountId\":\"a\",\"created\":" &
      "{\"c1\":{\"id\":\"m1\"},\"c2\":@@@,\"c3\":{\"id\":\"m3\"}}}"
  )
  doAssert r.isOk, $r.error().violation.kind
  doAssert r.get().createResults.len == 2
  assertOneFailureUnder(r.get().failures, "c2", "/created/c2")

testCase importCreatedThatIsNotJson:
  const created = "{\"id\":\"e1\",\"blobId\":\"b1\",\"threadId\":\"t1\",\"size\":1}"
  let r = EmailImportResponse.fromWireText(
    "{\"accountId\":\"a\",\"created\":{\"c1\":" & created & ",\"c2\":@@@,\"c3\":" &
      created & "}}"
  )
  doAssert r.isOk, $r.error().violation.kind
  doAssert r.get().createResults.len == 2
  assertOneFailureUnder(r.get().failures, "c2", "/created/c2")

testCase parsedThatIsNotJson:
  let r = EmailParseResponse.fromWireText(
    "{\"accountId\":\"a\",\"parsed\":{\"b1\":{},\"b2\":@@@,\"b3\":{}}," &
      "\"notParsable\":[],\"notFound\":[]}"
  )
  doAssert r.isOk, $r.error().violation.kind
  doAssert r.get().parsed.len == 2, $r.get().parsed.len
  assertOneFailureUnder(r.get().failures, "b2", "/parsed/b2")

testCase bodyEndsInsideARecord:
  let get = getBody(mailbox("mb2"))
  let cut = get[0 ..< get.find("mb2") + 10]
  doAssert GetResponse[Mailbox].fromWireText(cut).isErr
  let set = setBody("{\"id\":\"m2\",\"totalEmails\":1}")
  let setCut = set[0 ..< set.find("m2") + 6]
  doAssert SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(setCut).isErr

testCase budgetRunsOutInsideARecord:
  let big = "\"" & repeat('x', 100_000) & "\""
  let limits = limitsWith(maxMemoryBytes = Opt.some(50_000))
  doAssert GetResponse[Mailbox].fromWireText(getBody(mailbox("mb2")), limits).isOk
  let g = GetResponse[Mailbox].fromWireText(
    getBody(mailboxWith("\"id\":\"mb2\",\"name\":" & big)), limits
  )
  doAssert g.isErr
  doAssert g.error().violation.kind == svkLimit and
    g.error().violation.limit == lkMemoryBytes
  doAssert ($g.error().violation.path).startsWith("/list/1")
  let s = SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(
    setBody("{\"id\":" & big & "}"), limits
  )
  doAssert s.isErr
  doAssert s.error().violation.kind == svkLimit and
    s.error().violation.limit == lkMemoryBytes

proc recoveredId(second: string): Opt[Id] =
  ## The id of the one failure of a list whose second record is ``second``.
  let g = GetResponse[Mailbox].fromWireText(getBody(second)).get()
  doAssert g.failures.len == 1
  g.failures[0].id

testCase budgetRunsOutRecoveringTheId:
  # The record fails before its id is read; the id is then too long for what
  # is left. A spent budget is not "no id": it fails the call.
  let big = repeat('x', 100_000)
  let limits = limitsWith(maxMemoryBytes = Opt.some(50_000))
  let r = GetResponse[Mailbox].fromWireText(
    getBody(mailboxWith("\"name\":5,\"id\":\"" & big & "\"")), limits
  )
  doAssert r.isErr, "failures " & $r.get().failures.len
  doAssert r.error().violation.kind == svkLimit
  doAssert r.error().violation.limit == lkMemoryBytes

testCase idRecovered:
  doAssert $recoveredId(mailboxWith("\"name\":5,\"id\":\"mb2\"")).get() == "mb2"
  doAssert $recoveredId(mailboxWith("\"id\":\"mb2\",\"name\":5")).get() == "mb2"
  doAssert $recoveredId(mailboxWith("\"id\":\"mb2\",\"name\": @@@")).get() == "mb2"
  doAssert recoveredId(mailboxWith("\"id\":5,\"name\":\"Box\"")).isNone
  doAssert recoveredId("[1,2]").isNone

testCase recordThatIsNotAnObject:
  assertRow("[1,2]", "7", defaultLimits(), expected(svkWrongKind))

testCase bareIdListsFailTheCall:
  doAssert GetResponse[Mailbox].fromWireText(
    """{"accountId":"a","state":"s","list":[],"notFound":["x",5]}"""
  ).isErr
  doAssert SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(
    """{"accountId":"a","destroyed":["x",5]}"""
  ).isErr

testCase keyItsConstructorRefusesFailsTheCall:
  let r = SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(
    """{"accountId":"a","created":{"#c1":{"id":"m1"}}}"""
  )
  doAssert r.isErr
  doAssert r.error().violation.kind == svkFieldParserFailed
  doAssert $r.error().violation.path == "/created/#c1"

testCase updatedWrongKindIsNoEcho:
  let r = SetResponse[MailboxCreatedItem, PartialMailbox]
    .fromWireText("""{"accountId":"a","newState":"s","updated":{"m1":null,"m2":7}}""")
    .get()
  doAssert r.updateResults.get(parseIdFromServer("m2").get()).get().get().isNone
  doAssert r.updateResults.get(parseIdFromServer("m1").get()).get().get().isNone
  doAssert r.failures.len == 0

testCase updatedEchoThatFails:
  let r = SetResponse[MailboxCreatedItem, PartialMailbox]
    .fromWireText(
      """{"accountId":"a","updated":{"m1":{"name":"A"},"m2":{"totalEmails":-1}}}"""
    )
    .get()
  doAssert r.updateResults.len == 1
  doAssert r.updateResults.get(parseIdFromServer("m1").get()).get().get().isSome
  doAssert r.failures.len == 1 and r.failures[0].key == "m2"
  doAssert $r.failures[0].violation.path == "/updated/m2/totalEmails"

testCase sameKeyTwiceLastWins:
  let r = SetResponse[MailboxCreatedItem, PartialMailbox]
    .fromWireText("""{"accountId":"a","created":{"c1":{"id":"A"},"c1":{"id":"B"}}}""")
    .get()
  doAssert r.createResults.len == 1
  doAssert $r.createResults.get(parseCreationId("c1").get()).get().get().id == "B"
  # A bad record replaced by a good one is never decoded, so never reported.
  let s = SetResponse[MailboxCreatedItem, PartialMailbox]
    .fromWireText("""{"accountId":"a","created":{"c1":{"id":5},"c1":{"id":"B"}}}""")
    .get()
  doAssert s.createResults.len == 1 and s.failures.len == 0

testCase keyInCreatedAndNotCreated:
  let r = SetResponse[MailboxCreatedItem, PartialMailbox]
    .fromWireText(
      """{"accountId":"a","created":{"c1":{"id":"m1"}},""" &
        """"notCreated":{"c1":{"type":"forbidden"}}}"""
    )
    .get()
  doAssert r.createResults.len == 1
  doAssert r.createResults.get(parseCreationId("c1").get()).get().isErr

testCase malformedSetErrorFailsTheCall:
  doAssert SetResponse[MailboxCreatedItem, PartialMailbox].fromWireText(
    """{"accountId":"a","notCreated":{"c1":{"type":5}}}"""
  ).isErr

proc manyBad(count: int): string =
  ## A Mailbox/get result whose every record has an id of the wrong kind.
  var records = newSeqOfCap[string](count)
  for _ in 1 .. count:
    records.add """{"id":5}"""
  "{\"accountId\":\"a\",\"state\":\"s\",\"list\":[" & records.join(",") & "]}"

testCase manyBadEntities:
  let body = manyBad(100_000)
  let okUnderDefaults = GetResponse[Mailbox].fromWireText(body).get()
  doAssert okUnderDefaults.failures.len == 100_000 and okUnderDefaults.list.len == 0
  let small = GetResponse[Mailbox].fromWireText(
    body, limitsWith(maxMemoryBytes = Opt.some(1_000_000))
  )
  doAssert small.error().violation.limit == lkMemoryBytes

testCase failureListIsCharged:
  # The list of records is charged before any record is read, so a budget
  # that holds it and little more is spent by the failures themselves.
  let body = manyBad(100_000)
  let list = body[body.find('[') .. body.rfind(']')]
  let spans = seq[Span].fromWireText(list).get()
  doAssert spans.len == 100_000
  var budget = seqOctets(spans.len, sizeof(Mailbox)) + 1_000_000
  var failures: seq[ItemFailure] = @[]
  let listed = decodeEntityList[Mailbox](
    list, spans, root() / "list", defaultLimits(), budget, failures
  )
  doAssert listed.isErr
  doAssert listed.error().violation.limit == lkMemoryBytes
  doAssert failures.len > 0 and failures.len < 100_000, $failures.len

testCase theListItselfMalformedFailsTheCall:
  # The list's own grammar belongs to no record, so a fault in it fails the
  # call rather than costing one record.
  let body = getBody(mailbox("mb2")).replace("},{", "},,{")
  let r = GetResponse[Mailbox].fromWireText(body)
  doAssert r.isErr
  doAssert r.error().violation.kind == svkSyntax, $r.error().violation.kind

testCase theListOverItsLengthFailsTheCall:
  # Five records under a limit of four: the result's own four members fit,
  # and the records are empty, so only the list itself can be refused.
  let r = GetResponse[Mailbox].fromWireText(
    """{"accountId":"a","state":"s","list":[{},{},{},{},{}],"notFound":[]}""",
    limitsWith(maxListLength = 4),
  )
  doAssert r.isErr
  doAssert r.error().violation.kind == svkLimit
  doAssert r.error().violation.limit == lkListLength
  doAssert $r.error().violation.path == "/list", $r.error().violation.path

testCase theListOfSpansIsCharged:
  # The record positions are collected in one pass, so their list grows as
  # it goes: each capacity is charged before it is made and is what the
  # first read holds, beside the two strings.
  const body = """{"accountId":"a","state":"s","list":[{},{},{}]}"""
  let whole = Span(a: 0, b: body.len)
  let head = decodeSlice[GetHead](body, whole, defaultLimits()).get()
  doAssert head.value.list.len == 3
  doAssert head.charged == 2 * stringOctets(1) + seqOctets(4, sizeof(Span)),
    $head.charged
  let short = decodeSlice[GetHead](
    body, whole, limitsWith(maxMemoryBytes = Opt.some(head.peakCharged - 1))
  )
  doAssert short.isErr
  doAssert short.error().violation.limit == lkMemoryBytes
  doAssert $short.error().violation.path == "/list", $short.error().violation.path
