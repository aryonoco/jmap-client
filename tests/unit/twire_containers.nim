# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Unit tests for ``WireMap`` and ``WireSet``: wire order, the repeated-key
## rule, the zero value, order-blind equality, lookup that is not linear and
## the octet functions the decoder charges by.

import jmap_client/internal/types/wire_containers
import jmap_client/internal/types/validation

import ../mtestblock

testCase basics:
  let m = toWireMap({"b": 2, "a": 1, "c": 3})
  doAssert m.len == 3
  doAssert m.get("a") == Opt.some(1)
  doAssert m.get("z").isNone
  doAssert "c" in m and "z" notin m
  var order: seq[string] = @[]
  for k, _ in m.pairs:
    order.add k
  doAssert order == @["b", "a", "c"] # wire order, not sorted

testCase iteratorsAgree:
  let m = toWireMap({"b": 2, "a": 1})
  var ks: seq[string] = @[]
  var vs: seq[int] = @[]
  for k in m.keys:
    ks.add k
  for v in m.values:
    vs.add v
  doAssert ks == @["b", "a"] and vs == @[2, 1]

testCase repeatedKeyFirstPositionLastValue:
  let m = toWireMap({"a": 1, "b": 2, "a": 9})
  doAssert m.len == 2 and m.get("a") == Opt.some(9)
  var order: seq[string] = @[]
  for k in m.keys:
    order.add k
  doAssert order == @["a", "b"]

testCase repeatedKeysBeyondTheLinearThreshold:
  ## Enough entries that the index is in use while it is compacted.
  var pairs: seq[(int, int)] = @[]
  for round in 0 ..< 3:
    for i in 0 ..< 40:
      pairs.add (i, round * 100 + i)
  let m = toWireMap(pairs)
  doAssert m.len == 40
  for i in 0 ..< 40:
    doAssert m.get(i) == Opt.some(200 + i)
  var next = 0
  for k in m.keys:
    doAssert k == next
    inc next

testCase zeroValueIsEmpty: # Review Focus 2
  let m = default(WireMap[string, int])
  doAssert m.len == 0 and m.get("a").isNone and "a" notin m
  for _ in m.pairs:
    doAssert false
  doAssert m == toWireMap(newSeq[(string, int)]())
  let s = default(WireSet[string])
  doAssert s.len == 0 and "a" notin s
  for _ in s.items:
    doAssert false
  doAssert s == toWireSet(newSeq[string]())

testCase equalityIgnoresOrder:
  doAssert toWireMap({"a": 1, "b": 2}) == toWireMap({"b": 2, "a": 1})
  doAssert toWireMap({"a": 1}) != toWireMap({"a": 2})
  doAssert toWireMap({"a": 1}) != toWireMap({"b": 1})
  doAssert toWireMap({"a": 1}) != toWireMap({"a": 1, "b": 2})

testCase lookupIsNotLinear:
  var pairs: seq[(int, int)] = @[]
  for i in 0 ..< 50_000:
    pairs.add (i, i * 2)
  let m = toWireMap(pairs)
  for i in 0 ..< 50_000:
    doAssert m.get(i) == Opt.some(i * 2)
  doAssert m.get(50_000).isNone
  doAssert m.get(-1).isNone

testCase ownedConstructorAgrees:
  doAssert wireMapFromOwned(@[("a", 1), ("b", 2), ("a", 9)]) ==
    toWireMap({"a": 9, "b": 2})
  doAssert wireSetFromOwned(@["x", "y", "x"]) == toWireSet(["y", "x"])

testCase sets:
  let s = toWireSet(["x", "y", "x"])
  doAssert s.len == 2 and "x" in s and "q" notin s
  doAssert s == toWireSet(["y", "x"])
  doAssert s != toWireSet(["x"])
  doAssert s != toWireSet(["x", "z"])
  var order: seq[string] = @[]
  for item in toWireSet(["q", "p", "q"]).items:
    order.add item
  doAssert order == @["q", "p"]

testCase bigSet:
  var items: seq[int] = @[]
  for i in 0 ..< 5_000:
    items.add i mod 1_000
  let s = toWireSet(items)
  doAssert s.len == 1_000
  for i in 0 ..< 1_000:
    doAssert i in s
  doAssert 1_000 notin s

testCase rendering:
  doAssert $toWireMap({"a": 1, "b": 2}) == "{\"a\": 1, \"b\": 2}"
  doAssert $default(WireMap[string, int]) == "{}"
  doAssert $toWireSet(["x", "y"]) == "{\"x\", \"y\"}"
  doAssert $default(WireSet[string]) == "{}"

testCase emptyAllocatesNothing:
  doAssert wireMapOctets(string, int, 0) == 0
  doAssert wireSetOctets(string, 0) == 0
  doAssert wireMapOctets(string, int, -3) == 0 # total

func entriesOctets(elem, count: int): int =
  ## Nim's sequence payload: a capacity word, then the elements.
  8 + count * elem

func indexOctets(slots: int): int =
  ## An index of 4-octet slots behind the same capacity word.
  8 + slots * 4

testCase octetsAreAFunctionOfCountAlone:
  ## A small container is searched, not indexed. Above the threshold the index
  ## is the next power of two at or above twice the count.
  const pair = sizeof((string, int))
  doAssert wireMapOctets(string, int, 1) == entriesOctets(pair, 1)
  doAssert wireMapOctets(string, int, 8) == entriesOctets(pair, 8)
  doAssert wireMapOctets(string, int, 9) == entriesOctets(pair, 9) + indexOctets(32)
  doAssert wireMapOctets(string, int, 16) == entriesOctets(pair, 16) + indexOctets(32)
  doAssert wireMapOctets(string, int, 17) == entriesOctets(pair, 17) + indexOctets(64)
  doAssert wireSetOctets(string, 9) == entriesOctets(sizeof(string), 9) + indexOctets(
    32
  )
  doAssert wireSetOctets(int, 1_000) ==
    entriesOctets(sizeof(int), 1_000) + indexOctets(2048)

testCase octetsSaturateRatherThanWrap:
  doAssert wireMapOctets(string, int, int.high) == int.high
  doAssert wireSetOctets(int, int.high div 4) == int.high
