# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The entity readers stay inside the budget on what real servers send: a
## smart constructor that allocates something its reader did not charge
## shows here as requested memory beyond the peak charge. A copy that lives
## only for one constructor call hides among a list's own memory, so the
## emails' constructors are also tried on one large value each.

import std/json
import std/strutils

import jmap_client/internal/mail/body
import jmap_client/internal/mail/decode_mail
import jmap_client/internal/mail/email
import jmap_client/internal/types/session

import ./mbounded
import ../mbulk
import ../mtestblock

testCase capturedSessions:
  const fixtures = [
    staticRead("../testdata/captured/session-stalwart.json"),
    staticRead("../testdata/captured/session-james.json"),
    staticRead("../testdata/captured/session-cyrus.json"),
    staticRead("../testdata/captured/bob-session-stalwart.json"),
    staticRead("../testdata/captured/bob-session-james.json"),
    staticRead("../testdata/captured/bob-session-cyrus.json"),
  ]
  for text in fixtures:
    assertBounded(Session, text, defaultLimits())

func manyVariables(count: int): string =
  ## A session whose download template names ``count`` variables beside the
  ## four RFC 8620 §2 requires: what the template's parse allocates is then
  ## most of what the session holds, so an uncharged allocation shows.
  var extra = ""
  for i in 0 ..< count:
    extra.add "{v" & $i & "}"
  const fixture = staticRead("../testdata/captured/session-james.json")
  const marker = "{name}"
  let at = fixture.find(marker)
  doAssert at >= 0
  fixture[0 ..< at + marker.len] & extra & fixture[at + marker.len .. ^1]

testCase templateHeavySession:
  assertBounded(Session, manyVariables(5_000), defaultLimits())

testCase realisticEmails:
  assertBounded(seq[Email], realisticEmailsJson(2_000), defaultLimits())

const capturedEmails = [
  staticRead("../testdata/captured/email-get-body-properties-all-stalwart.json"),
  staticRead("../testdata/captured/email-get-body-properties-all-cyrus.json"),
  staticRead("../testdata/captured/email-get-header-forms-extended-stalwart.json"),
  staticRead("../testdata/captured/email-get-header-forms-extended-james.json"),
  staticRead("../testdata/captured/email-get-header-forms-extended-cyrus.json"),
  staticRead("../testdata/captured/email-multipart-alternative-stalwart.json"),
  staticRead("../testdata/captured/email-multipart-alternative-james.json"),
  staticRead("../testdata/captured/email-multipart-alternative-cyrus.json"),
]

proc emailLists(fixture: string): seq[string] =
  ## The ``list`` of each Email/get response in a captured fixture.
  result = @[]
  let node = parseJson(fixture)
  for inv in node{"methodResponses"}.getElems():
    if inv[0].getStr() == "Email/get":
      result.add $inv[1]["list"]

testCase capturedEmailLists:
  var rows = 0
  for fixture in capturedEmails:
    for list in emailLists(fixture):
      assertBounded(seq[Email], list, defaultLimits())
      inc rows
  doAssert rows >= capturedEmails.len, $rows & " captured lists"

testCase oneLargeEmailValue:
  # Each constructor an email reader calls, given one large value.
  let big = 'A'.repeat(200_000)
  assertBounded(PartId, "\"" & big & "\"", defaultLimits())
  assertBounded(ContentDisposition, "\"X-" & big & "\"", defaultLimits())
  assertBounded(Email, """{"header:X-""" & big & """:asText":"v"}""", defaultLimits())
  assertBounded(
    Email,
    """{"bodyValues":{"""" & big & """":{"value":"""" & big & """"}}}""",
    defaultLimits(),
  )
  assertBounded(
    EmailComparator,
    """{"property":"hasKeyword","keyword":"$""" & 'K'.repeat(200) &
      """","collation":"x-""" & big & "\"}",
    defaultLimits(),
  )
