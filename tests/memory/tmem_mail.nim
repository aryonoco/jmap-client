# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The mail readers of mailboxes, threads, identities, vacation responses,
## addresses, headers, keywords and snippets stay inside the budget, on what
## real servers send and on input where what a constructor copies is most of
## what the value holds: an uncharged copy shows as requested memory beyond
## the peak charge.

import std/json
import std/strutils

import jmap_client/internal/mail/addresses
import jmap_client/internal/mail/decode_mail
import jmap_client/internal/mail/headers
import jmap_client/internal/mail/identity
import jmap_client/internal/mail/keyword
import jmap_client/internal/mail/mailbox
import jmap_client/internal/mail/snippet
import jmap_client/internal/mail/thread as mail_thread
import jmap_client/internal/mail/vacation

import ./mbounded
import ../mtestblock

type AllForms = object
  ## Every parsed header form, each the value of a member named by its form.
  values*: seq[HeaderValue]

proc readValue(
    r: var JmapReader, v: var AllForms
) {.raises: [IOError, JmapReadError].} =
  ## The members in turn, each read in the form its name gives.
  var held: seq[HeaderValue] = @[]
  r.forMembers(wireKey):
    let form = parseHeaderForm(wireKey).valueOr:
      r.failInner(error)
    var value = HeaderValue(form: hfRaw, rawValue: Opt.none(string))
    r.withMember($form):
      r.readHeaderValue(form, value)
    held.add move(value)
  v = AllForms(values: move(held))

proc listOf(fixture, methodName: string): seq[string] =
  ## The ``list`` of each ``methodName`` response in a captured fixture; none
  ## where the server refused the request as a whole.
  result = @[]
  let node = parseJson(fixture)
  for inv in node{"methodResponses"}.getElems():
    if inv[0].getStr() == methodName:
      result.add $inv[1]["list"]

func repeated(
    count: int, item: proc(i: int): string {.noSideEffect, raises: [].}
): string =
  ## A JSON array of ``count`` items.
  result = "["
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add item(i)
  result.add ']'

func flagged(
    count: int, item: proc(i: int): string {.noSideEffect, raises: [].}
): string =
  ## A JSON object of ``count`` members, each ``true``.
  result = "{"
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add "\"" & item(i) & "\":true"
  result.add '}'

const rights =
  """{"mayReadItems":true,"mayAddItems":true,"mayRemoveItems":true,""" &
  """"maySetSeen":true,"maySetKeywords":true,"mayCreateChild":true,""" &
  """"mayRename":true,"mayDelete":true,"maySubmit":true}"""

func aMailbox(i: int): string =
  ## A mailbox whose vendor role the constructor lower-cases and keeps.
  """{"id":"m""" & $i & """","name":"Box """ & $i & """","parentId":null,""" &
    """"role":"X-VENDOR-ROLE-""" & 'Q'.repeat(i mod 40) & """","sortOrder":1,""" &
    """"totalEmails":2,"unreadEmails":0,"totalThreads":2,"unreadThreads":0,""" &
    """"myRights":""" & rights & ""","isSubscribed":true}"""

func anAddress(i: int): string =
  ## An address with a name, both copied by the constructor.
  """{"name":"Person """ & $i & """","email":"p""" & $i & """@example.com"}"""

func aHeader(i: int): string =
  ## A raw header field, both strings copied by the constructor.
  """{"name":"X-H""" & $i & """","value":" v""" & 'v'.repeat(i mod 60) & "\"}"

func anIdentity(i: int): string =
  ## An identity with every member and two addresses.
  """{"id":"i""" & $i & """","name":"N""" & $i & """","email":"i""" & $i &
    """@example.com","replyTo":[""" & anAddress(i) & """],"bcc":[""" & anAddress(i + 1) &
    """],"textSignature":"t","htmlSignature":"<p>h</p>","mayDelete":true}"""

func aSnippet(i: int): string =
  ## A snippet with both highlights.
  """{"emailId":"e""" & $i & """","subject":"<mark>s</mark>","preview":"p""" & $i & "\"}"

func aKeyword(i: int): string =
  ## A keyword the constructor lower-cases.
  "$KW-" & $i

func anId(i: int): string =
  ## A mailbox id.
  "mbx-" & $i

func anEmailId(i: int): string =
  ## An email id in a thread.
  "\"email-" & $i & "\""

testCase capturedMailRecords:
  const
    mailboxes = [
      staticRead("../testdata/captured/mailbox-get-all-stalwart.json"),
      staticRead("../testdata/captured/mailbox-get-all-james.json"),
      staticRead("../testdata/captured/mailbox-get-all-cyrus.json"),
    ]
    threads = [
      staticRead("../testdata/captured/thread-get-stalwart.json"),
      staticRead("../testdata/captured/thread-get-james.json"),
      staticRead("../testdata/captured/thread-get-cyrus.json"),
    ]
    vacations = [
      staticRead("../testdata/captured/vacation-get-singleton-stalwart.json"),
      staticRead("../testdata/captured/vacation-get-singleton-james.json"),
      staticRead("../testdata/captured/vacation-get-singleton-cyrus.json"),
    ]
    snippets = [
      staticRead("../testdata/captured/email-query-with-snippets-stalwart.json"),
      staticRead("../testdata/captured/email-query-with-snippets-james.json"),
      staticRead("../testdata/captured/email-query-with-snippets-cyrus.json"),
    ]
  var rows = 0
  for text in mailboxes:
    for list in listOf(text, "Mailbox/get"):
      assertBounded(seq[Mailbox], list, defaultLimits())
      inc rows
  for text in threads:
    for list in listOf(text, "Thread/get"):
      assertBounded(seq[mail_thread.Thread], list, defaultLimits())
      inc rows
  for text in vacations:
    for list in listOf(text, "VacationResponse/get"):
      assertBounded(seq[VacationResponse], list, defaultLimits())
      inc rows
  for text in snippets:
    for list in listOf(text, "SearchSnippet/get"):
      assertBounded(seq[SearchSnippet], list, defaultLimits())
      inc rows
  doAssert rows >= 10, $rows & " captured lists"

testCase constructorHeavyRecords:
  assertBounded(seq[Mailbox], repeated(2_000, aMailbox), defaultLimits())
  assertBounded(seq[EmailAddress], repeated(5_000, anAddress), defaultLimits())
  assertBounded(seq[EmailHeader], repeated(5_000, aHeader), defaultLimits())
  assertBounded(seq[Identity], repeated(2_000, anIdentity), defaultLimits())
  assertBounded(seq[SearchSnippet], repeated(5_000, aSnippet), defaultLimits())
  assertBounded(KeywordSet, flagged(5_000, aKeyword), defaultLimits())
  assertBounded(MailboxIdSet, flagged(5_000, anId), defaultLimits())
  assertBounded(
    mail_thread.Thread,
    """{"id":"t1","emailIds":""" & repeated(5_000, anEmailId) & "}",
    defaultLimits(),
  )

testCase everyHeaderForm:
  let forms =
    """{"asRaw":" raw","asText":"text","asAddresses":""" & repeated(2_000, anAddress) &
    ""","asGroupedAddresses":[{"name":"G","addresses":""" & repeated(2_000, anAddress) &
    """}],"asMessageIds":["<a@b>","<c@d>"],"asDate":"2026-05-01T12:00:00Z",""" &
    """"asURLs":["mailto:list@example.com"]}"""
  assertBounded(AllForms, forms, defaultLimits())

testCase oneLargeValue:
  # One value whose strings are most of the input: the copy a constructor
  # makes is then most of the peak, so leaving it uncharged shows here,
  # where a list of small values hides it among the list's own memory.
  let big = 'A'.repeat(200_000)
  assertBounded(
    EmailAddress,
    """{"name":"""" & big & """","email":"""" & big & "\"}",
    defaultLimits(),
  )
  assertBounded(
    EmailHeader, """{"name":"X-Big","value":"""" & big & "\"}", defaultLimits()
  )
  assertBounded(MailboxRole, "\"" & big & "\"", defaultLimits())
  assertBounded(Keyword, "\"$" & 'K'.repeat(200) & "\"", defaultLimits())
