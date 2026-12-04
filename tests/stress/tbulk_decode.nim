# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## A realistic list of emails of about 45 MB, near the default response cap,
## decodes as ``seq[Email]`` under the default limits: no default refuses
## what a large Email/get may carry. The time and the peak charge against
## the budget are echoed for the record.

import std/monotimes
import std/times

import results

import jmap_client/internal/mail/email
import jmap_client/internal/serialisation/serde

import ../mbulk
import ../mdecode
import ../mtestblock

const emailCount = 14_137 ## About 45 MB of text at ``seed`` 1.

testCase realisticListUnderDefaultLimits:
  let text = realisticEmailsJson(emailCount)
  doAssert text.len >= 44_000_000 and text.len <= 46_000_000, $text.len
  let limits = defaultLimits()
  let started = getMonoTime()
  let decoded = decodeBody[seq[Email]](text, limits)
  let elapsed = getMonoTime() - started
  doAssert decoded.isOk,
    $decoded.error().violation.kind & " at offset " & $decoded.error().offset
  let d = decoded.get()
  doAssert d.value.len == emailCount
  doAssert d.peakCharged <= limits.maxMemoryBytes
  echo "ROW bulk: octets=",
    text.len, " emails=", emailCount, " ms=", elapsed.inMilliseconds, " charged=",
    d.charged, " peakCharged=", d.peakCharged, " maxMemoryBytes=",
    limits.maxMemoryBytes, " maxResponseBytes=", limits.maxResponseBytes
