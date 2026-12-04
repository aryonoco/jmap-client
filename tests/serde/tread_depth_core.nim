# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The core readers hold the depth ceiling on the stack. A debug build ends
## the process past 2,000 Nim frames, so a reader that spends more than two
## frames per JSON level would abort at a depth ``maxDepth`` admits. A
## filter is the one core type that recurses through its own reader; the
## error types nest only in what they keep as sent, which the scanner skips
## without recursing.

import std/strutils

import results

import jmap_client/internal/types/errors
import jmap_client/internal/types/framework

import ../mdecode
import ../mtestblock

type Cond = object ## A filter condition.
  value*: int64

proc readValue(r: var JmapReader, v: var Cond) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member name is its wire name.
  r.readRecord(v)

func negations(count: int, leaf: string): string =
  ## ``count`` NOT nodes, each the only operand of the one around it, over
  ## ``leaf``: two JSON levels per node.
  repeat("""{"operator":"NOT","conditions":[""", count) & leaf & repeat("]}", count)

func conjunctions(count: int, leaf: string): string =
  ## ``count`` AND nodes, each holding the next and a leaf beside it.
  repeat("""{"operator":"AND","conditions":[{"value":0},""", count) & leaf &
    repeat("]}", count)

func notDepth(f: Filter[Cond]): int =
  ## Operator nodes from ``f`` down its first operands.
  result = 0
  var node = f
  while node.kind == fkOperator:
    inc result
    node = node.operands[0]

func ceiling(): Limits =
  ## The deepest limits admit.
  parseLimits(maxDepth = maxDepthCeiling).get()

proc refusedDepth(e: DecodeError) =
  ## ``e`` is the depth limit at the ceiling.
  let v = e.violation
  case v.kind
  of svkLimit:
    doAssert v.limit == lkDepth
    doAssert v.configured == maxDepthCeiling
  else:
    doAssert false, $v.kind

testCase negationsAtTheCeiling:
  # 439 nodes and a leaf with an array in it: 880 levels.
  let body = negations(439, """{"value":1,"pad":[]}""")
  let f = Filter[Cond].fromWireText(body, ceiling())
  doAssert f.isOk, $f.error().violation.kind
  doAssert f.get().notDepth == 439

testCase negationsOneDeeper:
  refusedDepth(
    Filter[Cond].fromWireText(negations(440, """{"value":1}"""), ceiling()).error()
  )

testCase conjunctionsAtTheCeiling:
  let f =
    Filter[Cond].fromWireText(conjunctions(439, """{"value":1,"pad":[]}"""), ceiling())
  doAssert f.isOk, $f.error().violation.kind

testCase filtersInAListAtTheCeiling:
  # The list adds one level and one reader frame.
  let body = "[" & negations(439, """{"value":1}""") & "]"
  doAssert seq[Filter[Cond]].fromWireText(body, ceiling()).isOk

func deepExtra(levels: int): string =
  ## An unknown member whose value nests ``levels`` arrays.
  "\"vendor\":" & repeat('[', levels) & repeat(']', levels)

testCase errorExtrasAtTheCeiling:
  let m = MethodError.fromWireText(
    "{\"type\":\"serverFail\"," & deepExtra(879) & "}", ceiling()
  )
  doAssert m.isOk
  doAssert m.get().extras.get().text.len == 2 + 9 + 2 * 879
  let s =
    SetError.fromWireText("{\"type\":\"forbidden\"," & deepExtra(879) & "}", ceiling())
  doAssert s.isOk
  let q =
    RequestError.fromWireText("{\"type\":\"urn:x\"," & deepExtra(879) & "}", ceiling())
  doAssert q.isOk

testCase errorExtrasDeeperThanTheCeiling:
  # What an error keeps as sent is skipped by the scanner, which uses no
  # frame per level, and unknown data is not held to ``maxDepth``.
  let m = MethodError.fromWireText(
    "{\"type\":\"serverFail\"," & deepExtra(5_000) & "}", ceiling()
  )
  doAssert m.isOk
  doAssert m.get().extras.get().text.len == 2 + 9 + 2 * 5_000
