# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The structural scanner allocates nothing, however large its input: the
## reader measures and counts with it before charging, so a scanner that
## allocated would be memory the budget never saw.

import std/strutils

import results

import jmap_client/internal/serialisation/scan

import ../mmemshim
import ../mtestblock

func fixture(): string =
  ## About a megabyte of one JSON value: records holding strings with
  ## escapes and brackets, numbers, nested lists, and comments.
  result = "["
  var i = 0
  while result.len < 1_000_000:
    if i > 0:
      result.add ','
    result.add """{"id":"m""" & $i &
      """","s":"a \"quoted\" ]} and \\ é","n":[1,-2.5e3,[true,null,{}]],""" &
      """/* a comment ] */"k":{"x":[[],[[]]]}}"""
    inc i
  result.add ']'

testCase scannerRequestsNothing:
  let text = fixture()
  doAssert text.len >= 1_000_000
  let long = "\"" & repeat('q', 1_000_000) & "\""
  let calls = shimCalls()
  let stop = valueEnd(text, 0)
  let items = countItems(text, 0)
  let size = stringLen(long, 0)
  doAssert shimCalls() == calls, $(shimCalls() - calls) & " calls"
  doAssert stop.get() == text.len
  doAssert items.get() > 1_000
  doAssert size.get() == 1_000_000
