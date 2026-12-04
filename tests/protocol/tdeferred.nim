# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Deferred decoding: a response keeps its body and one span per invocation,
## and a handle decodes its slice only when asked. Every row starts from
## body text and goes through ``decodeResponse``, ``initDispatchedResponse``
## and a handle from a real builder.

{.push raises: [].}

import jmap_client
import jmap_client/internal/protocol/builder
import jmap_client/internal/protocol/dispatch
import jmap_client/internal/protocol/methods
import jmap_client/internal/mail/mailbox
import jmap_client/internal/mail/mail_builders
import jmap_client/internal/serialisation/decode
import jmap_client/internal/types/envelope

import ../mfixtures
import ../mtestblock
import ../mtransport

const mailboxRecord =
  """"name":"x[{","parentId":null,"role":null,"sortOrder":0,""" &
  """"totalEmails":0,"unreadEmails":0,"totalThreads":0,"unreadThreads":0,""" &
  """"myRights":{"mayReadItems":true,"mayAddItems":true,"mayRemoveItems":true,""" &
  """"maySetSeen":true,"maySetKeywords":true,"mayCreateChild":true,""" &
  """"mayRename":true,"mayDelete":true,"maySubmit":true},"isSubscribed":true"""

proc dispatched(
    body: string, id: BuilderId, limits = defaultLimits()
): DispatchedResponse =
  ## The body through the envelope door and into a dispatched response.
  let r = decodeResponse(body, limits)
  doAssert r.isOk, $r.error().violation.kind
  initDispatchedResponse(r.get(), id, limits)

testCase spansSurviveSpacingAndBrackets:
  let id = makeBuilderId()
  let (_, h) = initRequestBuilder(id).addMailboxGet(makeAccountId("a"))
  let body =
    """{"methodResponses":[ [ "Mailbox/get" ,""" & "\n  " &
    """{"accountId":"a","state":"s","list":[{"id":"m]1\"",""" & mailboxRecord &
    """}],"notFound":[]}""" & "\n  , \"c0\" ] ],\"sessionState\":\"ss\"}"
  let dr = dispatched(body, id)
  let got = dr.get(h).get().value
  doAssert $got.list[0].id == "m]1\"" and got.list[0].name == "x[{"

testCase argumentsAreNotDecodedUntilAsked:
  let id = makeBuilderId()
  let (b1, firstHandle) = initRequestBuilder(id).addMailboxGet(makeAccountId("a"))
  let (_, secondHandle) = b1.addMailboxGet(makeAccountId("a"))
  let body =
    """{"methodResponses":[["Mailbox/get",{"accountId":"a","state":"s",""" &
    """"list":[],"notFound":[]},"c0"],["Mailbox/get",{"accountId":5},"c1"]],""" &
    """"sessionState":"ss"}"""
  doAssert decodeResponse(body, defaultLimits()).isOk
  let dr = dispatched(body, id)
  doAssert dr.get(firstHandle).isOk
  let e = dr.get(secondHandle).error()
  doAssert e.kind == jeProtocol and
    e.protocol.decodeCallId == Opt.some(secondHandle.callId)
  doAssert $e.protocol.violation.path == "/accountId"

testCase getTwiceIsTheSame:
  let id = makeBuilderId()
  let (_, h) = initRequestBuilder(id).addMailboxGet(makeAccountId("a"))
  let body =
    """{"methodResponses":[["Mailbox/get",{"accountId":"a","state":"s",""" &
    """"list":[{"id":"m1",""" & mailboxRecord & """}],"notFound":["n1"]},"c0"]],""" &
    """"sessionState":"ss"}"""
  let dr = dispatched(body, id)
  let first = dr.get(h).get().value
  let second = dr.get(h).get().value
  doAssert first.list.len == 1 and second.list.len == 1
  doAssert first.list[0].id == second.list[0].id
  doAssert first.list[0].name == second.list[0].name
  doAssert first.notFound == second.notFound and first.state == second.state

testCase errorInvocation:
  let id = makeBuilderId()
  let (_, h) = initRequestBuilder(id).addMailboxGet(makeAccountId("a"))
  let body =
    """{"methodResponses":[["error",{"type":"unknownMethod"},"c0"]],""" &
    """"sessionState":"ss"}"""
  let dr = dispatched(body, id)
  doAssert dr.get(h).get().kind == mokMethodError

testCase envelopeShape:
  for bad in [
    """{"methodResponses":[["a",{}]],"sessionState":"s"}""",
    """{"methodResponses":[["a","x","c"]],"sessionState":"s"}""",
    """{"methodResponses":[["a",{},5]],"sessionState":"s"}""",
    """{"sessionState":"s"}""",
  ]:
    doAssert decodeResponse(bad, defaultLimits()).isErr, bad

testCase createdIdsOptionalRule:
  let wrongKind = decodeResponse(
    """{"methodResponses":[],"sessionState":"s","createdIds":[1,2]}""", defaultLimits()
  )
  doAssert wrongKind.isOk and wrongKind.get().createdIds.isNone
  let badValue = decodeResponse(
    """{"methodResponses":[],"sessionState":"s","createdIds":{"k":5}}""",
    defaultLimits(),
  )
  doAssert badValue.isErr
  doAssert $badValue.error().violation.path == "/createdIds/k"

testCase limitInsideAMethodResult:
  let id = makeBuilderId()
  let (_, queryHandle) = initRequestBuilder(id).addMailboxQuery(makeAccountId("a"))
  # The limit bounds the members of every object and the items of every
  # array, so it must let the envelope (two members, three items to an
  # invocation) and the result (five members) through: five, and an ``ids``
  # list of six. The envelope decodes under it; the method result does not.
  let limits =
    parseLimits(maxResponseBytes = 50_000_000, maxDepth = 300, maxListLength = 5).get()
  let body =
    """{"methodResponses":[["Mailbox/query",{"accountId":"a","queryState":"q",""" &
    """"canCalculateChanges":false,"position":0,""" &
    """"ids":["a","b","c","d","e","f"]},"c0"]],"sessionState":"ss"}"""
  let dr = dispatched(body, id, limits)
  let e = dr.get(queryHandle).error()
  doAssert e.kind == jeLimit
  doAssert e.limit.limit == lkListLength and e.limit.configured == 5

testCase limitInsideAnErrorInvocation:
  # A limit that ends a call is ``jeLimit`` wherever it is met, the
  # arguments of an ``"error"`` invocation included: the caller's own limit
  # fired, and the server sent nothing malformed.
  let id = makeBuilderId()
  let (_, queryHandle) = initRequestBuilder(id).addMailboxQuery(makeAccountId("a"))
  let limits = parseLimits(
      maxResponseBytes = 50_000_000,
      maxDepth = 300,
      maxListLength = 1_000,
      maxStringBytes = Opt.some(16),
    )
    .get()
  let body =
    """{"methodResponses":[["error",{"type":"serverFail",""" &
    """"description":"far longer than sixteen octets"},"c0"]],""" &
    """"sessionState":"ss"}"""
  let dr = dispatched(body, id, limits)
  let e = dr.get(queryHandle).error()
  doAssert e.kind == jeLimit, $e.kind
  doAssert e.limit.limit == lkStringBytes and e.limit.configured == 16
  doAssert $e.limit.path == "/description", $e.limit.path

proc cannedClient(response: string): JmapClient =
  ## A client whose transport answers the session, then ``response`` with
  ## status 200 and ``application/json``.
  initJmapClient(
    directEndpoint("https://example.com/jmap").get(),
    bearerCredential("test-token").get(),
    newCannedTransport(makeSessionJsonWithCoreCaps(realisticCoreCaps()), response),
  )
    .get()

testCase notJsonIsProtocol:
  let client = cannedClient("<html>")
  let (b1, _) = client.newBuilder().addMailboxGet(makeAccountId("a"))
  let e = client.send(b1.freeze()).error()
  doAssert e.kind == jeProtocol, $e

testCase problemDetailsOn200:
  let client = cannedClient(
    """{"type":"urn:ietf:params:jmap:error:limit","limit":"maxSizeRequest"}"""
  )
  let (b1, _) = client.newBuilder().addMailboxGet(makeAccountId("a"))
  let e = client.send(b1.freeze()).error()
  doAssert e.kind == jeRequest, $e
