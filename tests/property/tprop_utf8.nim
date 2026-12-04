# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Property test: ``isStrictUtf8`` agrees with a reference written here as a
## decode loop over code points that refuses surrogates, overlong forms and
## values above U+10FFFF.

import std/random

import jmap_client/internal/types/utf8

import ../mproperty
import ../mtestblock

type Lead = object ## What the first octet of a sequence announces.
  need*: int ## continuation octets to follow, or -1 for an impossible lead
  cp*: int ## the bits the lead itself carries
  floor*: int ## the smallest value that needs this many octets

func classify(b0: int): Lead =
  ## Reads the announced length off the lead octet.
  if b0 < 0x80:
    Lead(need: 0, cp: b0, floor: 0)
  elif b0 in 0xC0 .. 0xDF:
    Lead(need: 1, cp: b0 and 0x1F, floor: 0x80)
  elif b0 in 0xE0 .. 0xEF:
    Lead(need: 2, cp: b0 and 0x0F, floor: 0x800)
  elif b0 in 0xF0 .. 0xF7:
    Lead(need: 3, cp: b0 and 0x07, floor: 0x10000)
  else:
    Lead(need: -1, cp: 0, floor: 0)

func isScalar(cp, floor: int): bool =
  ## Not overlong, not a surrogate, not above U+10FFFF.
  cp >= floor and cp <= 0x10FFFF and cp notin 0xD800 .. 0xDFFF

func isContinuation(b: int): bool =
  ## ``10xxxxxx``.
  (b and 0xC0) == 0x80

func decodeAt(s: string, i: int, l: Lead, width: var int): bool =
  ## Decodes the code point at ``i``; false when it is truncated, has a bad
  ## continuation octet, or is not a scalar value in its shortest form.
  if l.need < 0 or i + l.need >= s.len:
    return false
  var cp = l.cp
  for k in 1 .. l.need:
    if not isContinuation(ord(s[i + k])):
      return false
    cp = (cp shl 6) or (ord(s[i + k]) and 0x3F)
  width = l.need + 1
  isScalar(cp, l.floor)

func referenceStrict(s: string): bool =
  ## A decode loop over code points, independent of the code under test.
  var i = 0
  while i < s.len:
    var width = 0
    if not decodeAt(s, i, classify(ord(s[i])), width):
      return false
    i += width
  true

proc genOctets(rng: var Rand): string =
  ## Biased towards the lead and continuation ranges so well-formed and
  ## near-miss input both turn up often.
  const interesting = [
    0x00, 0x41, 0x7F, 0x80, 0xBF, 0xC0, 0xC1, 0xC2, 0xDF, 0xE0, 0xED, 0xEF, 0xF0, 0xF4,
    0xF5, 0xFF, 0x9F, 0xA0, 0x8F, 0x90,
  ]
  let n = rng.rand(0 .. 8)
  result = newString(n)
  for i in 0 ..< n:
    result[i] =
      if rng.rand(1) == 0:
        char(interesting[rng.rand(interesting.high)])
      else:
        char(rng.rand(255))

func continuationsFor(cp: int): int =
  ## How many octets follow the lead in the shortest form.
  if cp < 0x80:
    0
  elif cp < 0x800:
    1
  elif cp < 0x10000:
    2
  else:
    3

func encode(cp: int): string =
  ## The shortest UTF-8 form of a scalar value.
  const leads = [0x00, 0xC0, 0xE0, 0xF0]
  let n = continuationsFor(cp)
  result = $char(leads[n] or (cp shr (6 * n)))
  for k in countdown(n - 1, 0):
    result.add char(0x80 or ((cp shr (6 * k)) and 0x3F))

proc genScalar(rng: var Rand): int =
  ## A scalar value: any code point outside the surrogate block.
  let cp = rng.rand(0 .. 0x10FFFF)
  if cp in 0xD800 .. 0xDFFF: 0x41 else: cp

testCase propMatchesReference:
  checkPropertyN "isStrictUtf8 equals the reference decoder", 20000:
    let s = rng.genOctets()
    lastInput = s
    doAssert isStrictUtf8(s) == referenceStrict(s), "disagree on " & $s.len & " octets"

testCase propWellFormedFromCodePoints:
  checkProperty "every scalar value encodes to accepted text":
    var s = ""
    for _ in 0 .. rng.rand(0 .. 5):
      s.add encode(rng.genScalar())
    doAssert isStrictUtf8(s)
