# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The response-size cap holds for every transport: the classifier refuses a
## body longer than the client's ``maxResponseBytes`` before parsing it, and
## the built-in transport's own refusal reaches the caller as the same
## ``jeLimit``.

{.push raises: [].}

import std/strutils

import results

import jmap_client
import jmap_client/internal/types/errors

import ../mtestblock
import ../mtransport

proc paddedSession(total: int): string =
  ## The default session JSON padded with trailing whitespace (still one JSON
  ## value) to exactly ``total`` octets.
  let session = makeDefaultSessionJson()
  doAssert session.len <= total, "session JSON is " & $session.len & " octets"
  session & repeat(' ', total - session.len)

proc newBodyTransport(body: string, transportCap = 0): Transport =
  ## A custom transport serving ``body`` as a 200 ``application/json``
  ## response. A non-zero ``transportCap`` makes it refuse longer bodies
  ## itself, as the built-in transport does.
  let served = body
  let cap = transportCap
  let sendImpl: SendProc = proc(
      req: HttpRequest
  ): Result[HttpResponse, TransportError] {.closure, raises: [].} =
    discard req
    ?enforceBodySizeLimit(cap, served)
    ok(HttpResponse(statusCode: 200, contentType: "application/json", body: served))
  let closeImpl: CloseProc = proc() {.closure, raises: [].} =
    discard
  newTransport(sendImpl, closeImpl).get()

proc clientServing(body: string, maxResponseBytes: int, transportCap = 0): JmapClient =
  ## A client over ``newBodyTransport`` whose limits cap the body at
  ## ``maxResponseBytes``. The memory budget is the default's, not four
  ## times this small cap: the session is decoded now, and these rows are
  ## about the cap alone.
  initJmapClient(
    directEndpoint("https://example.com/jmap").get(),
    bearerCredential("test-token").get(),
    newBodyTransport(body, transportCap),
    parseLimits(
      maxResponseBytes = maxResponseBytes,
      maxMemoryBytes = Opt.some(defaultLimits().maxMemoryBytes),
    )
      .get(),
  )
    .get()

testCase customTransportAtTheCapPasses:
  let client = clientServing(paddedSession(1000), 1000)
  doAssert client.limits.maxResponseBytes == 1000
  doAssert client.fetchSession().isOk

testCase customTransportOverTheCap:
  let client = clientServing(paddedSession(1001), 1000)
  let e = client.fetchSession().error()
  doAssert e.kind == jeLimit
  doAssert e.limit.limit == lkResponseBytes and e.limit.configured == 1000

testCase builtInTransportKindMapsToLimit:
  let te = sizeLimitExceeded("response body", 1001, 1000)
  doAssert te.kind == tekResponseTooLarge and te.limitBytes == 1000
  let e = toJmapError(te)
  doAssert e.kind == jeLimit
  doAssert e.limit.limit == lkResponseBytes and e.limit.configured == 1000

testCase theSmallerCapWins:
  # Refused before anything parses it, so the body need not be a session.
  let client = clientServing(repeat(' ', 600), 1000, transportCap = 500)
  doAssert client.fetchSession().error().limit.configured == 500

testCase defaultClientCarriesDefaultLimits:
  let client = initJmapClient(
      directEndpoint("https://example.com/jmap").get(),
      bearerCredential("test-token").get(),
    )
    .get()
  doAssert client.limits.maxResponseBytes == defaultLimits().maxResponseBytes
