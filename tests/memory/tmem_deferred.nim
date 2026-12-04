# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The envelope keeps a span for each invocation's arguments and copies
## nothing of them: decoding a response whose one invocation carries a
## kilobyte of arguments requests exactly as many octets as one whose
## invocation carries a megabyte. The body itself is moved into the
## response, so neither run copies it.

import results

import jmap_client/internal/types/envelope

import ./mbounded
import ../mtestblock

proc bodyWith(argumentOctets: int): string =
  ## A response with one invocation whose arguments hold a string member of
  ## ``argumentOctets`` octets.
  var filler = newString(argumentOctets)
  for i in 0 ..< filler.len:
    filler[i] = 'x'
  "{\"methodResponses\":[[\"Core/echo\",{\"pad\":\"" & filler &
    "\"},\"c0\"]],\"sessionState\":\"s\"}"

proc requestedBy(argumentOctets: int): int =
  ## Octets the allocator saw requested at the peak of one decode, the body
  ## excluded: it is built before the mark and moved in.
  var body = bodyWith(argumentOctets)
  shimMark()
  let base = shimLive()
  let r = decodeResponse(move(body), defaultLimits())
  let requested = shimPeak() - base
  doAssert r.isOk, $r.error().violation.kind
  doAssert r.get().methodResponses.len == 1
  echo "ROW arguments=" & $argumentOctets & " requested=" & $requested
  requested

testCase argumentsAreNotCopied:
  let small = requestedBy(1_000)
  let large = requestedBy(1_000_000)
  doAssert small == large, "1 KB: " & $small & ", 1 MB: " & $large
