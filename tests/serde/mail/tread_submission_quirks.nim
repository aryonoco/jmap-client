# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## What the submission readers forgive and refuse (RFC 8621 §7): the status
## a submission is built as, the parameters of an address read by name,
## the reverse path, the recipients and the delivery statuses, with the
## paths and kinds of their violations.

import std/json

import results

import jmap_client/internal/mail/email_submission
import jmap_client/internal/mail/submission_envelope
import jmap_client/internal/mail/submission_status
import jmap_client/internal/types/primitives
import jmap_client/internal/types/wire_containers

import ../../mdecode
import ../../mtestblock

func submissionWith(undoStatus: JsonNode): JsonNode =
  ## A full submission whose ``undoStatus`` is given, sent last.
  result = %*{
    "id": "es1",
    "identityId": "i1",
    "emailId": "e1",
    "threadId": "t1",
    "sendAt": "2026-01-15T09:00:00Z",
  }
  result["undoStatus"] = undoStatus

proc paramsOf(text: string): SubmissionParams =
  ## The parameters ``text`` holds, which must read.
  let decoded = SubmissionParams.fromWireText(text)
  doAssert decoded.isOk, text
  decoded.get()

proc refusalOf(text: string): SerdeViolation =
  ## The violation ``text`` is refused with, as parameters.
  let decoded = SubmissionParams.fromWireText(text)
  doAssert decoded.isErr, text & " was read"
  decoded.error().violation

testCase eachUndoStatusIsItsOwnArm:
  # The submission's type is indexed on its status (RFC 8621 §7): each of
  # the three wire values builds its own arm, and only that arm projects.
  let pending = AnyEmailSubmission.fromWire(submissionWith(%"pending")).get()
  doAssert pending.state == usPending
  doAssert pending.asPending().isSome
  doAssert pending.asFinal().isNone and pending.asCanceled().isNone
  doAssert pending.asPending().get().id == parseIdFromServer("es1").get()
  let final = AnyEmailSubmission.fromWire(submissionWith(%"final")).get()
  doAssert final.state == usFinal
  doAssert final.asFinal().isSome
  doAssert final.asPending().isNone and final.asCanceled().isNone
  let canceled = AnyEmailSubmission.fromWire(submissionWith(%"canceled")).get()
  doAssert canceled.state == usCanceled
  doAssert canceled.asCanceled().isSome
  doAssert canceled.asPending().isNone and canceled.asFinal().isNone

testCase unknownUndoStatusIsRefused:
  # A closed set: an unknown status is the violation it was, at its member,
  # with the value as sent; the wrong case is unknown too.
  for raw in ["deferred", "PENDING", "cancelled", ""]:
    let v = AnyEmailSubmission.fromWire(submissionWith(%raw)).error()
    doAssert v.kind == svkEnumNotRecognised, raw
    doAssert v.enumTypeLabel == "UndoStatus" and v.rawValue == raw, raw
    doAssert $v.path == "/undoStatus", raw
  let partial = PartialEmailSubmission.fromWire(%*{"undoStatus": "deferred"}).error()
  doAssert partial.kind == svkEnumNotRecognised and $partial.path == "/undoStatus"

testCase undoStatusIsRequiredOfAFullSubmission:
  var missing = submissionWith(%"final")
  missing.delete("undoStatus")
  let m = AnyEmailSubmission.fromWire(missing).error()
  doAssert m.kind == svkMissingField and m.missingFieldName == "undoStatus"
  for wrong in [newJNull(), %1, %*["final"]]:
    let w = AnyEmailSubmission.fromWire(submissionWith(wrong)).error()
    doAssert w.kind == svkWrongKind and w.expectedKind == jkString, $wrong
    doAssert $w.path == "/undoStatus"

testCase blobListsAndOptionalsOfASubmission:
  # The blob lists may be omitted or null, and are then empty, as they were;
  # ``envelope`` and ``deliveryStatus`` of the wrong kind read as none.
  var wire = submissionWith(%"final")
  wire["dsnBlobIds"] = newJNull()
  wire["mdnBlobIds"] = %"x"
  wire["envelope"] = %[1]
  wire["deliveryStatus"] = %"x"
  let sub = AnyEmailSubmission.fromWire(wire).get().asFinal().get()
  doAssert sub.dsnBlobIds.len == 0 and sub.mdnBlobIds.len == 0
  doAssert sub.envelope.isNone and sub.deliveryStatus.isNone
  wire["dsnBlobIds"] = %*["b1", 2]
  let bad = AnyEmailSubmission.fromWire(wire).error()
  doAssert bad.kind == svkWrongKind and $bad.path == "/dsnBlobIds/1"

testCase createdItemShapes:
  # Stalwart 0.15.5 sends the id alone; Cyrus 3.12.2 adds the live status.
  let stalwart = EmailSubmissionCreatedItem.fromWire(%*{"id": "s1"}).get()
  doAssert stalwart.threadId.isNone and stalwart.undoStatus.isNone
  let cyrus = EmailSubmissionCreatedItem
    .fromWire(%*{"id": "s1", "undoStatus": "final", "sendAt": "2026-01-15T09:00:00Z"})
    .get()
  doAssert cyrus.undoStatus.get() == usFinal and cyrus.sendAt.isSome
  let wrongKinds = EmailSubmissionCreatedItem
    .fromWire(%*{"id": "s1", "threadId": 1, "undoStatus": 2})
    .get()
  doAssert wrongKinds.threadId.isNone and wrongKinds.undoStatus.isNone
  let unknown =
    EmailSubmissionCreatedItem.fromWire(%*{"id": "s1", "undoStatus": "x"}).error()
  doAssert unknown.kind == svkEnumNotRecognised
  let noId = EmailSubmissionCreatedItem.fromWire(%*{"threadId": "t"}).error()
  doAssert noId.kind == svkMissingField and noId.missingFieldName == "id"

testCase everyRegisteredParameterReads:
  # Names match without regard to case; numbers travel as strings.
  let params = paramsOf(
    """{"body":"8bitmime","SMTPUTF8":null,"Size":"1_024","ENVID":"e1",""" &
      """"RET":"hdrs","NOTIFY":" success , FAILURE","ORCPT":"rfc822;a@b.c",""" &
      """"HOLDFOR":"60","HOLDUNTIL":"2026-01-15T09:00:00Z","BY":"-5;R",""" &
      """"MT-PRIORITY":"-9","X-VENDOR":"v","X-NULL":null}"""
  )
  let m = params.toWireMap
  doAssert m.len == 13
  var kinds: seq[SubmissionParamKind] = @[]
  for k, p in m.pairs:
    kinds.add p.kind
  doAssert kinds ==
    @[
      spkBody, spkSmtpUtf8, spkSize, spkEnvid, spkRet, spkNotify, spkOrcpt, spkHoldFor,
      spkHoldUntil, spkBy, spkMtPriority, spkExtension, spkExtension,
    ]
  for _, p in m.pairs:
    for size in p.asSize:
      doAssert size.toInt64 == 1024
    for flags in p.asNotify:
      doAssert flags.flags == {dnfSuccess, dnfFailure}
    for by in p.asBy:
      doAssert by[0].toInt64 == -5 and by[1] == dbmReturn
    for ext in p.asExtension:
      doAssert $ext[0] in ["X-VENDOR", "X-NULL"]

testCase parameterRefusals:
  # Each refusal is where the tree decoder put it: at the member.
  for (text, path) in [
    ("""{"RET":"BOTH"}""", "/RET"),
    ("""{"SIZE":"+5"}""", "/SIZE"),
    ("""{"SIZE":"-1"}""", "/SIZE"),
    ("""{"SIZE":"9007199254740992"}""", "/SIZE"),
    ("""{"SIZE":"99999999999999999999"}""", "/SIZE"),
    ("""{"HOLDFOR":"1_"}""", ""),
    ("""{"NOTIFY":"NEVER,SUCCESS"}""", "/NOTIFY"),
    ("""{"NOTIFY":""}""", "/NOTIFY"),
    ("""{"ORCPT":";a@b"}""", "/ORCPT"),
    ("""{"BY":"5;"}""", "/BY"),
    ("""{"BY":"+5;R"}""", "/BY"),
    ("""{"MT-PRIORITY":"10"}""", "/MT-PRIORITY"),
    ("""{"MT-PRIORITY":"+1"}""", "/MT-PRIORITY"),
    ("""{"X_BAD":"v"}""", "/X_BAD"),
  ]:
    if path.len == 0:
      # A trailing underscore is still a number to ``parseBiggestInt``.
      discard paramsOf(text)
    else:
      let v = refusalOf(text)
      doAssert v.kind == svkFieldParserFailed, text
      doAssert $v.path == path, text & " at " & $v.path
  for (text, expected) in [
    ("""{"SIZE":5}""", jkString),
    ("""{"SMTPUTF8":"yes"}""", jkNull),
    ("""{"X-EXT":1}""", jkString),
  ]:
    let v = refusalOf(text)
    doAssert v.kind == svkWrongKind and v.expectedKind == expected, text

testCase repeatedParameterNames:
  # The same name twice keeps its first position and its last value, as a
  # repeated member does anywhere.
  let exact = paramsOf("""{"SIZE":"1","RET":"FULL","SIZE":"2"}""").toWireMap
  doAssert exact.len == 2
  var order: seq[SubmissionParamKind] = @[]
  for _, p in exact.pairs:
    order.add p.kind
    for size in p.asSize:
      doAssert size.toInt64 == 2
  doAssert order == @[spkSize, spkRet]
  let ext = paramsOf("""{"X-A":"1","X-A":null}""").toWireMap
  doAssert ext.len == 1
  # The last value is the one decoded, and the only one parsed: an earlier
  # value of a repeated name is dropped unread, registered or extension
  # alike. A last value that does not read is refused at its member.
  for text in ["""{"SIZE":"x","SIZE":"1"}""", """{"SIZE":[],"SIZE":"1"}"""]:
    let replaced = paramsOf(text).toWireMap
    doAssert replaced.len == 1, text
    for _, p in replaced.pairs:
      for size in p.asSize:
        doAssert size.toInt64 == 1, text
      doAssert p.asSize.isSome, text
  let extReplaced = paramsOf("""{"X-A":1,"X-A":"v"}""").toWireMap
  doAssert extReplaced.len == 1
  for _, p in extReplaced.pairs:
    for ext in p.asExtension:
      doAssert ext[1] == Opt.some("v")
  let utf8Replaced = paramsOf("""{"SMTPUTF8":"x","SMTPUTF8":null}""").toWireMap
  doAssert utf8Replaced.len == 1
  let badLast = refusalOf("""{"SIZE":"1","SIZE":"x"}""")
  doAssert badLast.kind == svkFieldParserFailed
  doAssert $badLast.path == "/SIZE"
  let badLastExt = refusalOf("""{"X-A":"v","X-A":1}""")
  doAssert badLastExt.kind == svkWrongKind
  doAssert $badLastExt.path == "/X-A"
  let badLastUtf8 = refusalOf("""{"SMTPUTF8":null,"SMTPUTF8":"x"}""")
  doAssert badLastUtf8.kind == svkWrongKind
  doAssert $badLastUtf8.path == "/SMTPUTF8"
  # Two spellings of one name are the repeat the constructor refuses, at the
  # object.
  for text in ["""{"SIZE":"1","size":"2"}""", """{"X-A":"1","x-a":"2"}"""]:
    let v = refusalOf(text)
    doAssert v.kind == svkFieldParserFailed, text
    doAssert v.inner.typeName == "SubmissionParams", text
    doAssert $v.path == "", text

testCase reversePathAndRecipients:
  let nullPath = Envelope
    .fromWire(
      %*{
        "mailFrom": {"email": "", "parameters": {"ENVID": "x"}},
        "rcptTo": [{"email": "a@b.c"}],
      }
    )
    .get()
  doAssert nullPath.mailFrom.kind == rpkNullPath
  doAssert nullPath.rcptTo.len == 1
  doAssert nullPath.rcptTo[0].parameters.isNone
  let badFrom =
    Envelope.fromWire(%*{"mailFrom": {"email": "nobody"}, "rcptTo": [{"email": "a@b"}]})
  doAssert badFrom.error().kind == svkFieldParserFailed
  doAssert $badFrom.error().path == "/mailFrom/email"
  let noRcpt = Envelope.fromWire(%*{"mailFrom": {"email": ""}, "rcptTo": []})
  doAssert noRcpt.error().kind == svkFieldParserFailed
  doAssert $noRcpt.error().path == "/rcptTo"
  let missing = Envelope.fromWire(%*{"mailFrom": {"email": ""}})
  doAssert missing.error().kind == svkMissingField
  # ``parameters`` of the wrong kind reads as none, as an optional does.
  let address = SubmissionAddress.fromWire(%*{"email": "a@b", "parameters": "x"}).get()
  doAssert address.parameters.isNone
  let noEmail = SubmissionAddress.fromWire(%*{"parameters": nil}).error()
  doAssert noEmail.kind == svkMissingField and noEmail.missingFieldName == "email"

testCase deliveryStatusesInWireOrder:
  let wire =
    """{"z@x.y":{"smtpReply":"250 2.1.5 OK","delivered":"queued","displayed":"no"},""" &
    """"a@x.y":{"smtpReply":"550-a\r\n550 b","delivered":"no","displayed":"yes"}}"""
  let m = DeliveryStatusMap.fromWireText(wire).get().toWireMap
  var keys: seq[string] = @[]
  for k, ds in m.pairs:
    keys.add $k
  doAssert keys == @["z@x.y", "a@x.y"]
  for k, ds in m.pairs:
    if $k == "z@x.y":
      doAssert ds.delivered.state == dsQueued
      doAssert ds.displayed.state == dpOther and ds.displayed.rawBacking == "no"
      doAssert ds.smtpReply.enhanced.isSome
    else:
      doAssert ds.smtpReply.raw == "550-a\r\n550 b"
      doAssert ds.smtpReply.text == "a\nb"
  let badReply = DeliveryStatusMap
    .fromWireText(
      """{"a@b":{"smtpReply":"99 x","delivered":"yes","displayed":"yes"}}"""
    )
    .error().violation
  doAssert badReply.kind == svkFieldParserFailed
  doAssert $badReply.path == "/a@b/smtpReply"
  let badKey = DeliveryStatusMap
    .fromWireText(
      """{"nobody":{"smtpReply":"250 OK","delivered":"yes","displayed":"yes"}}"""
    )
    .error().violation
  doAssert badKey.kind == svkFieldParserFailed and $badKey.path == "/nobody"
  let noDisplayed =
    DeliveryStatus.fromWireText("""{"smtpReply":"250 OK","delivered":"yes"}""").error()
  doAssert noDisplayed.violation.kind == svkMissingField
