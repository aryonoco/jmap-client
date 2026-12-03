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

import ../mdecode
import ../mtestblock

testCase emptyAndBlankBodies:
  for body in ["", "   \n", "\xEF\xBB\xBF", "\xEF\xBB\xBF  "]:
    let r = seq[string].fromWireText(body)
    doAssert r.isErr and r.error().violation.kind == svkSyntax, body.escape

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
