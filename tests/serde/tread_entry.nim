# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The door's edges: bodies that hold no value, a byte-order mark, text
## after the value, and slices that are empty, reversed or out of range.
## Each is an error value, never a Defect.

import std/strutils

import results

import jmap_client/internal/serialisation/scan
import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/span
import jmap_client/internal/types/wire_containers

import ../mdecode
import ../mtestblock

type
  Inner = object
    m*: WireMap[string, string]

  Outer = object
    x*: Inner

proc readValue(r: var JmapReader, v: var Inner) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

proc readValue(r: var JmapReader, v: var Outer) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

testCase emptyAndBlankBodies:
  for body in ["", "   \n", "\xEF\xBB\xBF", "\xEF\xBB\xBF  "]:
    let r = seq[string].fromWireText(body)
    doAssert r.isErr and r.error().violation.kind == svkSyntax, body.escape

testCase bodyWithNoOctetsIsRefusedBeforeTheRead:
  # The reader never sees an empty range: viewing an empty string offsets
  # its nil data pointer, which UBSan stops on in the fuzz build.
  for (body, offset) in [("", 0), ("\xEF\xBB\xBF", 3)]:
    let e = decodeBody[seq[string]](body, defaultLimits()).error()
    case e.violation.kind
    of svkSyntax:
      doAssert e.violation.syntaxDetail == "no value", e.violation.syntaxDetail
    else:
      doAssert false, $e.violation.kind
    doAssert e.offset == offset, $e.offset

testCase bomIsStripped:
  doAssert seq[string].fromWireText("\xEF\xBB\xBF[\"a\"]").get() == @["a"]

testCase bomOffsetsAreInTheWholeBody:
  let e = seq[int64].fromWireText("\xEF\xBB\xBF[\"x\"]").error()
  doAssert e.offset == 4, $e.offset

testCase trailingData:
  for body in ["[] x", "[][]", "1 2"]:
    doAssert seq[int64].fromWireText(body).error().violation.kind == svkTrailingData,
      body

testCase trailingCloserIsTrailingData:
  doAssert seq[int64].fromWireText("[1]]").error().violation.kind == svkTrailingData

testCase trailingWhiteSpaceAndCommentAreFine:
  doAssert seq[int64].fromWireText("[1] \n // done\n").isOk
  doAssert seq[int64].fromWireText("[1] /* done */").isOk

testCase badSpans:
  const body = "[1,2]"
  for sp in [Span(a: 0, b: 0), Span(a: 3, b: 2), Span(a: -1, b: 2), Span(a: 0, b: 99)]:
    doAssert decodeSlice[seq[int64]](body, sp, defaultLimits()).isErr

testCase goodSpan:
  const body = """{"pad":"x","v":[1,2]}"""
  let sp = valueSpan(body, body.find("[")).get()
  doAssert decodeSlice[seq[int64]](body, sp, defaultLimits()).get().value == @[1'i64, 2]

testCase sliceOffsetsAreInTheWholeBody:
  const body = """{"pad":"xxxxxxxx","v":[1,"no"]}"""
  let sp = valueSpan(body, body.find("[")).get()
  let e = decodeSlice[seq[int64]](body, sp, defaultLimits()).error()
  doAssert e.offset >= sp.a + 3 and $e.violation.path == "/1"

testCase budgetWithinIsHonoured:
  const body = """["abcdefgh"]"""
  let sp = Span(a: 0, b: body.len)
  let whole = decodeSlice[seq[string]](body, sp, defaultLimits()).get()
  doAssert whole.charged > 0 and whole.peakCharged >= whole.charged
  doAssert decodeSliceWithin[seq[string]](body, sp, defaultLimits(), whole.peakCharged).isOk
  let short =
    decodeSliceWithin[seq[string]](body, sp, defaultLimits(), whole.peakCharged - 1)
  doAssert short.error().violation.kind == svkLimit
  doAssert decodeSliceWithin[seq[string]]("[]", Span(a: 0, b: 2), defaultLimits(), 0).isOk
  doAssert decodeSliceWithin[seq[string]](body, sp, defaultLimits(), -1).isErr

testCase chargedIsWhatTheValueHolds:
  # Three strings: the sequence (8 + 3 * 16) and two payloads (3 + 9, 5 + 9).
  # The reader's own buffers die with it and are not counted.
  const body = """["abc","","defgh"]"""
  let d = decodeBody[seq[string]](body, defaultLimits()).get()
  doAssert d.charged == 8 + 3 * 16 + 12 + 14, $d.charged
  doAssert d.peakCharged > d.charged

testCase repeatedMemberKeepsBufferCharge:
  # A repeat refunds the replaced value, never the reader's own buffers,
  # which a long key grew while the first value was read.
  const plain = """{"x":{"m":{}}}"""
  let key = repeat('k', 100_000)
  let repeated = """{"x":{"m":{"""" & key & """":"v"}},"x":{"m":{}}}"""
  let once = decodeBody[Outer](plain, defaultLimits()).get()
  let twice = decodeBody[Outer](repeated, defaultLimits()).get()
  doAssert twice.charged == once.charged, $twice.charged & " vs " & $once.charged
  doAssert twice.peakCharged >= 2 * key.len, $twice.peakCharged

testCase failurePathFitsTheBudget:
  # A violation under a long member name must not cost more than the budget
  # leaves; when its path does not fit, the failure is the memory limit.
  let key = repeat('k', 100_000)
  let good = """{"""" & key & """":1}"""
  let bad = """{"""" & key & """":"x"}"""
  let full = decodeBody[WireMap[string, int64]](bad, defaultLimits()).error()
  doAssert full.violation.kind == svkWrongKind
  doAssert full.violation.path.rawValue.len == 1
  let peak = decodeBody[WireMap[string, int64]](good, defaultLimits()).get().peakCharged
  let tight = parseLimits(maxMemoryBytes = Opt.some(peak)).get()
  doAssert decodeBody[WireMap[string, int64]](good, tight).isOk
  let v = decodeBody[WireMap[string, int64]](bad, tight).error().violation
  case v.kind
  of svkLimit:
    doAssert v.limit == lkMemoryBytes
    doAssert v.path.rawValue.len == 0
  else:
    doAssert false, $v.kind
