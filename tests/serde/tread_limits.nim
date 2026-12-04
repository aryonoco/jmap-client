# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Each limit at its value passes and one over is refused, naming the
## limit, its configured value and where it was met, and lifting to
## ``jeLimit``. And a member replaced by a later one gives its charge back.

import std/strutils

import results

import jmap_client/internal/protocol/decode_errors
import jmap_client/internal/protocol/jmap_error
import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/wire_containers

import ../mdecode
import ../mtestblock

type
  Tree = object
    kids*: seq[Tree]

  Rec = object
    s*: string

proc readValue(r: var JmapReader, v: var Tree) {.raises: [IOError, JmapReadError].} =
  ## A tree is the JSON array of its kids, so every level of the tree is a
  ## level of JSON.
  readValue(r, v.kids)

proc readValue(r: var JmapReader, v: var Rec) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

proc assertLimit(e: DecodeError, k: LimitKind, configured: int, path: string) =
  ## ``e`` is limit ``k`` at ``configured``, met at ``path``, and lifts to
  ## ``jeLimit``.
  let v = e.violation
  case v.kind
  of svkLimit:
    doAssert v.limit == k, $v.limit
    doAssert v.configured == configured, $v.configured
  else:
    doAssert false, "not a limit: " & $v.kind
  doAssert $v.path == path, "path " & $v.path
  doAssert e.toJmapError().kind == jeLimit

testCase stringBytes:
  let limits = parseLimits(maxStringBytes = Opt.some(8)).get()
  doAssert seq[string].fromWireText("""["12345678"]""", limits).get() == @["12345678"]
  seq[string].fromWireText("""["123456789"]""", limits).error().assertLimit(
    lkStringBytes, 8, "/0"
  )

testCase listLength:
  let limits = parseLimits(maxListLength = 3).get()
  doAssert seq[int64].fromWireText("[1,2,3]", limits).get() == @[1'i64, 2, 3]
  seq[int64].fromWireText("[1,2,3,4]", limits).error().assertLimit(lkListLength, 3, "")

testCase objectMembers:
  let limits = parseLimits(maxListLength = 3).get()
  let three = WireMap[string, int64].fromWireText("""{"a":1,"b":2,"c":3}""", limits)
  doAssert three.get().len == 3
  WireMap[string, int64]
    .fromWireText("""{"a":1,"b":2,"c":3,"d":4}""", limits)
    .error()
    .assertLimit(lkListLength, 3, "")

testCase depth:
  let limits = parseLimits(maxDepth = 4).get()
  doAssert seq[seq[seq[seq[int64]]]].fromWireText("[[[[1]]]]", limits).isOk
  doAssert Tree.fromWireText("[[[[]]]]", limits).isOk
  Tree.fromWireText("[[[[[]]]]]", limits).error().assertLimit(lkDepth, 4, "/0/0/0/0")

testCase replacedDuplicateIsRefunded:
  let long = repeat('x', 1_000)
  let twice = decodeBody[Rec]("""{"s":"""" & long & """","s":"b"}""", defaultLimits())
  let once = decodeBody[Rec]("""{"s":"b"}""", defaultLimits())
  doAssert twice.get().value.s == "b"
  doAssert twice.get().charged == once.get().charged,
    $twice.get().charged & " vs " & $once.get().charged
  doAssert twice.get().peakCharged > 1_000
