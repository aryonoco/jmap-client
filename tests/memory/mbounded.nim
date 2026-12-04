# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The memory bound, checked against the real allocator: what one decode
## requests, as the counting allocator sees it, never passes what the
## reader charged plus the fixed allowance. Build with ``-d:useMalloc``.

import results

import jmap_client/internal/serialisation/decode
import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/limits

import ../mmemshim

export decode, limits, mmemshim

const allowanceOctets* = 4_096
  ## The fixed allowance per decode call: the stream object and one
  ## exception, which the reader does not charge.

proc withMemory*(limits: Limits, budget: int): Limits =
  ## ``limits`` with ``maxMemoryBytes`` set to ``budget``.
  let made = parseLimits(
    maxResponseBytes = limits.maxResponseBytes,
    maxDepth = limits.maxDepth,
    maxListLength = limits.maxListLength,
    maxStringBytes = Opt.some(limits.maxStringBytes),
    maxMemoryBytes = Opt.some(budget),
  )
  doAssert made.isOk, "budget " & $budget
  made.get()

proc isMemoryLimit*(e: DecodeError): bool =
  ## Whether ``e`` is the memory limit.
  case e.violation.kind
  of svkLimit:
    e.violation.limit == lkMemoryBytes
  else:
    false

template assertBounded*(T: typedesc, body: string, limits: Limits) =
  ## Decodes ``body`` as ``T`` three times and asserts the bound (the peak
  ## requested is at most the peak charged plus the allowance), the
  ## refusal (at half the peak charge the decode is the memory limit and
  ## never requested more than that budget plus the allowance) and the
  ## exactness (a budget equal to the peak charge passes; one octet less
  ## is the memory limit). Each row's numbers are echoed.
  block:
    let text = body
    let given = limits

    shimMark()
    let wholeBase = shimLive()
    let whole = decodeBody[T](text, given)
    let requested = shimPeak() - wholeBase
    doAssert whole.isOk, $T & ": " & $whole.error().violation.kind
    let peakCharged = whole.get().peakCharged
    echo "ROW " & $T & " bound: requested=" & $requested & " peakCharged=" & $peakCharged &
      " charged=" & $whole.get().charged
    doAssert requested <= peakCharged + allowanceOctets,
      $T & ": requested " & $requested & " > peakCharged " & $peakCharged & " + " &
        $allowanceOctets

    let half = max(peakCharged div 2, 1)
    let halfLimits = given.withMemory(half)
    shimMark()
    let refusedBase = shimLive()
    let refused = decodeBody[T](text, halfLimits)
    let refusedPeak = shimPeak() - refusedBase
    echo "ROW ", $T, " refusal: budget=", half, " requested=", refusedPeak
    doAssert refused.isErr and refused.error().isMemoryLimit, $T & ": not refused"
    doAssert refusedPeak <= half + allowanceOctets,
      $T & ": requested " & $refusedPeak & " > budget " & $half & " + " &
        $allowanceOctets

    let exact = decodeBody[T](text, given.withMemory(peakCharged))
    doAssert exact.isOk, $T & ": refused at its own peak charge"
    let under = decodeBody[T](text, given.withMemory(peakCharged - 1))
    doAssert under.isErr and under.error().isMemoryLimit,
      $T & ": not refused one octet under its peak charge"
    echo "ROW ", $T, " exactness: ok at ", peakCharged, ", refused at ", peakCharged - 1
