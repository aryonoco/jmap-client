# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## A consumer of ``import jmap_client`` alone can read and print an item
## failure: the failure lists are public fields, so their element type must
## be nameable and printable from the hub, or a consumer could only drop
## what the library set aside. Nothing here imports an internal module.

{.push raises: [].}

import jmap_client

import ../mtestblock

const sessionJson =
  """{"username":"u","apiUrl":"https://jmap.example.com/api/",""" &
  """"downloadUrl":"https://jmap.example.com/d/{accountId}/{blobId}/{name}?accept={type}",""" &
  """"uploadUrl":"https://jmap.example.com/u/{accountId}/",""" &
  """"eventSourceUrl":"https://jmap.example.com/e/?types={types}&closeafter={closeafter}&ping={ping}",""" &
  """"state":"s1","capabilities":{"urn:ietf:params:jmap:core":{"maxSizeUpload":1,""" &
  """"maxConcurrentUpload":1,"maxSizeRequest":1000000,"maxConcurrentRequests":1,""" &
  """"maxCallsInRequest":16,"maxObjectsInGet":100,"maxObjectsInSet":100,""" &
  """"collationAlgorithms":[]},"urn:ietf:params:jmap:mail":{}},""" &
  """"accounts":{"A1":{"name":"a","isPersonal":true,"isReadOnly":false,""" &
  """"accountCapabilities":{"urn:ietf:params:jmap:mail":{"maxMailboxesPerEmail":1,""" &
  """"maxMailboxDepth":1,"maxSizeMailboxName":100,"maxSizeAttachmentsPerEmail":1,""" &
  """"emailQuerySortOptions":[],"mayCreateTopLevelMailbox":true}}}},""" &
  """"primaryAccounts":{"urn:ietf:params:jmap:mail":"A1"}}"""

# The second email's id is a string but no Id, so it alone is set aside.
const emailGetJson =
  """{"methodResponses":[["Email/get",{"accountId":"A1","state":"es1",""" &
  """"list":[{"id":"em-1"},{"id":""},{"id":"em-3"}],"notFound":[]},"c0"]],""" &
  """"sessionState":"s1"}"""

proc replaying(bodies: seq[string]): Transport =
  ## Answers each request with the next body, as a 200 carrying JSON.
  var next = 0
  let sendImpl: SendProc = proc(
      req: HttpRequest
  ): Result[HttpResponse, TransportError] {.closure, raises: [].} =
    discard req
    let body = bodies[min(next, bodies.high)]
    inc next
    ok(HttpResponse(statusCode: 200, contentType: "application/json", body: body))
  let closeImpl: CloseProc = proc() {.closure, raises: [].} =
    discard
  newTransport(sendImpl, closeImpl).get()

proc describe(f: ItemFailure): string =
  ## What a consumer prints: the position, the id when known, the message.
  let position =
    case f.positionKind
    of ipIndex:
      "#" & $f.index
    of ipKey:
      f.key
  var id = "-"
  for known in f.id:
    id = $known
  position & " " & id & " " & f.message

testCase aConsumerPrintsAnItemFailure:
  let client = connect(
      "https://jmap.example.com/jmap", "u", "p", replaying(@[sessionJson, emailGetJson])
    )
    .get()
  let account = parseAccountId("A1").get()
  let ids = @[parseId("em-1").get(), parseId("em-2").get(), parseId("em-3").get()]
  let resp = client.getEmails(account, Opt.some(direct(ids))).get()
  doAssert resp.list.len == 2
  doAssert resp.failures.len == 1
  doAssert describe(resp.failures[0]) ==
    "#1 - /list/1/id: Id: length must be 1-255 octets", describe(resp.failures[0])
