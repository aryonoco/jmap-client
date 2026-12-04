# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The two constants of Nim's that the reader restates: the 8-octet
## capacity word of a seq or string payload, and a string's terminator.
## Seen by the counting allocator, so this fails closed when either
## changes. The shim's own control comes first: a known allocation is
## seen, and seen to be freed.

import ../mmemshim
import ../mtestblock

testCase shimSeesAKnownAllocation:
  shimMark()
  let base = shimLive()
  let calls = shimCalls()
  block:
    var s = newSeq[int64](100_000)
    s[5] = 1
    doAssert shimPeak() - base == 8 + 100_000 * 8, $(shimPeak() - base)
    doAssert s[5] == 1
  doAssert shimCalls() > calls
  doAssert shimLive() == base, $(shimLive() - base)

testCase seqCapacityWord:
  shimMark()
  let base = shimLive()
  block:
    var s = newSeqOfCap[byte](100)
    s.add 1
    doAssert shimPeak() - base == 108, $(shimPeak() - base)
    doAssert s.len == 1
  doAssert shimLive() == base

testCase stringCapacityWordAndTerminator:
  shimMark()
  let base = shimLive()
  block:
    var s = newStringOfCap(100)
    s.add 'a'
    doAssert shimPeak() - base == 109, $(shimPeak() - base)
    doAssert s.len == 1
  doAssert shimLive() == base
