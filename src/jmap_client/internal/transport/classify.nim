# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## HTTP-response classification for JMAP. Pure: takes a wire-shape
## ``HttpResponse`` (produced by any ``Transport``), returns either a
## parsed JSON value (used by ``fetchSession``), a decoded
## ``envelope.Response`` that keeps the body (used by ``send``), or a
## ``JmapError`` carrying the appropriate transport / request / protocol
## failure.
##
## Internal to the client package. H10's ``tests/`` exemption permits
## test files to import this module when they need to project a wire
## response without driving the full typed-builder pipeline (e.g., the
## adversarial-POST tests that previously called
## ``sendRawHttpForTesting``).

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import std/json
import std/strutils

import results

import ../transport
import ../types/errors
import ../types/envelope as envelope
import ../types/limits
import ../serialisation/serde_errors
import ../serialisation/decode
import ../serialisation/scan
import ../protocol/decode_errors
import ../protocol/jmap_error

type RequestContext* = enum
  ## Identifies which JMAP endpoint a wire response was read from.
  ## The classify helpers below embed an endpoint label
  ## (``"session"`` / ``"api"``) into transport-layer error
  ## diagnostics. Internal classification only — never reachable
  ## through any public hub. Cross-module access within
  ## ``internal/`` is via direct
  ## ``import jmap_client/internal/transport/classify``.
  rcSession = "session"
  rcApi = "api"

proc tryParseProblemDetails(body: string): Opt[JmapError] =
  ## Attempts to parse RFC 7807 problem details from a response body.
  ## Returns ``Opt.some(JmapError)`` (a ``jeRequest`` rejection) on success,
  ## ``none`` when the body is not JSON, not an object, missing ``"type"``,
  ## or otherwise fails ``RequestError.fromJson``.
  try:
    {.cast(raises: [CatchableError]).}:
      let jsonNode = parseJson(body)
      if jsonNode.kind == JObject and jsonNode.hasKey("type"):
        let reqErrResult = RequestError.fromJson(jsonNode)
        if reqErrResult.isOk:
          return Opt.some(jmapRequest(reqErrResult.get()))
  except CatchableError:
    discard
  Opt.none(JmapError)

proc parseJsonBody(body: string, context: RequestContext): Result[JsonNode, JmapError] =
  ## Parses a response body as JSON. Returns err if the body is not
  ## valid JSON, carrying the context label (``session`` / ``api``) in
  ## the diagnostic so the caller can distinguish the failing endpoint.
  try:
    {.cast(raises: [CatchableError]).}:
      ok(parseJson(body))
  except CatchableError as e:
    err(
      jmapTransport(
        transportError(
          tekNetwork, "invalid JSON in " & $context & " response: " & e.msg
        )
      )
    )

proc classifyStatus(
    statusCode: int, contentType, body: string, context: RequestContext
): Result[void, JmapError] =
  ## HTTP-status classification. 2xx with ``application/json`` Content-
  ## Type proceeds to the caller's parse step; 4xx/5xx attempt RFC 7807
  ## problem-details extraction (``jeRequest``) then fall back to a generic
  ## ``httpStatusError`` (``jeTransport``); anything else (1xx, 3xx) is rejected.
  if statusCode >= 400 and statusCode < 600:
    if contentType.startsWith("application/problem+json") or
        contentType.startsWith("application/json"):
      for je in tryParseProblemDetails(body):
        return err(je)
    return err(
      jmapTransport(
        httpStatusError(statusCode, "HTTP " & $statusCode & " from " & $context)
      )
    )
  if statusCode < 200 or statusCode >= 300:
    return err(
      jmapTransport(
        httpStatusError(
          statusCode, "unexpected HTTP " & $statusCode & " from " & $context
        )
      )
    )
  if not contentType.startsWith("application/json"):
    return err(
      jmapTransport(
        transportError(
          tekNetwork, "unexpected Content-Type from " & $context & ": " & contentType
        )
      )
    )
  ok()

func enforceResponseCap(body: string, limits: Limits): Result[void, JmapError] =
  ## The response-size cap for every transport, not only the built-in one,
  ## which a custom transport need not imitate. Checked before anything
  ## parses the body, problem details included.
  if body.len > limits.maxResponseBytes:
    return err(jmapLimit(responseTooLarge(limits.maxResponseBytes)))
  ok()

proc parseJmapJson*(
    httpResp: HttpResponse, context: RequestContext, limits: Limits
): Result[JsonNode, JmapError] =
  ## Classifies the HTTP response and parses the body as JSON.
  ## Returns the parsed ``JsonNode`` on 2xx with ``application/json``
  ## Content-Type. Used by ``fetchSession`` — the caller invokes
  ## ``Session.fromJson`` on the result.
  ?enforceResponseCap(httpResp.body, limits)
  ?classifyStatus(httpResp.statusCode, httpResp.contentType, httpResp.body, context)
  parseJsonBody(httpResp.body, context)

const byteOrderMark = "\xEF\xBB\xBF"

func problemDetailsIn(body: string, limits: Limits): Opt[JmapError] =
  ## RFC 7807 problem details in a 2xx body, as some servers send a
  ## request-level error: a ``jeRequest`` when the body decodes as one.
  let decoded = decodeBody[RequestError](body, limits)
  if decoded.isOk:
    return Opt.some(jmapRequest(decoded.get().value))
  Opt.none(JmapError)

proc parseJmapResponse*(
    httpResp: sink HttpResponse, context: RequestContext, limits: Limits
): Result[envelope.Response, JmapError] =
  ## Classifies the HTTP response, detects RFC 7807 problem details on a 2xx
  ## (``jeRequest``), and decodes the envelope, moving the body into the
  ## response. A body that is not a JMAP response is ``jeProtocol``, a body
  ## that is not JSON included; a limit met is ``jeLimit``. Used by ``send``
  ## and by tests that POST adversarial bodies through their own transport.
  ?enforceResponseCap(httpResp.body, limits)
  ?classifyStatus(httpResp.statusCode, httpResp.contentType, httpResp.body, context)
  # Problem details are looked for only in a body without
  # ``methodResponses``, which a response cannot do without; the scanner
  # stops at that member, usually the first, so a response is not read twice.
  let start = if httpResp.body.startsWith(byteOrderMark): byteOrderMark.len else: 0
  if not memberNamedEarly(httpResp.body, start, "methodResponses"):
    for problem in problemDetailsIn(httpResp.body, limits):
      return err(problem)
  decodeResponse(move(httpResp.body), limits).mapErr(
    proc(e: DecodeError): JmapError =
      toJmapError(e)
  )
