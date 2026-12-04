# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## An unknown member is skipped by the scanner, whatever it holds: it is
## never refused for its depth, its length, its element count or its
## content, and the members around it are read as usual.

import std/strutils

import results

import jmap_client/internal/types/limits

import ../mdecode
import ../mtestblock

type Rec = object
  a*: int64
  s*: Opt[string]
  t*: string

proc readValue(r: var JmapReader, v: var Rec) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

let tight = parseLimits(maxStringBytes = Opt.some(1_000), maxListLength = 10).get()

proc keepsNeighbours(unknown: string) =
  ## ``unknown`` sits between known members, then last, then first.
  for body in [
    """{"a":7,"zz":""" & unknown & ""","s":"x","t":"y"}""",
    """{"a":7,"s":"x","t":"y","zz":""" & unknown & "}",
    """{"zz":""" & unknown & ""","a":7,"s":"x","t":"y"}""",
  ]:
    let r = Rec.fromWireText(body, tight)
    doAssert r.isOk, $r.error().violation.kind & " " & body[0 ..< min(body.len, 60)]
    let v = r.get()
    doAssert v.a == 7 and v.s.get() == "x" and v.t == "y"

testCase nestedAboveMaxDepth:
  keepsNeighbours(repeat('[', 1_000) & repeat(']', 1_000))
  keepsNeighbours(repeat("{\"k\":", 1_000) & "1" & repeat('}', 1_000))

testCase stringAboveMaxStringBytes:
  keepsNeighbours("\"" & repeat('x', 2_000_000) & "\"")

testCase arrayAboveMaxListLength:
  keepsNeighbours("[" & repeat("1,", 4_999) & "1]")

testCase invalidUtf8:
  keepsNeighbours("\"\xFF\xFE\"")
  keepsNeighbours("{\"\xFF\":\"\xC0\x80\"}")

testCase illFormedEscape:
  keepsNeighbours("\"\\q\\ud800\\x\"")

testCase scalarsAndComments:
  for unknown in ["1e999", "-0.5", "true", "null", "\"a\\\"]}\"", "/* } */ 1"]:
    keepsNeighbours(unknown)

testCase notGrammarChecked:
  # Spec section 5.7: a skipped value is delimited by the scanner and never
  # lexed, so text that is not JSON inside it is not refused.
  for unknown in ["hello", "+1", "NaN", "'a'"]:
    keepsNeighbours(unknown)
  doAssert Rec.fromWireText("""{"a":1,"zz":hello,"t":"y"}""").isOk

testCase theKnownStillChecked:
  doAssert Rec.fromWireText("""{"a":7,"zz":[1],"t":"y","s":5}""", tight).get().s.isNone
  doAssert Rec.fromWireText("""{"a":7,"zz":[1}""", tight).isErr
  doAssert Rec.fromWireText("""{"a":7,"zz":""", tight).isErr
