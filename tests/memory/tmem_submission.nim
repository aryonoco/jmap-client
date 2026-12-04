# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The submission readers stay inside the budget, on what real servers send
## and on input where what a constructor allocates is most of what the value
## holds: the parameters' map and its check for repeats, the copies of an
## extension, the SMTP reply's parse, the recipient list's copy.

import std/json
import std/strutils

import jmap_client/internal/mail/decode_mail
import jmap_client/internal/mail/email_submission
import jmap_client/internal/mail/submission_envelope
import jmap_client/internal/mail/submission_status
import jmap_client/internal/types/wire_containers

import ./mbounded
import ../mtestblock

proc listOf(fixture, methodName: string): seq[string] =
  ## The ``list`` of each ``methodName`` response in a captured fixture that
  ## holds one or more records: an empty one charges nothing to measure.
  result = @[]
  let node = parseJson(fixture)
  for inv in node{"methodResponses"}.getElems():
    if inv[0].getStr() == methodName and inv[1]{"list"}.len > 0:
      result.add $inv[1]["list"]

func joined(
    count: int,
    open, close: char,
    item: proc(i: int): string {.noSideEffect, raises: [].},
): string =
  ## ``count`` items between ``open`` and ``close``, comma-separated.
  result = $open
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add item(i)
  result.add close

func anAddress(i: int): string =
  ## A recipient with parameters that keep strings.
  """{"email":"rcpt""" & $i & """@example.com","parameters":{"ORCPT":"rfc822;o""" & $i &
    """@example.com","ENVID":"env-""" & $i & """","NOTIFY":"SUCCESS,DELAY"}}"""

func aStatus(i: int): string =
  ## One recipient's delivery status, its reply on two lines.
  "\"rcpt" & $i & "@example.com\":" &
    """{"smtpReply":"250-2.1.5 queued\r\n250 2.1.5 as """ & $i &
    """","delivered":"queued","displayed":"unknown"}"""

func aSubmission(i: int): string =
  ## A full submission with an envelope of three recipients and their
  ## statuses.
  let rcpts = joined(3, '[', ']', anAddress)
  let statuses = joined(3, '{', '}', aStatus)
  """{"id":"es""" & $i & """","identityId":"i1","emailId":"e""" & $i &
    """","threadId":"t""" & $i &
    """","envelope":{"mailFrom":{"email":"me@example.com",""" &
    """"parameters":{"BODY":"8BITMIME","SIZE":"1024","HOLDUNTIL":""" &
    """"2026-01-15T09:00:00Z","X-VENDOR":"v""" & $i & """"}},"rcptTo":""" & rcpts &
    """},"sendAt":"2026-01-15T09:00:00Z","undoStatus":"final","deliveryStatus":""" &
    statuses & ""","dsnBlobIds":["d""" & $i & """"],"mdnBlobIds":[]}"""

func anExtension(i: int): string =
  ## An extension parameter with a value.
  "\"X-EXT-" & $i & "\":\"value-" & $i & "\""

func aWideParam(i: int): string =
  ## An extension parameter whose value is most of it.
  "\"X-WIDE-" & $i & "\":\"" & 'v'.repeat(10_000) & "\""

func aRepeat(i: int): string =
  ## One of 50 names, sent again and again with a wide value: most of what
  ## is read is replaced by a later value of the same name.
  let name =
    if i mod 2 == 0:
      "ENVID"
    else:
      "X-R-" & $(i mod 49)
  "\"" & name & "\":\"" & 'r'.repeat(2_000) & "\""

func aBlobId(i: int): string =
  ## A blob id.
  "\"blob-" & $i & "\""

func manyBlobs(status: string): string =
  ## A full submission of ``status`` whose two blob lists hold most of it.
  let blobs = joined(10_000, '[', ']', aBlobId)
  """{"id":"es1","identityId":"i1","emailId":"e1","threadId":"t1",""" &
    """"sendAt":"2026-01-15T09:00:00Z","undoStatus":"""" & status & """","dsnBlobIds":""" &
    blobs & ""","mdnBlobIds":""" & blobs & "}"

proc createdOf(fixture: string): seq[string] =
  ## The ``created`` map of each EmailSubmission/set response in a captured
  ## fixture that holds one or more entries.
  result = @[]
  let node = parseJson(fixture)
  for inv in node{"methodResponses"}.getElems():
    if inv[0].getStr() == "EmailSubmission/set" and inv[1]{"created"}.len > 0:
      result.add $inv[1]["created"]

testCase capturedSubmissions:
  const lists = [
    staticRead(
      "../testdata/captured/email-submission-get-delivery-status-stalwart.json"
    ),
    staticRead(
      "../testdata/captured/email-submission-multi-recipient-delivery-stalwart.json"
    ),
  ]
  const sets = [
    staticRead("../testdata/captured/email-submission-set-baseline-stalwart.json"),
    staticRead("../testdata/captured/email-submission-set-baseline-james.json"),
    staticRead("../testdata/captured/email-submission-set-baseline-cyrus.json"),
    staticRead("../testdata/captured/email-submission-on-success-update-james.json"),
  ]
  var rows = 0
  for text in lists:
    for list in listOf(text, "EmailSubmission/get"):
      assertBounded(seq[AnyEmailSubmission], list, defaultLimits())
      assertBounded(seq[PartialEmailSubmission], list, defaultLimits())
      inc rows
  for text in sets:
    for created in createdOf(text):
      assertBounded(
        WireMap[string, EmailSubmissionCreatedItem], created, defaultLimits()
      )
      inc rows
  doAssert rows >= 6, $rows & " captured lists and maps"

testCase constructorHeavySubmissions:
  assertBounded(
    seq[AnyEmailSubmission], joined(500, '[', ']', aSubmission), defaultLimits()
  )
  assertBounded(NonEmptyRcptList, joined(5_000, '[', ']', anAddress), defaultLimits())
  assertBounded(DeliveryStatusMap, joined(5_000, '{', '}', aStatus), defaultLimits())
  assertBounded(SubmissionParams, joined(5_000, '{', '}', anExtension), defaultLimits())
  assertBounded(SubmissionParams, joined(1_000, '{', '}', aRepeat), defaultLimits())

testCase oneLargeSubmissionHeldWhole:
  # A submission is built as the arm its status names, and a reverse path
  # as the arm its address names; neither may copy what was read.
  for status in ["pending", "final", "canceled"]:
    assertBounded(AnyEmailSubmission, manyBlobs(status), defaultLimits())
  # Few parameters with wide values: the check for repeats charges per
  # parameter, so here the map read, not that check, is the peak.
  let params = joined(100, '{', '}', aWideParam)
  assertBounded(
    ReversePath,
    """{"email":"me@example.com","parameters":""" & params & "}",
    defaultLimits(),
  )
  assertBounded(
    ReversePath, """{"email":"","parameters":""" & params & "}", defaultLimits()
  )

testCase oneLargeSubmissionValue:
  # One value whose strings are most of the input: a copy a constructor
  # makes, or the work of a parse, is then most of the peak.
  let big = 'A'.repeat(200_000)
  assertBounded(SubmissionParams, """{"ENVID":"""" & big & "\"}", defaultLimits())
  assertBounded(
    SubmissionParams, """{"ORCPT":"rfc822;""" & big & "\"}", defaultLimits()
  )
  assertBounded(
    SubmissionParams, """{"ORCPT":"""" & big & """;a@b"}""", defaultLimits()
  )
  assertBounded(SubmissionParams, """{"X-BIG":"""" & big & "\"}", defaultLimits())
  assertBounded(
    SubmissionAddress, """{"email":"a@""" & 'b'.repeat(250) & "\"}", defaultLimits()
  )
  assertBounded(ParsedDeliveredState, "\"" & big & "\"", defaultLimits())
  assertBounded(ParsedDisplayedState, "\"" & big & "\"", defaultLimits())
  assertBounded(
    DeliveryStatus,
    """{"smtpReply":"250 """ & big & """","delivered":"yes","displayed":"yes"}""",
    defaultLimits(),
  )
  let manyLines = "250-x\\r\\n".repeat(20_000) & "250 2.0.0 done"
  assertBounded(
    DeliveryStatus,
    """{"smtpReply":"""" & manyLines & """","delivered":"yes","displayed":"yes"}""",
    defaultLimits(),
  )
