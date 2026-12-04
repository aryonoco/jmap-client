# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Integers are read by the reader from the lexer's token: a fraction or an
## exponent is a number of the wrong kind, never silently truncated, and a
## value past the 64-bit range is an error, never a Defect.

import std/strutils

import results

import jmap_client/internal/serialisation/serde

import ../mdecode
import ../mtestblock

testCase fractionAndExponentAreWrongKind:
  for body in ["[1e2]", "[1.0]", "[1E2]", "[-0.5]", "[.5]"]:
    let v = seq[int64].fromWireText(body).error().violation
    case v.kind
    of svkWrongKind:
      doAssert v.expectedKind == jkInteger and v.actualKind == jkNumber, body
    else:
      doAssert false, body & ": " & $v.kind

testCase leadingZeros:
  doAssert seq[int64].fromWireText("[01]").get() == @[1'i64]

testCase negativeZero:
  doAssert seq[int64].fromWireText("[-0]").get() == @[0'i64]

testCase pastTwoToTheFiftyThree:
  doAssert seq[int64].fromWireText("[9007199254740993]").get() == @[
    9007199254740993'i64
  ]

testCase int64Bounds:
  doAssert seq[int64].fromWireText("[9223372036854775807]").get() == @[int64.high]
  doAssert seq[int64].fromWireText("[-9223372036854775808]").get() == @[int64.low]

testCase outOfRange:
  for body in [
    "[9223372036854775808]",
    "[-9223372036854775809]",
    "[18446744073709551616]",
    "[" & repeat('9', 40) & "]",
  ]:
    doAssert seq[int64].fromWireText(body).isErr, body

testCase pathNamesTheElement:
  doAssert $seq[int64].fromWireText("[1,2,1.5]").error().violation.path == "/2"
