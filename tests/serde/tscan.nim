# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Unit tests for the structural scanner: where a value ends, how many
## items a container holds and how long a string is, over strings holding
## brackets, comments holding quotes, truncated input and absurd nesting.

import std/strutils

import results

import jmap_client/internal/serialisation/scan
import jmap_client/internal/types/span

import ../mtestblock

func endOf(s: string, start = 0): Opt[int] =
  ## The scanner over a string, which is what the tests below hold.
  valueEnd(s, start)

func lastIndexOf(s: string, c: char): int =
  ## Index of the final ``c``; the tables below name ends this way so the
  ## expected value reads off the input.
  s.rfind(c)

testCase endOfAString:
  doAssert endOf("\"abc\",1") == Opt.some(5)
  # a string holding a bracket, an escaped quote and a brace
  const holding = "\"a]\\\"}\""
  doAssert endOf(holding & ",") == Opt.some(holding.len)
  # a string ending in an escaped backslash, then a bracket
  doAssert endOf("\"a\\\\\"]") == Opt.some(5)

testCase endOfAContainer:
  const nested = "[1,[2,{\"k\":\"]\"}],3] x"
  doAssert endOf(nested) == Opt.some(nested.lastIndexOf(']') + 1)
  doAssert endOf("{\"a\":/* ] \" */1}") == Opt.some(16)
  const lineComment = "[1 // ]\n]"
  doAssert endOf(lineComment) == Opt.some(lineComment.lastIndexOf(']') + 1)
  const carriageReturn = "[1 // ]\r]"
  doAssert endOf(carriageReturn) == Opt.some(carriageReturn.lastIndexOf(']') + 1)

testCase endOfAScalar:
  doAssert endOf("  \n 12.5e3,") == Opt.some(10)
  doAssert endOf("true}") == Opt.some(4)
  # a scalar at the end of the input is complete: nothing can follow it
  doAssert endOf("12") == Opt.some(2)
  doAssert endOf("1/* c */") == Opt.some(1)

testCase startIsHonoured:
  doAssert endOf("[1],[2,3]", 4) == Opt.some(9)
  doAssert endOf("[1],  /* c */ [2,3]", 4) == Opt.some(19)

testCase endNoneWhenTheInputEndsInsideTheValue:
  for s in [
    "[1,2", "\"abc", "{\"a\":", "/* x", "", "   ", "[1 // x", "\"a\\", "[/", "/"
  ]:
    doAssert endOf(s).isNone, "expected none for: " & s

testCase endNoneWhenThereIsNoValue:
  for s in ["]", "}", ",", ":", "  ,1", "// only a comment\n"]:
    doAssert endOf(s).isNone, "expected none for: " & s
  doAssert endOf("[1]", -1).isNone
  doAssert endOf("[1]", 3).isNone
  doAssert endOf("[1]", 100).isNone

testCase spanStartsAtTheFirstOctet:
  let sp = valueSpan("  /* c */ [1,2] ", 0)
  doAssert sp.isSome
  doAssert sp.get() == Span(a: 10, b: 15)
  doAssert valueSpan("   ", 0).isNone
  doAssert valueSpan("\"ab\"", 0).get() == Span(a: 0, b: 4)

testCase countingItems:
  doAssert countItems("[]", 0) == Opt.some(0)
  doAssert countItems("{}", 0) == Opt.some(0)
  doAssert countItems("[1,[2,3],\"a,b\"]", 0) == Opt.some(3)
  doAssert countItems("{\"a\":1,\"b\":{\"c\":2}}", 0) == Opt.some(2)
  doAssert countItems("[1,2,]", 0) == Opt.some(2)
  doAssert countItems("[/* , */1]", 0) == Opt.some(1)
  doAssert countItems("[ // , \n 1, 2 ]", 0) == Opt.some(2)
  doAssert countItems("[1 , 2 , 3]", 0) == Opt.some(3)
  doAssert countItems("[\"]\", \"[\"]", 0) == Opt.some(2)
  doAssert countItems("x [1,2]", 2) == Opt.some(2)
  doAssert countItems("  [1,2]", 0) == Opt.some(2)

testCase countingNoneOnWrongKindOrTruncation:
  doAssert countItems("12", 0).isNone
  doAssert countItems("\"[1]\"", 0).isNone
  doAssert countItems("[1,2", 0).isNone
  doAssert countItems("", 0).isNone

testCase stringLength:
  doAssert stringLen("\"a\\nb\"", 0) == Opt.some(4)
  doAssert stringLen("\"\"", 0) == Opt.some(0)
  doAssert stringLen("  \"abc\"", 0) == Opt.some(3)
  doAssert stringLen("\"a\\\"b\"", 0) == Opt.some(4)
  doAssert stringLen("12", 0).isNone
  doAssert stringLen("[\"a\"]", 0).isNone
  doAssert stringLen("\"abc", 0).isNone

testCase nestedAThousandDeep:
  let s = "[".repeat(1000) & "]".repeat(1000)
  doAssert endOf(s) == Opt.some(s.len)
  doAssert countItems(s, 0) == Opt.some(1)

testCase nestedAMillionDeepDoesNotRecurse:
  let s = "[".repeat(1_000_000) & "]".repeat(1_000_000)
  doAssert endOf(s) == Opt.some(s.len)
  doAssert endOf(s[0 ..< s.len - 1]).isNone
  let objects = "{\"a\":".repeat(1_000_000) & "1" & "}".repeat(1_000_000)
  doAssert endOf(objects) == Opt.some(objects.len)

testCase memberNamesAndTheLastOfThem:
  const obj =
    """{"type":"text/plain","sub":{"type":"multipart/x"},"type":"MULTIPART\/a"}"""
  doAssert memberNamed(obj, 0, "sub")
  doAssert not memberNamed(obj, 0, "kind")
  # The last ``type`` decides; a nested one is not the object's own.
  doAssert lastMemberStarts(obj, 0, "type", "multipart/")
  doAssert not lastMemberStarts(
    """{"type":"multipart/a","type":"text/b"}""", 0, "type", "multipart/"
  )
  # Escapes in the name and the value are decoded.
  doAssert lastMemberStarts("""{"t\u0079pe":"MULTIPART\/a"}""", 0, "type", "multipart/")
  # No such member, another kind, a shorter string or malformed input.
  doAssert not lastMemberStarts("""{"x":"multipart/a"}""", 0, "type", "multipart/")
  doAssert not lastMemberStarts("""{"type":1}""", 0, "type", "multipart/")
  doAssert not lastMemberStarts("""{"type":"multi"}""", 0, "type", "multipart/")
  doAssert not lastMemberStarts("""{"type" "multipart/a"}""", 0, "type", "multipart/")
  doAssert not lastMemberStarts("""["type","multipart/a"]""", 0, "type", "multipart/")

func elementsOf(s: string, start = 0): (seq[Span], int) =
  ## Every element the one-pass walk yields, and where it stopped.
  var stop = 0
  var found: seq[Span] = @[]
  for element in elements(s, start, stop):
    found.add element
  (found, stop)

testCase elementsInOnePass:
  const list = " [1, \"a,]\" , [2,{\"k\":3}] /* , */,{} // ]\n,] tail"
  let (found, stop) = elementsOf(list)
  doAssert found.len == 4, $found.len
  doAssert list[found[0].a ..< found[0].b] == "1"
  doAssert list[found[1].a ..< found[1].b] == "\"a,]\""
  doAssert list[found[2].a ..< found[2].b] == "[2,{\"k\":3}]"
  doAssert list[found[3].a ..< found[3].b] == "{}"
  doAssert stop == list.find("] tail") + 1
  doAssert elementsOf("[]") == (newSeq[Span](), 2)
  doAssert elementsOf("[ 7 ]")[1] == 5

testCase elementsRefuseTheArraysOwnFaults:
  # Each is malformed in the array itself, which nothing else reads.
  for bad in [
    "[,1]", "[1,,2]", "[,]", "[1 2]", "[1:2]", "[1}", "{\"a\":1}", "[/1]", "[1", "[1,",
    "[\"a]", "[1 /* ]", "", "1",
  ]:
    doAssert elementsOf(bad)[1] == -1, bad
  # A trailing comma is the grammar's, and so is accepted.
  doAssert elementsOf("[1,]")[1] == 4

testCase memberNamedEarlyStopsAtTheName:
  # The name is found without the scanner reading past it: the rest of the
  # object never ends, yet the answer is yes.
  doAssert memberNamedEarly("""{"methodResponses":[[""", 0, "methodResponses")
  doAssert memberNamedEarly(
    """ {"sessionState":"s", "methodResponses":[]}""", 0, "methodResponses"
  )
  doAssert memberNamedEarly("""{"methodResponses":[]}""", 0, "methodResponses")
  # Only the object's own members count, and a fault before the name ends
  # the search.
  doAssert not memberNamedEarly(
    """{"type":"x","a":{"methodResponses":[]}}""", 0, "methodResponses"
  )
  doAssert not memberNamedEarly("""{"type":"x"}""", 0, "methodResponses")
  doAssert not memberNamedEarly("""{"a" "methodResponses":[]}""", 0, "methodResponses")
  doAssert not memberNamedEarly("""["methodResponses"]""", 0, "methodResponses")
  doAssert not memberNamedEarly("<html>", 0, "methodResponses")
  doAssert not memberNamedEarly("", 0, "methodResponses")
