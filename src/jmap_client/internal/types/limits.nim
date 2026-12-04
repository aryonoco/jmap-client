# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The decoder's limits (Layer 1). One sealed value built by one smart
## constructor. Every field is a positive count: there is no "unlimited"
## value, and a caller who wants none passes a large number.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ./validation

const maxDepthCeiling* = 880
  ## Typed records cost up to two Nim frames per JSON nesting level and the
  ## fixed cost is under 25 frames, so ``2 * maxDepth + 25`` must leave 200 of
  ## the 2,000 frames Nim allows in a debug build.

type LimitKind* = enum
  ## Which limit was met. The enum value is the name of the field.
  lkResponseBytes = "maxResponseBytes"
  lkDepth = "maxDepth"
  lkStringBytes = "maxStringBytes"
  lkListLength = "maxListLength"
  lkMemoryBytes = "maxMemoryBytes"

type Limits* {.ruleOff: "objects".} = object
  ## Sealed Pattern-A object; the fields are module-private and read through
  ## accessors named as ``LimitKind``'s strings.
  ##
  ## The memory budget bounds what a decode holds, which is many times what
  ## it reads: a session costs fifteen to nineteen times its octets, a
  ## ``/set`` result over six, a ``/get`` of id-only emails about fifty. The
  ## derived budget, four times the response cap, leaves room for that only
  ## while the cap sits far above the bodies actually received.
  rawMaxResponseBytes: int
  rawMaxDepth: int
  rawMaxStringBytes: int
  rawMaxListLength: int
  rawMaxMemoryBytes: int

func maxResponseBytes*(l: Limits): int =
  ## Bound on the body.
  l.rawMaxResponseBytes

func maxDepth*(l: Limits): int =
  ## Bound on the JSON nesting levels of a typed value.
  l.rawMaxDepth

func maxStringBytes*(l: Limits): int =
  ## Bound on one string.
  l.rawMaxStringBytes

func maxListLength*(l: Limits): int =
  ## Bound on the elements of one array and the members of one object.
  l.rawMaxListLength

func maxMemoryBytes*(l: Limits): int =
  ## Bound on the octets requested from the allocator by one decode call.
  l.rawMaxMemoryBytes

func value*(l: Limits, k: LimitKind): int =
  ## The configured value of one limit, for reporting which one was met.
  case k
  of lkResponseBytes: l.rawMaxResponseBytes
  of lkDepth: l.rawMaxDepth
  of lkStringBytes: l.rawMaxStringBytes
  of lkListLength: l.rawMaxListLength
  of lkMemoryBytes: l.rawMaxMemoryBytes

func refuse(k: LimitKind, reason: string, v: int): ValidationError =
  ## The one shape of refusal: which field, why, and the value offered.
  validationError("Limits", $k & " " & reason, $v)

func checkPositive(k: LimitKind, v: int): Result[int, ValidationError] =
  ## Rejects zero and negatives: a limit that cannot be met is not a limit.
  if v < 1:
    return err(refuse(k, "must be positive", v))
  ok(v)

func checkDepth(v: int): Result[int, ValidationError] =
  ## Positive, and within the stack rule.
  let depth = ?checkPositive(lkDepth, v)
  if depth > maxDepthCeiling:
    return err(refuse(lkDepth, "must not exceed " & $maxDepthCeiling, depth))
  ok(depth)

func resolveMemory(response: int, memory: Opt[int]): Result[int, ValidationError] =
  ## An explicit budget is taken as given; otherwise it is four times the
  ## response cap, which must therefore fit an ``int``.
  for explicit in memory:
    return checkPositive(lkMemoryBytes, explicit)
  if response > int.high div 4:
    return
      err(refuse(lkResponseBytes, "is too large to derive maxMemoryBytes", response))
  ok(4 * response)

func parseLimits*(
    maxResponseBytes = 50_000_000,
    maxDepth = 300,
    maxListLength = 1_000_000,
    maxStringBytes = Opt.none(int),
    maxMemoryBytes = Opt.none(int),
): Result[Limits, ValidationError] =
  ## ``maxStringBytes`` defaults to ``maxResponseBytes`` and ``maxMemoryBytes``
  ## to four times it; the derived values follow an overridden cap. A depth
  ## above ``maxDepthCeiling`` is refused, and so is a cap whose fourfold
  ## would not fit an ``int``.
  ##
  ## A cap lowered near the size of real responses lowers the budget with
  ## it, below what decoding them costs (see ``Limits``): a cap of twice a
  ## session's size refuses that session with the memory limit. Raise
  ## ``maxMemoryBytes`` explicitly with the cap, to some twenty times the
  ## largest body expected, to keep those responses.
  let response = ?checkPositive(lkResponseBytes, maxResponseBytes)
  ok(
    Limits(
      rawMaxResponseBytes: response,
      rawMaxDepth: ?checkDepth(maxDepth),
      rawMaxStringBytes: ?checkPositive(lkStringBytes, maxStringBytes.get(response)),
      rawMaxListLength: ?checkPositive(lkListLength, maxListLength),
      rawMaxMemoryBytes: ?resolveMemory(response, maxMemoryBytes),
    )
  )

func defaultLimits*(): Limits =
  ## The defaults; they satisfy every rule of ``parseLimits``.
  Limits(
    rawMaxResponseBytes: 50_000_000,
    rawMaxDepth: 300,
    rawMaxStringBytes: 50_000_000,
    rawMaxListLength: 1_000_000,
    rawMaxMemoryBytes: 200_000_000,
  )
