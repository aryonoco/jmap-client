# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Property test: a ``WireMap`` built from random pairs with repeated keys
## agrees with a ``Table`` filled by assigning the pairs in order, and its key
## order is the order of first occurrence. A ``WireSet`` agrees with a
## ``HashSet`` the same way.

import std/random
import std/sets
import std/tables

import jmap_client/internal/types/wire_containers
import jmap_client/internal/types/validation

import ../mproperty
import ../mtestblock

proc genPairs(rng: var Rand): seq[(int, int)] =
  ## Sizes straddle the point where the index starts to be used; keys come
  ## from a range narrower than the length so repeats are common.
  result = @[]
  let n = rng.rand(0 .. 40)
  let span = rng.oneOf([1, 3, 10, 40, 1000])
  for _ in 0 ..< n:
    result.add (rng.rand(0 ..< span), rng.rand(0 .. 1000))

proc genKeys(rng: var Rand): seq[int] =
  ## The keys of a generated list of pairs, repeats kept.
  result = @[]
  for (k, _) in rng.genPairs():
    result.add k

func firstOccurrenceOrder(pairs: seq[(int, int)]): seq[int] =
  ## Keys in the order each first appears.
  result = @[]
  var seen = initHashSet[int]()
  for (k, _) in pairs:
    if not seen.containsOrIncl(k):
      result.add k

testCase propAgreesWithTable:
  checkProperty "WireMap agrees with a Table assigned in order":
    let pairs = rng.genPairs()
    lastInput = $pairs
    var reference = initTable[int, int]()
    for (k, v) in pairs:
      reference[k] = v
    let m = toWireMap(pairs)
    doAssert m.len == reference.len
    for k in 0 .. 1001:
      if k in reference:
        doAssert m.get(k) == Opt.some(reference.getOrDefault(k))
        doAssert k in m
      else:
        doAssert m.get(k).isNone
        doAssert k notin m
    var keys: seq[int] = @[]
    for k in m.keys:
      keys.add k
    doAssert keys == firstOccurrenceOrder(pairs)

testCase propSetAgreesWithHashSet:
  checkProperty "WireSet agrees with a HashSet":
    let items = genKeys(rng)
    lastInput = $items
    let s = toWireSet(items)
    let reference = items.toHashSet
    doAssert s.len == reference.len
    for k in 0 .. 1001:
      doAssert (k in s) == (k in reference)

testCase propEqualityIgnoresOrder:
  checkProperty "a map equals its reversal when keys are uniques":
    let pairs = rng.genPairs()
    let m = toWireMap(pairs)
    var uniques: seq[(int, int)] = @[]
    for k in m.keys:
      uniques.add (k, m.get(k).get())
    var reversed: seq[(int, int)] = @[]
    for i in countdown(uniques.high, 0):
      reversed.add uniques[i]
    doAssert toWireMap(reversed) == m
