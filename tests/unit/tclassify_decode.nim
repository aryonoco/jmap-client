# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The session and problem-details bodies go through the typed reader: a
## session that is not JSON, or not a session, is a malformed response, a
## limit met while reading it is ``jeLimit``, and problem details on a 4xx
## are read by the same door. A 4xx or 5xx whose body says nothing still
## carries the status the server sent.

{.push raises: [].}

import std/[json, strutils]

import results

import jmap_client
import jmap_client/internal/mail/mail_builders
import jmap_client/internal/types/errors

import ../mfixtures
import ../mtestblock
import ../mtransport

proc newReplyTransport(session, api: HttpResponse): Transport =
  ## Answers the session fetch with ``session`` and every API call with
  ## ``api``, status and content type included.
  let onGet = session
  let onPost = api
  let sendImpl: SendProc = proc(
      req: HttpRequest
  ): Result[HttpResponse, TransportError] {.closure, raises: [].} =
    case req.httpMethod
    of hmGet:
      ok(onGet)
    of hmPost:
      ok(onPost)
  let closeImpl: CloseProc = proc() {.closure, raises: [].} =
    discard
  newTransport(sendImpl, closeImpl).get()

func jsonReply(body: string): HttpResponse =
  ## A 200 ``application/json`` answer.
  HttpResponse(statusCode: 200, contentType: "application/json", body: body)

proc clientOf(
    session: HttpResponse,
    api = jsonReply(DefaultPostResponseJson),
    limits = defaultLimits(),
): JmapClient =
  ## A client over ``newReplyTransport``.
  initJmapClient(
    directEndpoint("https://example.com/jmap").get(),
    bearerCredential("test-token").get(),
    newReplyTransport(session, api),
    limits,
  )
    .get()

proc apiError(api: HttpResponse): JmapError =
  ## The error a Mailbox/get answered with ``api`` gives, after a good
  ## session fetch.
  let client = clientOf(jsonReply($goldenSessionJson()), api)
  let (b1, _) = client.newBuilder().addMailboxGet(makeAccountId("a"))
  client.send(b1.freeze()).error()

testCase sessionNotJson:
  let e = clientOf(jsonReply("<html>")).fetchSession().error()
  doAssert e.kind == jeProtocol, $e
  doAssert e.protocol.violation.kind == svkSyntax, $e

testCase sessionAccountNameNotUtf8:
  let good = $goldenSessionJson()
  const needle = "\"name\":\"john@example.com\""
  doAssert needle in good
  let body = good.replace(needle, "\"name\":\"j\xFFn\"")
  let e = clientOf(jsonReply(body)).fetchSession().error()
  doAssert e.kind == jeProtocol, $e
  doAssert e.protocol.violation.kind == svkInvalidUtf8, $e

testCase sessionOverTheMemoryBudget:
  let limits = parseLimits(maxMemoryBytes = Opt.some(100)).get()
  let e =
    clientOf(jsonReply($goldenSessionJson()), limits = limits).fetchSession().error()
  doAssert e.kind == jeLimit, $e
  doAssert e.limit.limit == lkMemoryBytes and e.limit.configured == 100, $e

testCase problemDetailsOn400:
  let e = apiError(
    HttpResponse(
      statusCode: 400,
      contentType: "application/problem+json",
      body:
        """{"type":"urn:ietf:params:jmap:error:notRequest","status":400,""" &
        """"detail":"not willing to process"}""",
    )
  )
  doAssert e.kind == jeRequest, $e

testCase notJsonProblemOn400:
  let e = apiError(
    HttpResponse(
      statusCode: 400, contentType: "application/problem+json", body: "<html>"
    )
  )
  doAssert e.kind == jeTransport, $e
  doAssert e.transport.kind == tekHttpStatus and e.transport.httpStatus == 400, $e

testCase htmlOn500:
  let e =
    apiError(HttpResponse(statusCode: 500, contentType: "text/html", body: "<html>"))
  doAssert e.kind == jeTransport, $e
  doAssert e.transport.kind == tekHttpStatus and e.transport.httpStatus == 500, $e
