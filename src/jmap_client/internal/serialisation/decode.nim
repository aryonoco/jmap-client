# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The doors to the typed reader (Layer 2). Pure functions: nim-serialization
## wraps the read in its own effect block, because a memory input reads
## nothing but the octets it was given. A failure leaves the reader as one
## exception type of ours and is turned here into a ``DecodeError``.
##
## The reader modules are re-exported, because a generic door resolves the
## reader of ``T`` where it is instantiated.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ../types/envelope
import ../types/limits
import ../types/span
import ./serde
import ./read_core
import ./read_primitives
import ./read_framework
import ./read_field_echo
import ./read_errors
import ./read_envelope
import ./read_session

export
  read_core, read_primitives, read_framework, read_field_echo, read_errors,
  read_envelope, read_session

const byteOrderMark = "\xEF\xBB\xBF"

func syntaxError(detail: string, offset: int): DecodeError =
  ## A failure the reader did not describe, or a slice that holds no value.
  DecodeError(
    violation: SerdeViolation(
      kind: svkSyntax, path: JsonPath(rawValue: @[]), syntaxDetail: detail
    ),
    offset: offset,
  )

func memoryError(limits: Limits): DecodeError =
  ## A budget that was spent before the call began.
  DecodeError(
    violation: SerdeViolation(
      kind: svkLimit,
      path: JsonPath(rawValue: @[]),
      limit: lkMemoryBytes,
      configured: limits.maxMemoryBytes,
    ),
    offset: -1,
  )

func decodeRange[T](
    body: openArray[char],
    first, last: int,
    limits: Limits,
    budget: int,
    slice: SliceOrigin,
): Result[Decoded[T], DecodeError] =
  ## ``body[first .. last]``, with offsets reported in the whole of ``body``.
  ## The caller has checked the range.
  if last < first:
    # Refused before the view is taken: the view of an empty string starts
    # at its nil data pointer, and the offset added to it is then undefined
    # behaviour in C, even when it is zero.
    return err(syntaxError("no value", first))
  let ctx = ReadContext(limits: limits, budget: budget, baseOffset: first, slice: slice)
  try:
    # Bound before `ok`: Nim 2.2.14 leaks a raising call's in-place result.
    let decoded = JmapJson.decode(body.toOpenArray(first, last), Decoded[T], ctx)
    ok(decoded)
  except JmapReadError as e:
    # Moved, not copied: the violation was charged once, when it was built.
    err(DecodeError(violation: move(e.violation), offset: e.offset))
  except SerializationError as e:
    err(syntaxError(e.msg, -1))

func valueStart*(body: openArray[char]): int =
  ## Where the value begins: after a UTF-8 byte-order mark, if one leads.
  if body.len < byteOrderMark.len:
    return 0
  for i, c in byteOrderMark:
    if body[i] != c:
      return 0
  byteOrderMark.len

func decodeBody*[T](
    body: openArray[char], limits: Limits
): Result[Decoded[T], DecodeError] =
  ## One value of ``T`` filling the whole body; a byte-order mark before it
  ## is dropped, and only white space and comments may follow it.
  decodeRange[T](
    body, valueStart(body), body.len - 1, limits, limits.maxMemoryBytes, soCaller
  )

func decodeSpan[T](
    body: openArray[char], span: Span, limits: Limits, budget: int, slice: SliceOrigin
): Result[Decoded[T], DecodeError] =
  ## The range and the budget checked, then the read.
  if span.a < 0 or span.b > body.len or span.a >= span.b:
    return err(syntaxError("empty or out-of-range span", -1))
  if budget < 0:
    return err(memoryError(limits))
  decodeRange[T](body, span.a, span.b - 1, limits, budget, slice)

func decodeSliceWithin*[T](
    body: openArray[char], span: Span, limits: Limits, budget: int
): Result[Decoded[T], DecodeError] =
  ## As ``decodeSlice``, with ``budget`` octets in place of
  ## ``maxMemoryBytes``.
  decodeSpan[T](body, span, limits, budget, soCaller)

func decodeScannedWithin*[T](
    body: openArray[char], span: Span, limits: Limits, budget: int
): Result[Decoded[T], DecodeError] =
  ## As ``decodeSliceWithin``, for a span the scanner delimited while a
  ## door read the body around it; only the doors call it. The span then
  ## holds exactly one value, because the scanner stops where the first
  ## ends, so the pass that looks for a second one is skipped: on a list of
  ## entities it would scan every entity twice. Nothing else is trusted:
  ## the lexer still reads every octet, the end is still checked, and every
  ## allocation is still charged first. A span from anywhere else must go
  ## through ``decodeSliceWithin``.
  decodeSpan[T](body, span, limits, budget, soScanner)

func decodeSlice*[T](
    body: openArray[char], span: Span, limits: Limits
): Result[Decoded[T], DecodeError] =
  ## One value of ``T`` filling ``body[span.a ..< span.b]``, with offsets in
  ## the whole body.
  decodeSliceWithin[T](body, span, limits, limits.maxMemoryBytes)

func decodeResponse*(body: sink string, limits: Limits): Result[Response, DecodeError] =
  ## The response envelope (RFC 8620 §3.4). The body is moved into the
  ## response with one span per invocation's arguments; no argument is
  ## decoded, or copied, until a handle asks for it.
  var envelope = ?decodeBody[ResponseEnvelope](body, limits)
  let response = initResponse(
    move(body),
    move(envelope.value.methodResponses),
    move(envelope.value.createdIds),
    envelope.value.sessionState,
  )
  ok(response)
