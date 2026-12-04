# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:nimAllocStats"
"""

## Allocation pins for ``WireMap`` and ``WireSet``. The decoder charges its
## memory budget before it allocates, so what the containers allocate is part
## of their contract: building one allocates the index and nothing else, and
## looking a key up, comparing or walking a container allocates nothing. A
## probe that copied the key it compares would pass every functional test and
## still break that budget. The counters are the allocator's own, compiled in
## by ``-d:nimAllocStats``, so a transient allocation that is freed again is
## still seen, which a net figure from ``getOccupiedMem`` is not.

import jmap_client/internal/types/wire_containers
import jmap_client/internal/types/validation

import ../mtestblock

const
  wide = 40 ## More entries than the container scans linearly, so an index exists.
  narrow = 5 ## Few enough that the container has no index.

func longKey(n: int): string =
  ## Long enough that a copy is a heap allocation, never a literal.
  "a-key-that-is-not-short-" & $n

func entriesWithRepeats(count: int): seq[(string, string)] =
  ## ``count`` entries over a third fewer distinct keys, so repeats compact.
  result = @[]
  for i in 0 ..< count:
    result.add (
      longKey(i mod (count * 2 div 3)), "a-value-long-enough-to-allocate-" & $i
    )

func counts(allocated, freed: int): string =
  ## ``AllocStats`` keeps its fields private; its ``$`` is the only reading.
  "(allocCount: " & $allocated & ", deallocCount: " & $freed & ")"

template expectCounts(observed: AllocStats, allocated, freed: int) =
  ## Fails with the observed figures, which are what a regression needs.
  doAssert $observed == counts(allocated, freed), "allocator counters: " & $observed

template allocatedBy(body: untyped): AllocStats =
  ## What ``body`` allocated and freed, both counted at the allocator.
  let before = getAllocStats()
  body
  getAllocStats() - before

testCase constructionAllocatesTheIndexOnly:
  ## Frees are the strings a repeat discards: the value it replaces and the
  ## key it repeats. Nothing else is released, and nothing but the index is
  ## acquired.
  var wideEntries = entriesWithRepeats(wide)
  var wideMap: WireMap[string, string]
  let built = allocatedBy:
    wideMap = wireMapFromOwned(move(wideEntries))
  doAssert wideMap.len < wide # repeats were compacted
  expectCounts(built, 1, 2 * (wide - wideMap.len))

  var narrowEntries = entriesWithRepeats(narrow)
  var narrowMap: WireMap[string, string]
  let small = allocatedBy:
    narrowMap = wireMapFromOwned(move(narrowEntries))
  doAssert narrowMap.len < narrow
  expectCounts(small, 0, 2 * (narrow - narrowMap.len))

testCase setConstructionAllocatesTheIndexOnly:
  var items: seq[string] = @[]
  for i in 0 ..< wide:
    items.add longKey(i mod 27)
  var s: WireSet[string]
  let built = allocatedBy:
    s = wireSetFromOwned(move(items))
  doAssert s.len == 27
  expectCounts(built, 1, wide - s.len)

testCase lookupsAllocateNothing:
  var pairs: seq[(string, int)] = @[]
  for i in 0 ..< wide:
    pairs.add (longKey(i), i)
  let wideMap = wireMapFromOwned(move(pairs))
  let narrowMap = toWireMap([(longKey(1), 1), (longKey(2), 2)])
  let present = longKey(7)
  let absent = longKey(9999)
  let first = longKey(1)
  var found = 0
  let used = allocatedBy:
    for _ in 0 ..< 100:
      if present in wideMap:
        inc found
      if absent in wideMap:
        inc found
      for v in wideMap.get(present):
        found += v
      for v in wideMap.get(absent):
        found += v
      if first in narrowMap:
        inc found
  doAssert found == 100 * (1 + 7 + 1)
  expectCounts(used, 0, 0)

testCase setLookupsAllocateNothing:
  var items: seq[string] = @[]
  for i in 0 ..< wide:
    items.add longKey(i)
  let s = wireSetFromOwned(move(items))
  let present = longKey(7)
  let absent = longKey(9999)
  var found = 0
  let used = allocatedBy:
    for _ in 0 ..< 100:
      if present in s:
        inc found
      if absent in s:
        inc found
  doAssert found == 100
  expectCounts(used, 0, 0)

testCase comparisonAllocatesNothing:
  let a = wireMapFromOwned(entriesWithRepeats(wide))
  let b = wireMapFromOwned(entriesWithRepeats(wide))
  var equal = false
  let used = allocatedBy:
    equal = a == b
  doAssert equal
  expectCounts(used, 0, 0)

testCase setComparisonAllocatesNothing:
  var left: seq[string] = @[]
  for i in 0 ..< wide:
    left.add longKey(i)
  var right = left
  let a = wireSetFromOwned(move(left))
  let b = wireSetFromOwned(move(right))
  var equal = false
  let used = allocatedBy:
    equal = a == b
  doAssert equal
  expectCounts(used, 0, 0)
