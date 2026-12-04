# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## Malformed input leaves nothing behind. Nim 2.2.14 leaks a raising
## call's result when it is built in place (Nim #26094, #25919), so a
## reader that returned through ``result`` and then refused its input
## would strand what it had built. Every prefix of a body, and the body
## with each octet replaced by each of a set of hostile values, is decoded,
## and after every decode the counting allocator must be back where it was.
## A Defect would end the process, which testament reports as a failure.

import results

import jmap_client/internal/mail/decode_mail
import jmap_client/internal/mail/email
import jmap_client/internal/mail/mailbox
import jmap_client/internal/protocol/methods
import jmap_client/internal/types/session

import ./mbounded
import ../mtestblock

type Decoder = proc(body: string): bool {.nimcall, raises: [].}
  ## Decodes ``body`` as one kind of value; true when it decoded.

const
  hostile = ['"', '\\', '{', '}', '[', ']', ',', ':', '/', '\x00', '\x80', '\xFF']
    ## What each octet is replaced by: every structural character of the
    ## grammar, the comment opener, a NUL, a lone continuation octet and an
    ## octet that never occurs in UTF-8.

  sessionBody =
    """{"capabilities":{"urn:ietf:params:jmap:core":{"maxSizeUpload":50000000,""" &
    """"maxConcurrentUpload":4,"maxSizeRequest":10000000,"maxConcurrentRequests":4,""" &
    """"maxCallsInRequest":16,"maxObjectsInGet":500,"maxObjectsInSet":500,""" &
    """"collationAlgorithms":["i;ascii-casemap","i;unicode-casemap"]},""" &
    """"urn:ietf:params:jmap:mail":{},"https://vendor.example/ext":{"n":[1,2]}},""" &
    """"accounts":{"a1":{"name":"alice@example.com","isPersonal":true,""" &
    """"isReadOnly":false,"accountCapabilities":{"urn:ietf:params:jmap:mail":""" &
    """{"maxMailboxesPerEmail":null,"maxMailboxDepth":10,"maxSizeMailboxName":255,""" &
    """"maxSizeAttachmentsPerEmail":50000000,"emailQuerySortOptions":["receivedAt"],""" &
    """"mayCreateTopLevelMailbox":true}}}},"primaryAccounts":""" &
    """{"urn:ietf:params:jmap:mail":"a1"},"username":"alice@example.com",""" &
    """"apiUrl":"https://jmap.example/api/",""" &
    """"downloadUrl":"https://jmap.example/d/{accountId}/{blobId}/{name}?t={type}",""" &
    """"uploadUrl":"https://jmap.example/u/{accountId}/",""" &
    """"eventSourceUrl":"https://jmap.example/e?t={types}&c={closeafter}&p={ping}",""" &
    """"state":"s1"}"""

  emailGetBody =
    """{"accountId":"a1","state":"42","list":[{"id":"M1","blobId":"B1",""" &
    """"threadId":"T1","mailboxIds":{"mb1":true},"keywords":{"$seen":true},""" &
    """"size":1024,"receivedAt":"2026-11-01T08:00:00Z","messageId":["m1@example"],""" &
    """"from":[{"name":"José","email":"jose@example.com"}],""" &
    """"to":[{"name":null,"email":"bob@example.org"}],"subject":"Lunch?",""" &
    """"sentAt":"2026-11-01T08:01:00+01:00","header:List-Id:asText":"L <l.example>",""" &
    """"bodyStructure":{"partId":"1","blobId":"P1","size":10,"headers":[],""" &
    """"type":"text/plain","charset":"utf-8"},"bodyValues":{"1":{"value":"Hi \"you\"",""" &
    """"isEncodingProblem":false,"isTruncated":false}},"textBody":[{"partId":"1",""" &
    """"blobId":"P1","size":10,"type":"text/plain"}],"htmlBody":[],"attachments":[],""" &
    """"hasAttachment":false,"preview":"Hi"},{"id":"M2","blobId":"B2","threadId":"T1",""" &
    """"mailboxIds":{"mb1":true,"mb2":true},"keywords":{},"size":2048,""" &
    """"receivedAt":"2026-11-02T09:00:00Z","inReplyTo":["m1@example"],""" &
    """"cc":[{"name":"Ifeoma","email":"ifeoma@example.net"}],"subject":"Re: Lunch?",""" &
    """"headers":[{"name":"X-Tag","value":" a"}],"preview":"Yes"}],""" &
    """"notFound":["M9"]}"""

  mailboxSetBody =
    """{"accountId":"a1","oldState":"1","newState":"2","created":{"k1":{"id":"mb7",""" &
    """"totalEmails":0,"unreadEmails":0,"totalThreads":0,"unreadThreads":0,""" &
    """"myRights":{"mayReadItems":true,"mayAddItems":true,"mayRemoveItems":true,""" &
    """"maySetSeen":true,"maySetKeywords":true,"mayCreateChild":true,""" &
    """"mayRename":true,"mayDelete":true,"maySubmit":true},"isSubscribed":false}},""" &
    """"notCreated":{"k2":{"type":"invalidProperties","properties":["name"],""" &
    """"description":"empty name"},"k3":{"type":"overQuota"}},""" &
    """"updated":{"mb2":null,"mb3":{"sortOrder":5}},"destroyed":["mb4"],""" &
    """"notUpdated":{"mb5":{"type":"notFound"}},""" &
    """"notDestroyed":{"mb6":{"type":"mailboxHasEmail"}}}"""

proc decodesSession(body: string): bool =
  ## The session (RFC 8620 §2).
  decodeBody[Session](body, defaultLimits()).isOk

proc decodesEmailGet(body: string): bool =
  ## An Email/get result (RFC 8621 §4.2).
  decodeMethod(GetResponse[Email], body, Span(a: 0, b: body.len), defaultLimits()).isOk

proc decodesMailboxSet(body: string): bool =
  ## A Mailbox/set result (RFC 8621 §2.5).
  decodeMethod(
    SetResponse[MailboxCreatedItem, PartialMailbox],
    body,
    Span(a: 0, b: body.len),
    defaultLimits(),
  ).isOk

type Tally = object ## What one body's sweep decoded and refused.
  decoded*: int
  refused*: int

proc tryOne(decode: Decoder, input: string, what: string, tally: var Tally) =
  ## One decode; the allocator must be back at its mark afterwards. The
  ## input exists before the mark, so only the decode is counted.
  let before = shimLive()
  let decoded = decode(input)
  let left = shimLive() - before
  doAssert left == 0, what & " left " & $left & " octets live"
  if decoded:
    inc tally.decoded
  else:
    inc tally.refused

proc sweep(name: string, decode: Decoder, body: string) =
  ## Every prefix of ``body``, then ``body`` with each octet replaced in
  ## turn by each hostile value.
  doAssert body.len < 2048, name & " is " & $body.len & " octets"
  # The whole body decodes, which also settles anything the runtime keeps
  # from its first use.
  doAssert decode(body), name & " does not decode whole"
  var tally = Tally()
  for n in 0 ..< body.len:
    tryOne(decode, body[0 ..< n], name & " prefix " & $n, tally)
  for i in 0 ..< body.len:
    for c in hostile:
      var mutated = body
      mutated[i] = c
      tryOne(decode, mutated, name & " octet " & $i & " as " & $ord(c), tally)
  echo "ROW ",
    name, " octets=", body.len, " decoded=", tally.decoded, " refused=", tally.refused
  doAssert tally.refused >= body.len, name & " refused too little to prove anything"

testCase sessionLeavesNothing:
  sweep("session", decodesSession, sessionBody)

testCase emailGetLeavesNothing:
  sweep("Email/get", decodesEmailGet, emailGetBody)

testCase mailboxSetLeavesNothing:
  sweep("Mailbox/set", decodesMailboxSet, mailboxSetBody)
