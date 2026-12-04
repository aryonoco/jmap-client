# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The session readers: raw capability data is the server's own octets,
## every captured session decodes under the default limits, and the quirks
## the tree decoder forgave are forgiven still.

{.push raises: [].}

import std/strutils

import jmap_client
import jmap_client/internal/types/session as types_session

import ../mdecode
import ../mtestblock
import ../mtransport

const
  coreData =
    """{"maxSizeUpload":1,"maxConcurrentUpload":1,"maxSizeRequest":1,""" &
    """"maxConcurrentRequests":1,"maxCallsInRequest":1,"maxObjectsInGet":1,""" &
    """"maxObjectsInSet":1,"collationAlgorithms":[]}"""
  templates =
    """"username":"u","apiUrl":"https://x/api",""" &
    """"downloadUrl":"https://x/d/{accountId}/{blobId}/{type}/{name}",""" &
    """"uploadUrl":"https://x/u/{accountId}",""" &
    """"eventSourceUrl":"https://x/e?{types}&{closeafter}&{ping}","state":"s""""

func sessionText(capabilities, accountCapabilities: string): string =
  ## A minimal session with the given extra capabilities beside core, and one
  ## account with the given account capabilities.
  """{"capabilities":{"urn:ietf:params:jmap:core":""" & coreData & capabilities &
    """},"accounts":{"a":{"name":"n","isPersonal":true,"isReadOnly":false,""" &
    """"accountCapabilities":{""" & accountCapabilities & """}}},"primaryAccounts":{},""" &
    templates & "}"

func withCore(core: string): string =
  ## A minimal session whose core capability data is ``core``.
  """{"capabilities":{"urn:ietf:params:jmap:core":""" & core &
    """},"accounts":{},"primaryAccounts":{},""" & templates & "}"

testCase vendorCapabilityKeepsItsOctets:
  let text = sessionText(""","https://vendor.example/ext":{ "limit" : 5, }""", "")
  let s = Session.fromWireText(text).get()
  let cap = s.findCapabilityByUri("https://vendor.example/ext").get()
  doAssert cap.asRawData().get().text == """{ "limit" : 5, }"""

testCase vendorAccountCapabilityKeepsItsOctets:
  let text = sessionText("", """"https://vendor.example/ext" : [ 1 , /* c */ 2 ]""")
  let s = Session.fromWireText(text).get()
  let account = s.findAccount(parseAccountId("a").get()).get()
  let entry = account.findCapabilityByUri("https://vendor.example/ext").get()
  doAssert entry.asRawData().get().text == "[ 1 , /* c */ 2 ]"

testCase vendorNullDataIsNullText:
  let text = sessionText(""","https://vendor.example/ext":null""", "")
  let s = Session.fromWireText(text).get()
  let cap = s.findCapabilityByUri("https://vendor.example/ext").get()
  doAssert cap.asRawData().get().text == "null"

testCase capturedSessionsDecodeUnderDefaultLimits:
  const fixtures = [
    staticRead("../testdata/captured/session-stalwart.json"),
    staticRead("../testdata/captured/session-james.json"),
    staticRead("../testdata/captured/session-cyrus.json"),
    staticRead("../testdata/captured/bob-session-stalwart.json"),
    staticRead("../testdata/captured/bob-session-james.json"),
    staticRead("../testdata/captured/bob-session-cyrus.json"),
  ]
  for text in fixtures:
    let decoded = decodeBody[Session](text, defaultLimits())
    doAssert decoded.isOk, $decoded.error().violation.kind
    doAssert decoded.get().value.accounts.len >= 1

proc fetchedUnder(text: string, limits: Limits): JmapResult[Session] =
  ## ``text`` as the session a canned server sends, fetched under ``limits``.
  let client = initJmapClient(
      directEndpoint("https://example.com/jmap").get(),
      bearerCredential("t").get(),
      newCannedTransport(text, "{}"),
      limits,
    )
    .get()
  client.fetchSession()

testCase loweredCapNeedsARaisedBudget:
  # The derived budget is four times the cap, and a session costs fifteen to
  # nineteen times its own octets once decoded. A caller who lowers the cap
  # near the session's size must raise ``maxMemoryBytes`` with it.
  const text = staticRead("../testdata/captured/session-stalwart.json")
  let lowered = parseLimits(maxResponseBytes = 2 * text.len).get()
  let refused = fetchedUnder(text, lowered)
  doAssert refused.isErr
  let e = refused.error()
  doAssert e.kind == jeLimit, $e.kind
  doAssert e.limit.limit == lkMemoryBytes and e.limit.configured == 8 * text.len
  let raised = parseLimits(
      maxResponseBytes = 2 * text.len, maxMemoryBytes = Opt.some(40 * text.len)
    )
    .get()
  doAssert fetchedUnder(text, raised).isOk

testCase singularConcurrencyIsAccepted:
  # RFC 8620 §2 spells the member ``maxConcurrentRequests``; a server that
  # spells it in the singular is read the same.
  let core = coreData.replace("maxConcurrentRequests\":1", "maxConcurrentRequest\":7")
  let s = Session.fromWireText(withCore(core)).get()
  doAssert s.core.maxConcurrentRequests.toInt64 == 7

testCase pluralWinsOverABadSingular:
  # When the plural is sent the singular is not read at all, wherever it
  # stands, as the tree decoder ignored it.
  let core = coreData.replace("{", """{"maxConcurrentRequest":"bad",""")
  let s = Session.fromWireText(withCore(core)).get()
  doAssert s.core.maxConcurrentRequests.toInt64 == 1

testCase neitherSpellingIsMissingThePlural:
  let core = coreData.replace("\"maxConcurrentRequests\":1,", "")
  let e = Session.fromWireText(withCore(core)).error()
  doAssert e.violation.kind == svkMissingField
  doAssert e.violation.missingFieldName == "maxConcurrentRequests"
  doAssert $e.violation.path == "/capabilities/urn:ietf:params:jmap:core"

testCase repeatedCapabilityKeepsTheLast:
  let text = sessionText(
    ""","https://v.example/a":1,"https://v.example/b":2,"https://v.example/a":3""", ""
  )
  let s = Session.fromWireText(text).get()
  doAssert s.additional.len == 2
  doAssert s.additional[0].uri == "https://v.example/a"
  doAssert s.additional[0].asRawData().get().text == "3"
  doAssert s.additional[1].asRawData().get().text == "2"

testCase repeatedAccountCapabilityKeepsTheLast:
  let text = sessionText(
    "", """"https://v.example/a":1,"https://v.example/b":2,"https://v.example/a":3"""
  )
  let s = Session.fromWireText(text).get()
  let account = s.findAccount(parseAccountId("a").get()).get()
  doAssert account.accountCapabilities.len == 2
  doAssert account.accountCapabilities[0].asRawData().get().text == "3"

testCase discardArmsDropAnything:
  # RFC 8621 §1.3: the mail, submission and vacation capabilities are empty
  # at session scope; whatever a server sends there is dropped.
  let text = sessionText(
    ""","urn:ietf:params:jmap:mail":[1],"urn:ietf:params:jmap:submission":null""" &
      ""","urn:ietf:params:jmap:vacationresponse":"x"""",
    """"urn:ietf:params:jmap:vacationresponse":5""",
  )
  let s = Session.fromWireText(text).get()
  doAssert s.additional.len == 3

testCase emptyAccountCapabilityUriIsRefused:
  let e = Session.fromWireText(sessionText("", "\"\":{}")).error()
  doAssert e.violation.kind == svkEmptyRequired
  doAssert e.violation.emptyFieldLabel == "capability URI"

testCase badTemplateIsRefusedAtItsMember:
  let text = withCore(coreData).replace("{blobId}", "{blob-id}")
  let e = Session.fromWireText(text).error()
  doAssert e.violation.kind == svkFieldParserFailed
  doAssert e.violation.inner.typeName == "UriTemplate"
  doAssert $e.violation.path == "/downloadUrl"

testCase mailWrongKindOptionalsReadAsNone:
  # Spec §5.4: an optional member of the wrong kind reads as none, and a
  # member held with a default reads as that default.
  let mail =
    """"urn:ietf:params:jmap:mail":{"maxMailboxesPerEmail":"x",""" &
    """"maxMailboxDepth":1.5,"maxSizeMailboxName":[],""" &
    """"maxSizeAttachmentsPerEmail":1,"emailQuerySortOptions":{},""" &
    """"mayCreateTopLevelMailbox":true}"""
  let s = Session.fromWireText(sessionText("", mail)).get()
  let m = s.findAccount(parseAccountId("a").get()).get().mailCapability().get()
  doAssert m.maxMailboxesPerEmail.isNone
  doAssert m.maxMailboxDepth.isNone
  doAssert m.maxSizeMailboxName.isNone
  doAssert m.emailQuerySortOptions.len == 0

testCase submissionKeywordIsCheckedAtItsKey:
  let sub =
    """"urn:ietf:params:jmap:submission":{"maxDelayedSend":0,""" &
    """"submissionExtensions":{"-bad":[]}}"""
  let e = Session.fromWireText(sessionText("", sub)).error()
  doAssert e.violation.kind == svkFieldParserFailed
  doAssert e.violation.inner.typeName == "RFC5321Keyword"
  doAssert $e.violation.path ==
    "/accounts/a/accountCapabilities/urn:ietf:params:jmap:submission/submissionExtensions/-bad"
