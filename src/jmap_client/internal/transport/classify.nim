# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## HTTP-response classification for JMAP. Pure: takes a wire-shape
## ``HttpResponse`` (produced by any ``Transport``), returns either the
## session body, unread (``fetchSession`` decodes it), a decoded
## ``envelope.Response`` that keeps the body (used by ``send``), or a
## ``JmapError`` carrying the appropriate transport / request / protocol /
## limit failure.
##
## Internal to the client package. H10's ``tests/`` exemption permits
## test files to import this module when they need to project a wire
## response without driving the full typed-builder pipeline (e.g., the
## adversarial-POST tests that previously called
## ``sendRawHttpForTesting``).

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import std/strutils

import results

import ../transport
import ../types/errors
import ../types/envelope as envelope
import ../types/limits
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

func problemDetailsIn(body: string, limits: Limits): Opt[JmapError] =
  ## RFC 7807 problem details: a ``jeRequest`` when the body decodes as one,
  ## none for any other body, which then says nothing beyond its status.
  let decoded = decodeBody[RequestError](body, limits)
  if decoded.isOk:
    return Opt.some(jmapRequest(decoded.get().value))
  Opt.none(JmapError)

func classifyStatus(
    httpResp: HttpResponse, context: RequestContext, limits: Limits
): Result[void, JmapError] =
  ## HTTP-status classification. 2xx with ``application/json`` Content-
  ## Type proceeds to the caller's parse step; 4xx/5xx attempt RFC 7807
  ## problem-details extraction (``jeRequest``) then fall back to a generic
  ## ``httpStatusError`` (``jeTransport``); anything else (1xx, 3xx) is rejected.
  let statusCode = httpResp.statusCode
  let contentType = httpResp.contentType
  if statusCode >= 400 and statusCode < 600:
    if contentType.startsWith("application/problem+json") or
        contentType.startsWith("application/json"):
      for je in problemDetailsIn(httpResp.body, limits):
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

proc sessionBody*(
    httpResp: sink HttpResponse, context: RequestContext, limits: Limits
): Result[string, JmapError] =
  ## Classifies the HTTP response and hands back its body, unread, for the
  ## caller to decode as a ``Session``: the classifier knows the status
  ## line and the size cap, not what a session is.
  ?enforceResponseCap(httpResp.body, limits)
  ?classifyStatus(httpResp, context, limits)
  ok(move(httpResp.body))

proc parseJmapResponse*(
    httpResp: sink HttpResponse, context: RequestContext, limits: Limits
): Result[envelope.Response, JmapError] =
  ## Classifies the HTTP response, detects RFC 7807 problem details on a 2xx
  ## (``jeRequest``), and decodes the envelope, moving the body into the
  ## response. A body that is not a JMAP response is ``jeProtocol``, a body
  ## that is not JSON included; a limit met is ``jeLimit``. Used by ``send``
  ## and by tests that POST adversarial bodies through their own transport.
  ?enforceResponseCap(httpResp.body, limits)
  ?classifyStatus(httpResp, context, limits)
  # Problem details are looked for only in a body without
  # ``methodResponses``, which a response cannot do without; the scanner
  # stops at that member, usually the first, so a response is not read twice.
  if not memberNamedEarly(httpResp.body, valueStart(httpResp.body), "methodResponses"):
    for problem in problemDetailsIn(httpResp.body, limits):
      return err(problem)
  decodeResponse(move(httpResp.body), limits).mapErr(
    proc(e: DecodeError): JmapError =
      toJmapError(e)
  )
