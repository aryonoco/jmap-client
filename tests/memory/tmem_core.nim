# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The core readers stay inside the budget: what their smart constructors
## copy is charged before the call, and a value a constructor refuses is
## charged before the refusal is built.

import std/strutils

import jmap_client/internal/types/envelope
import jmap_client/internal/types/errors
import jmap_client/internal/types/framework
import jmap_client/internal/types/primitives

import ./mbounded
import ../mtestblock

type Cond = object ## A filter condition for these rows.
  value*: int64

proc readValue(r: var JmapReader, v: var Cond) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member name is its wire name.
  r.readRecord(v)

func listOf(
    count: int, item: proc(i: int): string {.noSideEffect, raises: [].}
): string =
  ## A JSON array of ``count`` items.
  result = "["
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add item(i)
  result.add ']'

func anId(i: int): string =
  ## An id with an escape in it.
  "\"id-\\u0041-" & $i & "\""

func aMethodError(i: int): string =
  ## A method error with unknown members.
  """{"type":"serverFail","description":"d""" & $i & """","vendor":{"n":[1,2,3]},"x":"""" &
    'x'.repeat(i mod 50) & "\"}"

func aSetError(i: int): string =
  ## A set error of one of several arms.
  case i mod 5
  of 0:
    """{"type":"invalidProperties","properties":["a","b","c"],"x":1}"""
  of 1:
    """{"type":"blobNotFound","notFound":["b1","b2"]}"""
  of 2:
    """{"type":"alreadyExists","existingId":"e""" & $i & "\"}"
  of 3:
    """{"type":"tooLarge","maxSize":10,"properties":["p"]}"""
  else:
    """{"type":"forbidden","description":"no","extra":{"k":"v"}}"""

func aComparator(i: int): string =
  ## A comparator with a collation the constructor keeps.
  """{"property":"p""" & $i & """","isAscending":true,"collation":"i;x-""" & $i & "\"}"

func aReference(i: int): string =
  ## A result reference.
  """{"resultOf":"c""" & $i & """","name":"Email/query","path":"/ids"}"""

func aFilter(i: int): string =
  ## An operator node over two leaves and a negation.
  """{"operator":"AND","conditions":[{"value":""" & $i &
    """},{"operator":"NOT","conditions":[{"value":1}]}]}"""

func aRequestError(i: int): string =
  ## Problem details with every member.
  """{"type":"urn:ietf:params:jmap:error:limit","status":400,"title":"t","detail":"d""" &
    $i & """","limit":"maxSizeRequest","x":[]}"""

testCase coreReadersAreBounded:
  let limits = defaultLimits()
  assertBounded(seq[Id], listOf(20_000, anId), limits)
  assertBounded(seq[MethodError], listOf(5_000, aMethodError), limits)
  assertBounded(seq[SetError], listOf(5_000, aSetError), limits)
  assertBounded(seq[Comparator], listOf(5_000, aComparator), limits)
  assertBounded(seq[ResultReference], listOf(5_000, aReference), limits)
  assertBounded(seq[Filter[Cond]], listOf(2_000, aFilter), limits)
  assertBounded(seq[RequestError], listOf(5_000, aRequestError), limits)

proc refusedAt(body: string, budget: int): DecodeError =
  ## The failure of decoding ``body`` as an ``Id`` under ``budget``.
  let made = decodeBody[Id](body, defaultLimits().withMemory(budget))
  doAssert made.isErr
  made.error()

testCase refusedValueIsCharged:
  ## A million-octet id is refused by its constructor, and the refusal holds
  ## the whole value. At the least budget that lets the constructor run, the
  ## decode still requests no more than that budget and the allowance.
  let body = "\"" & 'a'.repeat(1_000_000) & "\""
  doAssert refusedAt(body, 100_000_000).violation.kind == svkFieldParserFailed
  var low = 0
  var high = 100_000_000
  while low + 1 < high:
    let mid = (low + high) div 2
    if refusedAt(body, mid).violation.kind == svkFieldParserFailed:
      high = mid
    else:
      low = mid
  shimMark()
  let base = shimLive()
  let refused = refusedAt(body, high)
  let requested = shimPeak() - base
  echo "ROW refused Id: budget=", high, " requested=", requested
  doAssert refused.violation.kind == svkFieldParserFailed
  doAssert requested <= high + allowanceOctets,
    "requested " & $requested & " > budget " & $high & " + " & $allowanceOctets

type LongNamed = object ## A holder whose referencable member has a long name.
  ids*: Referencable[int64]

const longName = 'n'.repeat(200_000)

proc readValue(
    r: var JmapReader, v: var LongNamed
) {.raises: [IOError, JmapReadError].} =
  ## The pair ``longName`` and ``#longName``.
  r.readReferencable(longName, v.ids)

testCase referenceNamesAreCharged:
  ## The reference's name and the refusal naming both forms are charged
  ## before they are built: at every budget the decode of an object holding
  ## neither form requests no more than that budget and the allowance.
  for budget in [1_000, 150_000, 300_000, 500_000, 700_000, 900_000, 2_000_000]:
    shimMark()
    let base = shimLive()
    let made = decodeBody[LongNamed]("{\"x\":1}", defaultLimits().withMemory(budget))
    let requested = shimPeak() - base
    echo "ROW missing reference: budget=", budget, " requested=", requested
    doAssert made.isErr
    doAssert requested <= budget + allowanceOctets,
      "requested " & $requested & " > budget " & $budget & " + " & $allowanceOctets
  let whole = decodeBody[LongNamed]("{\"x\":1}", defaultLimits())
  doAssert whole.error().violation.kind == svkMissingField
