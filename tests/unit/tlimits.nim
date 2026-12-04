# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Unit tests for ``Limits``: the defaults, the derived fields, the refusal of
## an unlimited value, the stack rule and the overflow guard.

import results

import jmap_client/internal/types/limits
import jmap_client/internal/types/validation

import ../mtestblock

testCase defaults:
  let l = defaultLimits()
  doAssert l.maxResponseBytes == 50_000_000
  doAssert l.maxDepth == 300
  doAssert l.maxStringBytes == 50_000_000
  doAssert l.maxListLength == 1_000_000
  doAssert l.maxMemoryBytes == 200_000_000
  doAssert l.value(lkDepth) == 300

testCase noArgumentsAreTheDefaults:
  # The five defaults are written in both constructors; they must agree.
  doAssert parseLimits().get() == defaultLimits()

testCase derivedFollowTheCap:
  let l = parseLimits(maxResponseBytes = 1000).get()
  doAssert l.maxStringBytes == 1000 and l.maxMemoryBytes == 4000

testCase explicitOverridesDerived:
  let l = parseLimits(
      maxResponseBytes = 1000,
      maxStringBytes = Opt.some(10),
      maxMemoryBytes = Opt.some(77),
    )
    .get()
  doAssert l.maxStringBytes == 10 and l.maxMemoryBytes == 77

testCase valueMatchesAccessors:
  let l = defaultLimits()
  doAssert l.value(lkResponseBytes) == l.maxResponseBytes
  doAssert l.value(lkDepth) == l.maxDepth
  doAssert l.value(lkStringBytes) == l.maxStringBytes
  doAssert l.value(lkListLength) == l.maxListLength
  doAssert l.value(lkMemoryBytes) == l.maxMemoryBytes

testCase kindNamesAreFieldNames:
  doAssert $lkResponseBytes == "maxResponseBytes"
  doAssert $lkDepth == "maxDepth"
  doAssert $lkStringBytes == "maxStringBytes"
  doAssert $lkListLength == "maxListLength"
  doAssert $lkMemoryBytes == "maxMemoryBytes"

testCase noUnlimited:
  doAssert parseLimits(maxResponseBytes = 0).isErr
  doAssert parseLimits(maxDepth = 0).isErr
  doAssert parseLimits(maxListLength = 0).isErr
  doAssert parseLimits(maxStringBytes = Opt.some(0)).isErr
  doAssert parseLimits(maxMemoryBytes = Opt.some(-1)).isErr

testCase refusalNamesTheField:
  let r = parseLimits(maxDepth = 0)
  doAssert r.isErr
  doAssert r.error.typeName == "Limits"

testCase stackRule:
  doAssert parseLimits(maxDepth = 880).isOk
  doAssert parseLimits(maxDepth = 881).isErr
  doAssert maxDepthCeiling == 880
  doAssert 2 * maxDepthCeiling + 25 <= 2000 - 200

testCase noOverflow:
  doAssert parseLimits(maxResponseBytes = int.high).isErr # 4 x cap must fit
  doAssert parseLimits(maxResponseBytes = int.high div 4).isOk
  doAssert parseLimits(maxResponseBytes = int.high div 4 + 1).isErr
