# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The unknown members of an error object are kept as the server sent them:
## for each, in wire order, the octets from the opening quote of its name to
## the end of its value, joined by commas inside one pair of braces.

import std/strutils

import results

import jmap_client/internal/types/errors

import ../mdecode

block extrasAreTheServersOctets:
  let e = MethodError
    .fromWireText("""{"type":"serverFail", "x" : {"a":[1,2,]},/*c*/"n":07}""")
    .get()
  doAssert e.extras.get().text == """{"x" : {"a":[1,2,]},"n":07}"""

block noUnknownMembersNoExtras:
  doAssert MethodError.fromWireText("""{"type":"serverFail"}""").get().extras.isNone

block extrasAreCharged:
  let big = """{"type":"serverFail","x":"""" & 'a'.repeat(10_000) & """"}"""
  let lim = parseLimits(maxMemoryBytes = Opt.some(5_000)).get()
  let e = MethodError.fromWireText(big, lim).error()
  doAssert e.violation.kind == svkLimit and e.violation.limit == lkMemoryBytes
