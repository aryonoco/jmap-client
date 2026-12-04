# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## A method result decoded record by record stays inside its budget: the
## first read, every record, every failed record's report and the failure
## list itself are charged before they are allocated. Swept over budgets
## from far too small to ample, the allocator never sees more than the
## budget and the fixed allowance, whether the call passes or is refused.

import results

import jmap_client/internal/mail/decode_mail
import jmap_client/internal/mail/email
import jmap_client/internal/mail/mailbox
import jmap_client/internal/protocol/methods

import ./mbounded
import ../mbulk
import ../mtestblock

testCase emailGetSweep:
  const count = 2_000
  let body =
    "{\"accountId\":\"a\",\"state\":\"s\",\"list\":" &
    realisticEmailsJson(count, brokenEvery = 10) & ",\"notFound\":[\"nope\"]}"
  let whole = Span(a: 0, b: body.len)
  var passed = 0
  var refused = 0
  for step in 0 .. 7:
    let budget = (body.len div 16) shl step
    let limits = withMemory(defaultLimits(), budget)
    shimMark()
    let base = shimLive()
    let r = decodeMethod(GetResponse[Email], body, whole, limits)
    let requested = shimPeak() - base
    echo "ROW Email/get budget=" & $budget & " requested=" & $requested & " ok=" &
      $r.isOk
    doAssert requested <= budget + allowanceOctets,
      "budget " & $budget & " requested " & $requested
    if r.isOk:
      let g = r.get()
      doAssert g.list.len == count - count div 10 and g.failures.len == count div 10
      doAssert g.notFound.len == 1
      inc passed
    else:
      doAssert isMemoryLimit(r.error()), $r.error().violation.kind
      inc refused
  doAssert passed > 0 and refused > 0, $passed & " passed, " & $refused & " refused"

testCase largeNotFoundSweep:
  # The reconciled ``notFound`` is a second list beside the one the first
  # read holds, so it too is charged before it is allocated.
  const ids = 50_000
  var missing = ""
  for i in 0 ..< ids:
    if i > 0:
      missing.add ','
    missing.add "\"n" & $i & "\""
  let body =
    "{\"accountId\":\"a\",\"state\":\"s\",\"list\":" & realisticEmailsJson(2) &
    ",\"notFound\":[" & missing & "]}"
  let whole = Span(a: 0, b: body.len)
  var passed = 0
  var refused = 0
  for step in 0 .. 40:
    let budget = body.len + step * (body.len div 8)
    let limits = withMemory(defaultLimits(), budget)
    shimMark()
    let base = shimLive()
    let r = decodeMethod(GetResponse[Email], body, whole, limits)
    let requested = shimPeak() - base
    echo "ROW notFound budget=" & $budget & " requested=" & $requested & " ok=" & $r.isOk
    doAssert requested <= budget + allowanceOctets,
      "budget " & $budget & " requested " & $requested
    if r.isOk:
      doAssert r.get().notFound.len == ids
      inc passed
    else:
      doAssert isMemoryLimit(r.error()), $r.error().violation.kind
      inc refused
  doAssert passed > 0 and refused > 0, $passed & " passed, " & $refused & " refused"

testCase wireMapIteratesWithoutCopy:
  # A wire key is as long as a string may be; walking a map must not copy it.
  let m = toWireMap([(newString(1_000_000), 1), ("b", 2)])
  shimMark()
  let base = shimLive()
  var seen = 0
  for k, v in m.pairs:
    seen += k.len + v
  for k in m.keys:
    seen += k.len
  for v in m.values:
    seen += v
  let requested = shimPeak() - base
  doAssert seen == 2_000_008, $seen
  doAssert requested == 0, "iterating requested " & $requested

proc longKeysSetBody(keys, keyLen: int): string =
  ## A ``/set`` result whose ``created`` map is ``keys`` records, each under
  ## a key of ``keyLen`` octets, the last record broken. A creation id has no
  ## length cap, so only the budget bounds its copies.
  result = "{\"accountId\":\"a\",\"newState\":\"s\",\"created\":{"
  for i in 0 ..< keys:
    if i > 0:
      result.add ','
    result.add "\"k" & $i
    for _ in 0 ..< keyLen:
      result.add 'k'
    result.add "\":"
    result.add(
      if i == keys - 1:
        "{\"id\":7}"
      else:
        "{\"id\":\"m" & $i & "\"}"
    )
  result.add "}}"

testCase longCreationIdsSweep:
  # Every copy of a wire key (the iteration of the map, the spans beside it,
  # an item failure's position, a refusal's path) is charged before it is
  # allocated, so long keys cannot carry the call past its budget.
  const keys = 5
  const keyLen = 1_000_000
  let body = longKeysSetBody(keys, keyLen)
  let whole = Span(a: 0, b: body.len)
  var passed = 0
  var refused = 0
  for step in 0 .. 20:
    let budget = (body.len div 4) * step + 1_000
    let limits = withMemory(defaultLimits(), budget)
    shimMark()
    let base = shimLive()
    let r =
      decodeMethod(SetResponse[MailboxCreatedItem, PartialMailbox], body, whole, limits)
    let requested = shimPeak() - base
    echo "ROW created keys budget=" & $budget & " requested=" & $requested & " ok=" &
      $r.isOk
    doAssert requested <= budget + allowanceOctets,
      "budget " & $budget & " requested " & $requested
    if r.isOk:
      doAssert r.get().createResults.len == keys - 1
      doAssert r.get().failures.len == 1
      inc passed
    else:
      doAssert isMemoryLimit(r.error()), $r.error().violation.kind
      inc refused
  doAssert passed > 0 and refused > 0, $passed & " passed, " & $refused & " refused"
