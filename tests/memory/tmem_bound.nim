# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The memory budget is a true upper bound on what a decode requests, on
## the shapes that stress it most: many small scalars, many empty records,
## many small maps and many strings with escapes. And the map's own size
## rule agrees with what the allocator is asked for.

import std/strutils

import jmap_client/internal/types/validation
import jmap_client/internal/types/wire_containers

import ./mbounded
import ../mtestblock

type Empty {.ruleOff: "objects".} = object
  ## Sealed: a record with no members at all, so every field is private.

proc readValue(r: var JmapReader, v: var Empty) {.raises: [IOError, JmapReadError].} =
  ## A record with no members.
  r.readRecord(v)

func listOf(item: string, count: int): string =
  ## A JSON array of ``count`` copies of ``item``.
  result = newStringOfCap(2 + count * (item.len + 1))
  result.add '['
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add item
  result.add ']'

func mixedStrings(count: int): string =
  ## ``count`` strings of lengths 0 to 60, every fourth with escapes, some
  ## of which decode shorter than they are written.
  const escapes = ["\\n", "\\\"", "\\u00e9", "\\\\", "\\ud83d\\ude00", "\\/"]
  result = "["
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add '"'
    for j in 0 ..< i mod 61:
      if i mod 4 == 0 and j mod 7 == 3:
        result.add escapes[(i + j) mod escapes.len]
      else:
        result.add char(ord('a') + (i + j) mod 26)
    result.add '"'
  result.add ']'

testCase listOfZeros:
  assertBounded(seq[int64], listOf("0", 100_000), defaultLimits())

testCase listOfEmptyObjects:
  assertBounded(seq[Empty], listOf("{}", 100_000), defaultLimits())

testCase listOfMaps:
  assertBounded(
    seq[WireMap[string, string]],
    listOf("""{"from":"alice@example.com","to":"b"}""", 20_000),
    defaultLimits(),
  )

testCase listOfStrings:
  let body = mixedStrings(20_000)
  doAssert body.contains("\\u00e9") and body.contains("\\ud83d")
  assertBounded(seq[string], body, defaultLimits())

testCase mapRuleMatchesTheAllocator:
  ## Counted: the entries sequence, allocated at ``n``, and what
  ## ``wireMapFromOwned`` requests. The keys are made beforehand and moved
  ## in, and the values are empty, so nothing else is allocated.
  for n in [0, 1, 2, 3, 64, 65, 1000]:
    var keys = newSeq[string](n)
    for i in 0 ..< n:
      keys[i] = "k" & $i
    shimMark()
    let base = shimLive()
    var entries = newSeqOfCap[(string, string)](n)
    for i in 0 ..< n:
      entries.add (move(keys[i]), "")
    let m = wireMapFromOwned(move(entries))
    let requested = shimLive() - base
    doAssert shimPeak() - base == requested
    doAssert m.len == n
    doAssert requested == wireMapOctets(string, string, n),
      $n & ": allocator " & $requested & ", rule " & $wireMapOctets(string, string, n)
    echo "ROW wireMapOctets n=", n, " octets=", requested
