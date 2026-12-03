# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The tree decoders and the typed reader agree. For every captured fixture
## and every fixture value of ``mfixtures``, each part that decodes as one of
## the ported types is decoded both ways: both succeed with equal values, or
## both fail. Raw text (``extras``) is compared as parsed JSON. Where the two
## differ by design, the case is named and the reader's outcome asserted.
## The tree decoders, and this test with them, go in Task 18.

import std/algorithm
import std/json
import std/macros
import std/os
import std/strutils

import results

import jmap_client/internal/mail/addresses
import jmap_client/internal/mail/body
import jmap_client/internal/mail/email
import jmap_client/internal/mail/email_submission
import jmap_client/internal/mail/headers
import jmap_client/internal/mail/identity
import jmap_client/internal/mail/keyword
import jmap_client/internal/mail/mailbox
import jmap_client/internal/mail/mailbox_changes_response
import jmap_client/internal/mail/mail_methods
import jmap_client/internal/mail/serde_addresses
import jmap_client/internal/mail/serde_body
import jmap_client/internal/mail/serde_email
import jmap_client/internal/mail/serde_email_submission
import jmap_client/internal/mail/serde_headers
import jmap_client/internal/mail/serde_identity
import jmap_client/internal/mail/serde_keyword
import jmap_client/internal/mail/serde_mailbox
import jmap_client/internal/mail/serde_snippet
import jmap_client/internal/mail/serde_thread
import jmap_client/internal/mail/serde_vacation
import jmap_client/internal/mail/snippet
import jmap_client/internal/mail/submission_envelope
import jmap_client/internal/mail/submission_status
import jmap_client/internal/mail/thread as mail_thread
import jmap_client/internal/mail/vacation
import jmap_client/internal/protocol/methods
import jmap_client/internal/serialisation/serde_envelope
import jmap_client/internal/serialisation/serde_errors
import jmap_client/internal/serialisation/serde_framework
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/serialisation/serde_session
import jmap_client/internal/types/account_capability_schemas
import jmap_client/internal/types/capabilities
import jmap_client/internal/types/envelope
import jmap_client/internal/types/field_echo
import jmap_client/internal/types/errors
import jmap_client/internal/types/framework
import jmap_client/internal/types/identifiers
import jmap_client/internal/types/primitives
import jmap_client/internal/types/session as types_session

import ../mbulk
import ../mdecode
import ../mfixtures
import ../mserde_fixtures
import ../mwire_encode

macro capturedFixtures(): untyped =
  ## Every captured fixture, by name, embedded at compile time.
  let dir = currentSourcePath().parentDir.parentDir / "testdata" / "captured"
  var names: seq[string] = @[]
  for kind, path in walkDir(dir):
    if kind == pcFile and path.endsWith(".json"):
      names.add path
  names.sort()
  result = nnkBracket.newTree()
  for path in names:
    result.add nnkTupleConstr.newTree(
      newLit(path.extractFilename), newLit(staticRead(path))
    )

const captured = capturedFixtures()

type Tally = object ## How many parts of each kind were compared.
  compared*: int
  bothFailed*: int

var tally = Tally(compared: 0, bothFailed: 0)

proc agree[T](node: JsonNode, where: string) =
  ## ``T`` decoded from ``node`` by the tree decoder and by the reader.
  let tree =
    when T is ParsedEmail:
      parsedEmailFromJson(node)
    elif T is EmailComparator:
      emailComparatorFromJson(node)
    else:
      T.fromJson(node)
  let typed = T.fromWire(node)
  doAssert tree.isOk == typed.isOk,
    where & ": " & $T & " tree " & $tree.isOk & ", reader " & $typed.isOk & " for " &
      $node
  if tree.isOk:
    when T is Email:
      doAssert tree.get().toJsonForFixture() == typed.get().toJsonForFixture(),
        where & ": Email"
    elif compiles(tree.get().toJson()):
      doAssert tree.get().toJson() == typed.get().toJson(), where & ": " & $T
    else:
      doAssert tree.get() == typed.get(), where & ": " & $T
    inc tally.compared
  else:
    inc tally.bothFailed

proc agreeSnippet(node: JsonNode, where: string) =
  ## A search snippet, whose tree decoder is a named entry point.
  let tree = searchSnippetFromJson(node)
  let typed = SearchSnippet.fromWire(node)
  doAssert tree.isOk == typed.isOk, where & ": SearchSnippet"
  if tree.isOk:
    doAssert tree.get().toJson() == typed.get().toJson(), where & ": SearchSnippet"
    inc tally.compared
  else:
    inc tally.bothFailed

proc agreeHeader(key: string, value: JsonNode, where: string) =
  ## A header property, parsed in the form its name gives: one value, or
  ## each of all the instances.
  let parsedKey = parseHeaderPropertyName(key)
  if parsedKey.isErr:
    return
  let form = parsedKey.get().form
  let values =
    if parsedKey.get().isAll and value.kind == JArray:
      value.getElems()
    else:
      @[value]
  for i, item in values:
    let tree = parseHeaderValue(form, item)
    let typed = HeaderValue.fromWire(form, item)
    doAssert tree.isOk == typed.isOk, where & "/" & $i & ": HeaderValue"
    if tree.isOk:
      doAssert tree.get().toJson() == typed.get().toJson(), where & ": HeaderValue"
      inc tally.compared
    else:
      inc tally.bothFailed

proc agreeKeyed[T](uri: string, data: JsonNode, where: string) =
  ## The capability ``uri`` with ``data``, decoded both ways.
  let tree = T.fromJson(uri, data)
  let typed = T.fromWire(uri, data)
  doAssert tree.isOk == typed.isOk,
    where & ": " & $T & " tree " & $tree.isOk & ", reader " & $typed.isOk
  if tree.isOk:
    doAssert tree.get().toJson() == typed.get().toJson(), where & ": " & $T
    inc tally.compared
  else:
    inc tally.bothFailed

proc agreeAccount(node: JsonNode, where: string) =
  ## An account, each of its capabilities and their typed payloads.
  agree[Account](node, where)
  let caps = node{"accountCapabilities"}
  if caps.isNil or caps.kind != JObject:
    return
  for uri, data in caps.pairs:
    agreeKeyed[AccountCapabilityEntry](uri, data, where & "/" & uri)
    case parseCapabilityKind(uri)
    of ckMail:
      agree[MailAccountCapabilities](data, where & "/" & uri)
    of ckSubmission:
      agree[SubmissionAccountCapabilities](data, where & "/" & uri)
    else:
      discard

proc agreeSession(node: JsonNode, where: string) =
  ## A session and every part of it that has a reader.
  agree[Session](node, where)
  for uri, data in node{"capabilities"}.pairs:
    agreeKeyed[ServerCapability](uri, data, where & "/capabilities/" & uri)
    if parseCapabilityKind(uri) == ckCore:
      agree[CoreCapabilities](data, where & "/capabilities/" & uri)
  for id, account in node{"accounts"}.pairs:
    agreeAccount(account, where & "/accounts/" & id)
  for key in ["downloadUrl", "uploadUrl", "eventSourceUrl"]:
    agree[UriTemplate](node{key}, where & "/" & key)

func isSession(node: JsonNode): bool =
  ## A session document: an object with capabilities and accounts.
  node.kind == JObject and node{"capabilities"} != nil and
    node{"capabilities"}.kind == JObject and node{"accounts"} != nil and
    node{"accounts"}.kind == JObject

const
  stateKeys = [
    "state", "oldState", "newState", "sessionState", "queryState", "oldQueryState",
    "newQueryState",
  ]
  setErrorMaps = ["notCreated", "notUpdated", "notDestroyed", "notCopied"]
  countKeys = ["total", "position"]

proc visitMember(key: string, value: JsonNode, where: string)
  ## A member, by its name; defined below, as it recurses through ``visit``.

proc agreeEach[T](node: JsonNode, where: string) =
  ## Each element of a list.
  if node.isNil or node.kind != JArray:
    return
  for i, item in node.getElems():
    agree[T](item, where & "/" & $i)

proc agreeValues[T](node: JsonNode, where: string) =
  ## Each value of a map that is an object.
  if node.isNil or node.kind != JObject:
    return
  for key, item in node.pairs:
    if item.kind == JObject:
      agree[T](item, where & "/" & key)

proc visitMailGet(name: string, list: JsonNode, where: string) =
  ## The records of a mail ``/get``, read as the full record and as the
  ## sparse projection: a projection that omits a required member is
  ## refused by both as a full record.
  case name
  of "Mailbox/get":
    agreeEach[Mailbox](list, where)
    agreeEach[PartialMailbox](list, where)
    for i, item in list.getElems():
      let role = item{"role"}
      if role != nil and role.kind == JString:
        agree[MailboxRole](role, where & "/" & $i & "/role")
  of "Thread/get":
    agreeEach[mail_thread.Thread](list, where)
    agreeEach[PartialThread](list, where)
  of "Identity/get":
    agreeEach[Identity](list, where)
    agreeEach[PartialIdentity](list, where)
  of "VacationResponse/get":
    agreeEach[VacationResponse](list, where)
    agreeEach[PartialVacationResponse](list, where)
  of "SearchSnippet/get":
    for i, item in list.getElems():
      agreeSnippet(item, where & "/" & $i)
  of "Email/get":
    agreeEach[Email](list, where)
    agreeEach[PartialEmail](list, where)
  of "EmailSubmission/get":
    agreeEach[AnyEmailSubmission](list, where)
    agreeEach[PartialEmailSubmission](list, where)
  else:
    discard

proc recordText[T](v: T): string =
  ## A record as text, for comparing two decodes of it.
  when T is Email:
    $v.toJsonForFixture()
  elif compiles(v.toJson()):
    $v.toJson()
  else:
    ""

proc shapeOf[T](r: GetResponse[T]): string =
  ## What a ``/get`` result holds, records by their text.
  var text = $r.accountId & "|" & $r.state & "|" & $r.notFound.len
  for record in r.list:
    text.add "|" & recordText(record)
  text

proc shapeOf[T, U](r: SetResponse[T, U]): string =
  ## What a ``/set`` result holds, outcome by outcome.
  var text = $r.accountId & "|" & $r.oldState & "|" & $r.newState
  for cid, outcome in r.createResults:
    text.add "|" & $cid & "=" & (if outcome.isOk: recordText(outcome.get())
    else: "err")
  for id, outcome in r.updateResults:
    text.add "|" & $id & "=" & $outcome.isOk
  for id, outcome in r.destroyResults:
    text.add "|" & $id & "=" & $outcome.isOk
  text

proc shapeOf[T](r: CopyResponse[T]): string =
  ## What a ``/copy`` result holds.
  var text = $r.fromAccountId & "|" & $r.accountId & "|" & $r.newState
  for cid, outcome in r.createResults:
    text.add "|" & $cid & "=" & (if outcome.isOk: recordText(outcome.get())
    else: "err")
  text

proc shapeOf(r: EmailImportResponse): string =
  ## What an Email/import result holds.
  var text = $r.accountId & "|" & $r.newState
  for cid, outcome in r.createResults:
    text.add "|" & $cid & "=" & (if outcome.isOk: recordText(outcome.get())
    else: "err")
  text

proc shapeOf[T](r: ChangesResponse[T]): string =
  ## What a ``/changes`` result holds.
  $r.accountId & "|" & $r.oldState & "|" & $r.newState & "|" & $r.hasMoreChanges & "|" &
    $r.created.len & "|" & $r.updated.len & "|" & $r.destroyed.len

proc shapeOf(r: MailboxChangesResponse): string =
  ## A Mailbox/changes result, with its extension.
  shapeOf(r.base) & "|" & $r.updatedProperties.isSome

proc shapeOf[T](r: QueryResponse[T]): string =
  ## What a ``/query`` result holds.
  $r.accountId & "|" & $r.queryState & "|" & $r.position & "|" & $r.ids.len & "|" &
    $r.total.isSome & "|" & $r.limit.isSome

proc shapeOf[T](r: QueryChangesResponse[T]): string =
  ## What a ``/queryChanges`` result holds.
  $r.oldQueryState & "|" & $r.newQueryState & "|" & $r.total.isSome & "|" &
    $r.removed.len & "|" & $r.added.len

proc agreeResult[R](node: JsonNode, where: string) =
  ## A whole method result, decoded by the tree decoder and through
  ## ``decodeMethod``, which decodes each record on its own: both succeed
  ## with the same records and no item failure, or both fail, or the tree
  ## refused the call where the reader set records aside.
  let tree = R.fromJson(node)
  let typed = R.fromWire(node)
  when compiles(typed.get().failures):
    if tree.isErr and typed.isOk and typed.get().failures.len > 0:
      # By design (spec §5.9): the records the tree refused cost only
      # themselves. Each was compared on its own above.
      inc tally.bothFailed
      return
  doAssert tree.isOk == typed.isOk,
    where & ": " & $R & " tree " & $tree.isOk & ", reader " & $typed.isOk
  if tree.isOk:
    when compiles(typed.get().failures):
      doAssert typed.get().failures.len == 0, where & ": " & $R
    doAssert shapeOf(tree.get()) == shapeOf(typed.get()), where & ": " & $R
    inc tally.compared
  else:
    inc tally.bothFailed

proc agreeMailResult(name: string, args: JsonNode, where: string) =
  ## The mail method results with a tree decoder of their own.
  case name
  of "Mailbox/get":
    agreeResult[GetResponse[Mailbox]](args, where)
  of "Mailbox/set":
    agreeResult[SetResponse[MailboxCreatedItem, PartialMailbox]](args, where)
  of "Mailbox/changes":
    agreeResult[MailboxChangesResponse](args, where)
  of "Thread/get":
    agreeResult[GetResponse[mail_thread.Thread]](args, where)
  of "Identity/get":
    agreeResult[GetResponse[Identity]](args, where)
  of "Identity/set":
    agreeResult[SetResponse[IdentityCreatedItem, PartialIdentity]](args, where)
  of "Email/get":
    agreeResult[GetResponse[Email]](args, where)
  of "Email/set":
    agreeResult[SetResponse[EmailCreatedItem, PartialEmail]](args, where)
  of "Email/copy":
    agreeResult[CopyResponse[EmailCreatedItem]](args, where)
  of "Email/import":
    agreeResult[EmailImportResponse](args, where)
  of "Email/changes":
    agreeResult[ChangesResponse[Email]](args, where)
  of "Email/query":
    agreeResult[QueryResponse[Email]](args, where)
  of "Email/queryChanges":
    agreeResult[QueryChangesResponse[Email]](args, where)
  of "EmailSubmission/get":
    agreeResult[GetResponse[AnyEmailSubmission]](args, where)
  else:
    discard

proc agreeReaderOnly(name: string, args: JsonNode, where: string) =
  ## Email/parse and SearchSnippet/get, whose tree decoders are private to
  ## their module: the reader decodes every record, as many as were sent.
  case name
  of "Email/parse":
    let typed = EmailParseResponse.fromWire(args)
    doAssert typed.isOk and typed.get().failures.len == 0, where
    let parsed = args{"parsed"}
    doAssert typed.get().parsed.len == (if parsed.isNil: 0 else: parsed.len), where
    inc tally.compared
  of "SearchSnippet/get":
    let typed = SearchSnippetGetResponse.fromWire(args)
    doAssert typed.isOk and typed.get().failures.len == 0, where
    doAssert typed.get().list.len == args{"list"}.len, where
    inc tally.compared
  else:
    discard

proc visitInvocation(name: string, args: JsonNode, where: string) =
  ## The mail records a method response holds, by the method's name, and
  ## the whole result.
  agreeMailResult(name, args, where)
  agreeReaderOnly(name, args, where)
  let list = args{"list"}
  if list != nil and list.kind == JArray:
    visitMailGet(name, list, where & "/list")
  case name
  of "Mailbox/set":
    agreeValues[MailboxCreatedItem](args{"created"}, where & "/created")
    agreeValues[PartialMailbox](args{"updated"}, where & "/updated")
  of "Identity/set":
    agreeValues[IdentityCreatedItem](args{"created"}, where & "/created")
    agreeValues[PartialIdentity](args{"updated"}, where & "/updated")
  of "VacationResponse/set":
    agreeValues[PartialVacationResponse](args{"updated"}, where & "/updated")
  of "Email/set":
    agreeValues[EmailCreatedItem](args{"created"}, where & "/created")
    agreeValues[PartialEmail](args{"updated"}, where & "/updated")
  of "Email/copy", "Email/import":
    agreeValues[EmailCreatedItem](args{"created"}, where & "/created")
  of "Email/parse":
    agreeValues[ParsedEmail](args{"parsed"}, where & "/parsed")
  of "EmailSubmission/set":
    agreeValues[EmailSubmissionCreatedItem](args{"created"}, where & "/created")
    agreeValues[PartialEmailSubmission](args{"updated"}, where & "/updated")
  else:
    discard

const
  addressKeys = ["from", "to", "cc", "bcc", "replyTo", "sender"]
  partListKeys = ["textBody", "htmlBody", "attachments", "subParts"]

proc visitMailObject(key: string, value: JsonNode, where: string) =
  ## An object member of a mail record whose name says which type it is.
  case key
  of "keywords":
    agree[KeywordSet](value, where)
  of "mailboxIds":
    agree[MailboxIdSet](value, where)
  of "myRights":
    agree[MailboxRights](value, where)
  of "bodyStructure":
    agree[EmailBodyPart](value, where)
  of "bodyValues":
    agreeValues[EmailBodyValue](value, where)
  of "envelope":
    agree[Envelope](value, where)
  of "mailFrom":
    agree[ReversePath](value, where)
  of "parameters":
    agree[SubmissionParams](value, where)
  of "deliveryStatus":
    agree[DeliveryStatusMap](value, where)
    agreeValues[DeliveryStatus](value, where)
  else:
    discard

proc visitMail(key: string, value: JsonNode, where: string) =
  ## A member of a mail record whose name says which type it is.
  if key.startsWith("header:"):
    agreeHeader(key, value, where)
  elif value.kind == JObject:
    visitMailObject(key, value, where)
  elif key in addressKeys:
    agreeEach[EmailAddress](value, where)
  elif key == "headers":
    agreeEach[EmailHeader](value, where)
  elif key in partListKeys:
    agreeEach[EmailBodyPart](value, where)
  elif key == "rcptTo":
    agree[NonEmptyRcptList](value, where)
    agreeEach[SubmissionAddress](value, where)

proc visit(node: JsonNode, where: string) =
  ## Every part of ``node`` that is one of the ported types.
  case node.kind
  of JObject:
    for key, value in node.pairs:
      visitMember(key, value, where & "/" & key)
  of JArray:
    if node.len == 3 and node[0].kind == JString and node[0].getStr() == "error":
      agree[MethodError](node[1], where & "/1")
    elif node.len == 3 and node[0].kind == JString and node[1].kind == JObject:
      visitInvocation(node[0].getStr(), node[1], where & "/1")
    for i, item in node.getElems():
      visit(item, where & "/" & $i)
  of JNull, JBool, JInt, JFloat, JString:
    discard

proc visitSubmissionString(key: string, value: JsonNode, where: string) =
  ## A submission's string member whose name says which type it is.
  if key == "undoStatus":
    agree[UndoStatus](value, where)
  elif key == "delivered":
    agree[ParsedDeliveredState](value, where)
  elif key == "displayed":
    agree[ParsedDisplayedState](value, where)

proc visitString(key: string, value: JsonNode, where: string) =
  ## A string member whose name says which type it is.
  if key == "accountId":
    agree[AccountId](value, where)
  elif key in stateKeys:
    agree[JmapState](value, where)
  elif key == "id":
    agree[Id](value, where)
  elif key == "blobId":
    agree[BlobId](value, where)
  elif key == "receivedAt":
    agree[UTCDate](value, where)
  elif key == "sentAt":
    agree[Date](value, where)
  else:
    visitSubmissionString(key, value, where)

proc visitContainer(key: string, value: JsonNode, where: string) =
  ## A map of set errors, or a list of added items.
  if key in setErrorMaps and value.kind == JObject:
    for id, err in value.pairs:
      agree[SetError](err, where & "/" & id)
  elif key == "added" and value.kind == JArray:
    for i, item in value.getElems():
      if item.kind == JObject:
        agree[AddedItem](item, where & "/" & $i)

proc visitMember(key: string, value: JsonNode, where: string) =
  ## A member, by its name, then everything inside it.
  visitMail(key, value, where)
  case value.kind
  of JString:
    visitString(key, value, where)
  of JInt:
    if key in countKeys:
      agree[UnsignedInt](value, where)
  of JObject, JArray:
    visitContainer(key, value, where)
  of JNull, JBool, JFloat:
    discard
  visit(value, where)

proc submissionFixtures(): seq[JsonNode] =
  ## The submission fixtures' wire forms: envelopes with every parameter,
  ## and a /get and a /set response holding them.
  let full = makeFullEnvelope().toJson()
  let plain = makeEnvelope().toJson()
  let statuses = %*{
    "a@example.com": makeDeliveryStatus().toJson(),
    "b@example.com": {
      "smtpReply": "550-5.1.1 no\r\n550 5.1.1 such user",
      "delivered": "no",
      "displayed": "x-vendor",
    },
  }
  var submissions: seq[JsonNode] = @[]
  for (status, envelope) in [("pending", full), ("final", plain), ("canceled", full)]:
    submissions.add %*{
      "id": "es-" & status,
      "identityId": "i1",
      "emailId": "e1",
      "threadId": "t1",
      "envelope": envelope,
      "sendAt": "2026-01-15T09:00:00Z",
      "undoStatus": status,
      "deliveryStatus": statuses,
      "dsnBlobIds": ["b1"],
      "mdnBlobIds": [],
    }
  @[
    full,
    plain,
    makeFullSubmissionAddress().toJson(),
    %*["EmailSubmission/get", {"accountId": "a", "list": submissions}, "c0"],
    %*[
      "EmailSubmission/set",
      {
        "accountId": "a",
        "created": {"k0": {"id": "s1", "undoStatus": "final"}},
        "updated": {"s2": {"undoStatus": "canceled", "envelope": nil}},
      },
      "c1",
    ],
  ]

block capturedFixturesAgree:
  for (name, text) in captured:
    let node = parseJson(text)
    if node.kind == JObject and not node.hasKey("methodResponses") and
        node.hasKey("type") and not node.hasKey("capabilities"):
      # A problem-details body: the reader decodes the server's own octets.
      let tree = RequestError.fromJson(node)
      let typed = RequestError.fromWireText(text)
      doAssert tree.isOk and typed.isOk, name
      doAssert tree.get().toJson() == typed.get().toJson(), name
      inc tally.compared
    if isSession(node):
      # The reader decodes the server's own octets, the tree its parse.
      let tree = Session.fromJson(node)
      let typed = Session.fromWireText(text)
      doAssert tree.isOk and typed.isOk, name
      doAssert tree.get().toJson() == typed.get().toJson(), name
      inc tally.compared
      agreeSession(node, name)
    visit(node, name)

block fixtureValuesAgree:
  let errors = [
    makeRequestError().toJson(),
    requestError(
      "urn:ietf:params:jmap:error:limit",
      status = Opt.some(400),
      title = Opt.some("t"),
      detail = Opt.some("d"),
      limit = Opt.some("maxSizeRequest"),
      extras = Opt.some(toRaw(%*{"vendor": [1, {"a": nil}]})),
    )
      .toJson(),
  ]
  for node in errors:
    agree[RequestError](node, "requestError")
  for node in [
    makeMethodError().toJson(),
    methodError("x", Opt.some("d"), Opt.some(toRaw(%*{"y": 1}))).toJson(),
  ]:
    agree[MethodError](node, "methodError")
  for node in [
    makeSetErrorInvalidProperties().toJson(),
    makeSetErrorAlreadyExists().toJson(),
    setErrorBlobNotFound("blobNotFound", @[makeBlobId()]).toJson(),
    setErrorInvalidEmail("invalidEmail", @["from"]).toJson(),
    setErrorTooManyRecipients("tooManyRecipients", zeroUint()).toJson(),
    setErrorInvalidRecipients("invalidRecipients", @["a@b"]).toJson(),
    setErrorTooLarge("tooLarge", Opt.some(zeroUint())).toJson(),
    setError("forbidden", Opt.some("no"), Opt.some(toRaw(%*{"properties": ["p"]})))
      .toJson(),
  ]:
    agree[SetError](node, "setError")
  for node in [makeComparator().toJson(), makeComparatorWithCollation().toJson()]:
    agree[Comparator](node, "comparator")
  agree[AddedItem](makeAddedItem().toJson(), "addedItem")
  agree[ResultReference](makeResultReference().toJson(), "resultReference")
  agree[MaxChanges](makeMaxChanges().toJson(), "maxChanges")
  agree[MethodCallId](makeMcid().toJson(), "methodCallId")
  agree[CreationId](makeCreationId().toJson(), "creationId")
  agree[PropertyName](makePropertyName().toJson(), "propertyName")
  for node in [
    goldenResponseJson(),
    validResponseJson(),
    goldenSessionJson(),
    validSessionJson(),
    makeGetResponseJson(),
    makeChangesResponseJson(),
    makeSetResponseJson(),
    makeQueryResponseJson(),
    makeEmailJson(),
    makeParsedEmailJson(),
  ]:
    if isSession(node):
      agreeSession(node, "mfixtures")
    visit(node, "mfixtures")
  agree[Email](makeEmailJson(), "email")
  agree[PartialEmail](makeEmailJson(), "email")
  agree[ParsedEmail](makeParsedEmailJson(), "parsedEmail")
  agree[Email](makeEmail().toJsonForFixture(), "makeEmail")
  agree[ParsedEmail](makeParsedEmail().toJson(), "makeParsedEmail")
  for node in [makeEmailComparator().toJson(), makeKeywordComparator().toJson()]:
    agree[EmailComparator](node, "emailComparator")
  agree[EmailCreatedItem](
    %*{"id": "e1", "blobId": "b1", "threadId": "t1", "size": 3}, "emailCreatedItem"
  )
  for i, item in parseJson(realisticEmailsJson(300)).getElems():
    agree[Email](item, "realistic/" & $i)
    agree[PartialEmail](item, "realistic/" & $i)
    visit(item, "realistic/" & $i)
  agreeSnippet(makeSearchSnippetJson(), "searchSnippet")
  for (i, node) in submissionFixtures().pairs:
    visit(node, "submission/" & $i)
  visitInvocation(
    "SearchSnippet/get", makeSearchSnippetGetResponseJson(), "searchSnippetGet"
  )
  for caps in [realisticCoreCaps(), zeroCoreCaps()]:
    agree[CoreCapabilities](caps.toJson(), "coreCapabilities")
  agreeSession(parseSessionFromArgs(makeSessionArgs()).toJson(), "sessionArgs")
  let leaf = makeFilterCondition()
  let tree = makeFilterNot(makeFilterAnd(@[leaf, makeFilterOr(@[leaf, leaf])]))
  let typed = Filter[int].fromWire(tree.toJson())
  doAssert typed.isOk and typed.get().toJson() == tree.toJson()
  inc tally.compared

block byDesign:
  # Spec §5.4: an optional member of the wrong JSON kind reads as none. The
  # tree decoder refused ``isAscending`` of the wrong kind on a comparator.
  let wrongKind = %*{"property": "subject", "isAscending": "yes"}
  doAssert Comparator.fromJson(wrongKind).isErr
  doAssert Comparator.fromWire(wrongKind).get().direction == sdServerDefault
  # The same rule on the mail account capability: its three limits and its
  # list of sort options, of the wrong kind, read as none and as the empty
  # set where the tree decoder refused them.
  let mail = %*{
    "maxMailboxesPerEmail": "x",
    "maxSizeAttachmentsPerEmail": 1,
    "emailQuerySortOptions": {},
    "mayCreateTopLevelMailbox": true,
  }
  doAssert MailAccountCapabilities.fromJson(mail).isErr
  let typedMail = MailAccountCapabilities.fromWire(mail).get()
  doAssert typedMail.maxMailboxesPerEmail.isNone
  doAssert typedMail.emailQuerySortOptions.len == 0
  # The mail records: an ``Opt`` of the wrong kind reads as none, a
  # ``FieldEcho`` as absent, and a member held with a default as that
  # default, where the tree decoder refused each.
  let partial = %*{"sortOrder": "1", "parentId": 5, "myRights": []}
  doAssert PartialMailbox.fromJson(partial).isErr
  let typedPartial = PartialMailbox.fromWire(partial).get()
  doAssert typedPartial.sortOrder.isNone and typedPartial.myRights.isNone
  doAssert typedPartial.parentId.kind == fekAbsent
  let ident = %*{"id": "i1", "email": "a@b", "name": 1, "mayDelete": "yes", "bcc": {}}
  doAssert Identity.fromJson(ident).isErr
  let typedIdent = Identity.fromWire(ident).get()
  doAssert typedIdent.name == "" and typedIdent.mayDelete == daUnreported
  doAssert typedIdent.bcc.isNone
  let vacation = %*{"id": "singleton", "isEnabled": true, "fromDate": 1}
  doAssert VacationResponse.fromJson(vacation).isErr
  doAssert VacationResponse.fromWire(vacation).get().fromDate.isNone
  let created = %*{"id": "m1", "totalEmails": "3"}
  doAssert MailboxCreatedItem.fromJson(created).isErr
  doAssert MailboxCreatedItem.fromWire(created).get().totalEmails.isNone
  doAssert parseHeaderValue(hfAddresses, %"x").isErr
  doAssert HeaderValue.fromWire(hfAddresses, %"x").get().addresses.isNone
  # The email shapes: metadata, convenience headers and body members of the
  # wrong kind read as none, absent or their default.
  let email = %*{"size": "1", "headers": {}, "hasAttachment": "no"}
  doAssert Email.fromJson(email).isErr
  let typedEmail = Email.fromWire(email).get()
  doAssert typedEmail.size.isNone and typedEmail.headers.isNone
  doAssert not typedEmail.hasAttachment
  let partialEmail = %*{"id": 1, "subject": 2, "bodyStructure": []}
  doAssert PartialEmail.fromJson(partialEmail).isErr
  let typedPartialEmail = PartialEmail.fromWire(partialEmail).get()
  doAssert typedPartialEmail.id.isNone and typedPartialEmail.subject.kind == fekAbsent
  doAssert typedPartialEmail.bodyStructure.kind == fekAbsent
  doAssert parsedEmailFromJson(%*{"threadId": 1}).isErr
  doAssert ParsedEmail.fromWire(%*{"threadId": 1}).get().threadId.isNone
  let bodyValue = %*{"value": "v", "isTruncated": "yes"}
  doAssert EmailBodyValue.fromJson(bodyValue).isErr
  doAssert not EmailBodyValue.fromWire(bodyValue).get().isTruncated
  # The submission shapes: an address's parameters, a created submission's
  # optionals and every member of the sparse projection, of the wrong kind,
  # read as none or absent where the tree decoder refused them.
  let address = %*{"email": "a@b", "parameters": "x"}
  doAssert SubmissionAddress.fromJson(address).isErr
  doAssert SubmissionAddress.fromWire(address).get().parameters.isNone
  let createdSub = %*{"id": "s1", "threadId": 1, "sendAt": [], "undoStatus": {}}
  doAssert EmailSubmissionCreatedItem.fromJson(createdSub).isErr
  let typedCreated = EmailSubmissionCreatedItem.fromWire(createdSub).get()
  doAssert typedCreated.threadId.isNone and typedCreated.undoStatus.isNone
  let partialSub = %*{"envelope": [], "deliveryStatus": 1, "dsnBlobIds": {}}
  doAssert PartialEmailSubmission.fromJson(partialSub).isErr
  let typedSub = PartialEmailSubmission.fromWire(partialSub).get()
  doAssert typedSub.envelope.kind == fekAbsent
  doAssert typedSub.deliveryStatus.kind == fekAbsent and typedSub.dsnBlobIds.isNone
  let fullSub = %*{
    "id": "s1",
    "identityId": "i1",
    "emailId": "e1",
    "threadId": "t1",
    "sendAt": "2026-01-15T09:00:00Z",
    "undoStatus": "final",
    "envelope": 1,
    "deliveryStatus": [],
  }
  doAssert AnyEmailSubmission.fromJson(fullSub).isErr
  let typedFull = AnyEmailSubmission.fromWire(fullSub).get().asFinal().get()
  doAssert typedFull.envelope.isNone and typedFull.deliveryStatus.isNone

block byDesignPerRecord:
  # Spec §5.9: a record that does not decode costs that record, not the
  # call. The tree decoder refused the whole result.
  let get = %*{
    "accountId": "a",
    "state": "s",
    "list": [
      {"id": "m1", "name": 5},
      {
        "id": "m2",
        "name": "Box",
        "sortOrder": 0,
        "totalEmails": 0,
        "unreadEmails": 0,
        "totalThreads": 0,
        "unreadThreads": 0,
        "myRights": {
          "mayReadItems": true,
          "mayAddItems": true,
          "mayRemoveItems": true,
          "maySetSeen": true,
          "maySetKeywords": true,
          "mayCreateChild": true,
          "mayRename": true,
          "mayDelete": true,
          "maySubmit": true,
        },
        "isSubscribed": true,
      },
    ],
    "notFound": [],
  }
  doAssert GetResponse[Mailbox].fromJson(get).isErr
  let typedGet = GetResponse[Mailbox].fromWire(get).get()
  doAssert typedGet.list.len == 1 and typedGet.failures.len == 1
  doAssert typedGet.failures[0].positionKind == ipIndex
  doAssert $typedGet.failures[0].id.get() == "m1"
  let set = %*{"accountId": "a", "newState": "s", "created": {"c1": {"id": 5}}}
  doAssert SetResponse[MailboxCreatedItem, PartialMailbox].fromJson(set).isErr
  let typedSet = SetResponse[MailboxCreatedItem, PartialMailbox].fromWire(set).get()
  doAssert typedSet.createResults.len == 0 and typedSet.failures.len == 1
  doAssert typedSet.failures[0].positionKind == ipKey
  # A Mailbox/changes ``updatedProperties`` of the wrong kind reads as none.
  let changes = %*{
    "accountId": "a",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
    "updatedProperties": "name",
  }
  doAssert MailboxChangesResponse.fromJson(changes).isErr
  doAssert MailboxChangesResponse.fromWire(changes).get().updatedProperties.isNone

doAssert tally.compared > 13_500,
  $tally.compared & " compared, " & $tally.bothFailed & " refused by both"
