# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## What the email readers forgive and refuse, carried over from the tree
## decoders: the body-part cap, which members a part reads by its kind
## wherever its ``type`` stands, the implicit charset, the headers asked for
## by name, the sort criterion, and the paths and kinds of their violations.

import std/strutils

import results

import jmap_client/internal/mail/body
import jmap_client/internal/mail/email
import jmap_client/internal/mail/headers
import jmap_client/internal/mail/keyword
import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/framework
import jmap_client/internal/types/primitives

import ../../mdecode
import ../../mtestblock

const leaf = """{"type":"text/plain","partId":"1","blobId":"b1","size":1}"""

func nestedParts(count: int): string =
  ## ``count`` parts, each the only child of the one around it, the
  ## innermost a leaf.
  repeat("""{"type":"multipart/mixed","subParts":[""", count - 1) & leaf &
    repeat("]}", count - 1)

func depthOf(part: EmailBodyPart): int =
  ## Parts from ``part`` down to its deepest leaf, ``part`` included.
  case part.isMultipart
  of true:
    if part.subParts.len == 0:
      1
    else:
      1 + depthOf(part.subParts[0])
  of false:
    1

testCase bodyPartCapStaysAt128:
  # 128 nested parts are 255 JSON levels: under ``maxDepth`` 300 with room
  # for the email, the list and an envelope around them.
  let limits = defaultLimits()
  doAssert limits.maxDepth == 300
  doAssert MaxBodyPartDepth == 128
  let deepest = EmailBodyPart.fromWireText(nestedParts(128), limits).get()
  doAssert depthOf(deepest) == 128
  let inEmails = "[{\"bodyStructure\":" & nestedParts(128) & "}]"
  let emails = seq[Email].fromWireText(inEmails, limits).get()
  doAssert depthOf(emails[0].bodyStructure.get()) == 128
  let refused = EmailBodyPart.fromWireText(nestedParts(129), limits).error()
  doAssert refused.violation.kind == svkFieldParserFailed
  doAssert refused.violation.inner.typeName == "EmailBodyPart"
  doAssert $refused.violation.path == repeat("/subParts/0", 128)

testCase bodyPartCapRefusalNamesTheCap:
  # The cap is a constructor refusal, not a violation kind of its own, so
  # the refusal's value is what tells a reader which bound was passed.
  let refused = EmailBodyPart.fromWireText(nestedParts(129)).error()
  doAssert refused.violation.kind == svkFieldParserFailed
  doAssert refused.violation.inner.value.len > 0
  doAssert refused.violation.inner.value == $MaxBodyPartDepth

testCase partKindDecidedByTypeWherever:
  # The scanner finds the part's ``type`` before the part is walked, so the
  # members of its kind read wherever ``type`` stands among them.
  let late = EmailBodyPart
    .fromWireText("""{"subParts":[""" & leaf & """],"type":"multipart/mixed"}""")
    .get()
  doAssert late.isMultipart and late.subParts.len == 1
  let lateLeaf = EmailBodyPart
    .fromWireText("""{"partId":"1","blobId":"b1","size":1,"type":"text/plain"}""")
    .get()
  doAssert not lateLeaf.isMultipart
  # A repeated ``type`` keeps the last, for the kind as for the value.
  let repeated = EmailBodyPart
    .fromWireText(
      """{"type":"text/plain","subParts":[""" & leaf & """],"type":"multipart/mixed"}"""
    )
    .get()
  doAssert repeated.isMultipart and repeated.subParts.len == 1
  doAssert repeated.contentType == "multipart/mixed"
  # Escapes are decoded and letters compared without case.
  let escaped = EmailBodyPart
    .fromWireText("""{"type":"MULTIPART\/Mixed","subParts":[""" & leaf & "]}")
    .get()
  doAssert escaped.isMultipart and escaped.contentType == "MULTIPART/Mixed"

testCase otherKindMembersSkipped:
  # A leaf never reads ``subParts``, and a container never reads ``partId``,
  # ``blobId`` or a ``size`` that is not an integer, as the tree decoder
  # never did.
  let leafWithJunk = EmailBodyPart
    .fromWireText(
      """{"type":"text/plain","partId":"1","blobId":"b1","size":1,"subParts":[42]}"""
    )
    .get()
  doAssert not leafWithJunk.isMultipart
  let containerWithJunk = EmailBodyPart
    .fromWireText("""{"type":"multipart/mixed","partId":"","blobId":42,"size":"x"}""")
    .get()
  doAssert containerWithJunk.isMultipart
  doAssert containerWithJunk.size == parseUnsignedInt(0).get()
  let wide = EmailBodyPart
    .fromWireText("""{"type":"multipart/mixed","size":99999999999999999999}""")
    .get()
  doAssert wide.size == parseUnsignedInt(0).get()

testCase partViolations:
  let negative =
    EmailBodyPart.fromWireText("""{"type":"multipart/mixed","size":-1}""").error()
  doAssert negative.violation.kind == svkFieldParserFailed
  doAssert $negative.violation.path == "/size"
  let noSize = EmailBodyPart
    .fromWireText("""{"type":"text/plain","partId":"1","blobId":"b"}""")
    .error()
  doAssert noSize.violation.kind == svkMissingField
  doAssert noSize.violation.missingFieldName == "size"
  let fraction = EmailBodyPart
    .fromWireText("""{"type":"text/plain","partId":"1","blobId":"b","size":1.5}""")
    .error()
  doAssert fraction.violation.kind == svkWrongKind
  doAssert $fraction.violation.path == "/size"
  let noType = EmailBodyPart.fromWireText("""{"partId":"1","blobId":"b","size":1}""")
  doAssert noType.error().violation.missingFieldName == "type"
  let badChild = EmailBodyPart
    .fromWireText("""{"type":"multipart/mixed","subParts":[null]}""")
    .error()
  doAssert badChild.violation.kind == svkWrongKind
  doAssert $badChild.violation.path == "/subParts/0"
  let badDisposition = EmailBodyPart
    .fromWireText("""{"type":"multipart/mixed","disposition":""}""")
    .error()
  doAssert badDisposition.violation.kind == svkFieldParserFailed
  doAssert $badDisposition.violation.path == "/disposition"

testCase partOptionalsOfWrongKind:
  # Spec §5.4: each member a part may omit reads as none, or the empty list
  # of headers, when it is of the wrong kind; a ``text/*`` part whose
  # charset is of the wrong kind takes the implicit one.
  let part = EmailBodyPart
    .fromWireText(
      """{"type":"text/plain","partId":"1","blobId":"b","size":1,"headers":{},""" &
        """"name":1,"disposition":2,"cid":[],"language":"en","location":true,""" &
        """"charset":7}"""
    )
    .get()
  doAssert part.headers.len == 0
  doAssert part.name.isNone and part.disposition.isNone and part.cid.isNone
  doAssert part.language.isNone and part.location.isNone
  doAssert part.charset == Opt.some("us-ascii")
  let image = EmailBodyPart
    .fromWireText("""{"type":"image/png","partId":"1","blobId":"b","size":1}""")
    .get()
  doAssert image.charset.isNone
  let disposed = EmailBodyPart
    .fromWireText("""{"type":"multipart/mixed","disposition":"X-Custom"}""")
    .get()
  doAssert $disposed.disposition.get() == "x-custom"

testCase bodyValueFlags:
  let flagged = EmailBodyValue
    .fromWireText("""{"value":"v","isEncodingProblem":true,"isTruncated":null}""")
    .get()
  doAssert flagged.isEncodingProblem and not flagged.isTruncated
  let missing = EmailBodyValue.fromWireText("""{"isTruncated":true}""").error()
  doAssert missing.violation.missingFieldName == "value"

testCase headersAskedForByName:
  let email = Email
    .fromWireText(
      """{"header:Subject:asText":"s","header:From:asAddresses:all":null,""" &
        """"header:X-A:asText":5}"""
    )
    .get()
  let single = email.requestedHeaders.get()
  doAssert single.len == 2
  let subject = single.get(parseHeaderPropertyName("header:Subject:asText").get()).get()
  doAssert subject.textValue == Opt.some("s")
  # Task 12: a single value of the wrong kind reads as its form's none.
  let other = single.get(parseHeaderPropertyName("header:X-A:asText").get()).get()
  doAssert other.textValue.isNone
  # ``:all`` is always a list on the wire (RFC 8621 §4.1.3). ``null`` reads
  # as the empty list, as the tree decoder read it; another kind is refused,
  # since only the map is optional and an entry's list is not.
  let all = email.requestedHeadersAll.get()
  doAssert all.len == 1
  for values in all.values:
    doAssert values.len == 0
  let notList = Email.fromWireText("""{"header:To:asAddresses:all":"x"}""").error()
  doAssert notList.violation.kind == svkWrongKind
  doAssert $notList.violation.path == "/header:To:asAddresses:all"
  # Not asked for is none, apart from asked for and empty.
  doAssert Email.fromWireText("{}").get().requestedHeaders.isNone
  # The same header named twice, in any case, is one entry: the last.
  let twice = Email
    .fromWireText("""{"header:Subject:asText":"a","header:subject:asText":"b"}""")
    .get()
  let kept = twice.requestedHeaders.get()
  doAssert kept.len == 1
  for value in kept.values:
    doAssert value.textValue == Opt.some("b")
  # An element of an ``:all`` list of the right kind but wrong inside is
  # refused at its index.
  let bad = Email.fromWireText("""{"header:From:asAddresses:all":[[42]]}""").error()
  doAssert $bad.violation.path == "/header:From:asAddresses:all/0/0"

testCase badHeaderNameRefused:
  let v = Email.fromWireText("""{"header:From:asUnknown":"x"}""").error().violation
  doAssert v.kind == svkFieldParserFailed
  doAssert v.inner.typeName == "HeaderPropertyKey"
  doAssert $v.path == "/header:From:asUnknown"
  # A member that only resembles one is skipped like any unknown member.
  doAssert Email.fromWireText("""{"Header:x":1}""").get().requestedHeaders.isNone

testCase manyHeadersByName:
  # More than the first room of four: the list grows, charged as it goes.
  var members: seq[string] = @[]
  for i in 0 ..< 100:
    members.add "\"header:X-" & $i & ":asText\":\"v" & $i & "\""
  let email = Email.fromWireText("{" & members.join(",") & "}").get()
  doAssert email.requestedHeaders.get().len == 100

testCase parsedEmailIgnoresStoredMetadata:
  # Only ``threadId`` of the metadata is read; the rest are skipped unread.
  let pe = ParsedEmail.fromWireText("""{"id":"","size":"x","threadId":"t1"}""").get()
  doAssert pe.threadId.isSome

testCase createdEmailRequiresEveryMember:
  let item = EmailCreatedItem
    .fromWireText("""{"id":"e1","blobId":"b1","threadId":"t1","size":3}""")
    .get()
  doAssert item.size == parseUnsignedInt(3).get()
  let missing = EmailCreatedItem
    .fromWireText("""{"id":"e1","blobId":"b1","threadId":"t1"}""")
    .error()
  doAssert missing.violation.missingFieldName == "size"
  let fraction = EmailCreatedItem
    .fromWireText("""{"id":"e1","blobId":"b1","threadId":"t1","size":1.5}""")
    .error()
  doAssert fraction.violation.kind == svkWrongKind
  doAssert $fraction.violation.path == "/size"

testCase emailComparatorQuirks:
  let plain = EmailComparator
    .fromWireText(
      """{"property":"size","keyword":42,"isAscending":"yes","collation":""}"""
    )
    .get()
  doAssert plain.kind == eckPlain and plain.direction == sdServerDefault
  doAssert plain.collation.isNone
  let kw = EmailComparator
    .fromWireText("""{"property":"hasKeyword","keyword":"$Seen","isAscending":false}""")
    .get()
  doAssert kw.kind == eckKeyword and kw.keyword == kwSeen
  doAssert kw.direction == sdDescending
  let wrongKind =
    EmailComparator.fromWireText("""{"property":"hasKeyword","keyword":42}""").error()
  doAssert wrongKind.violation.kind == svkWrongKind
  doAssert $wrongKind.violation.path == "/keyword"
  let missing = EmailComparator.fromWireText("""{"property":"hasKeyword"}""").error()
  doAssert missing.violation.missingFieldName == "keyword"
  let unknown = EmailComparator.fromWireText("""{"property":"sizes"}""").error()
  doAssert unknown.violation.kind == svkEnumNotRecognised
  doAssert $unknown.violation.path == "/property"
  let badCollation = EmailComparator
    .fromWireText("""{"property":"size","collation":"a\u0001"}""")
    .error()
  doAssert $badCollation.violation.path == "/collation"
