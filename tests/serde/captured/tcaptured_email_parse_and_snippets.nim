# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Parser-only replays for the captured ``Email/parse`` (RFC 8621 §4.9) and
## ``Email/query`` + ``SearchSnippet/get`` (§5.1) responses, read through
## the door dispatch takes.

{.push raises: [].}

import std/strutils

import jmap_client
import jmap_client/internal/types/envelope
import ./mloader
import ../../mtestblock

testCase tcapturedEmailParseRfc822:
  ## Parser-only replay for the captured ``Email/parse`` response
  ## (``tests/testdata/captured/email-parse-rfc822-stalwart.json``).
  ## The ``parsed`` Table maps blob ids to ``ParsedEmail``
  ## records carrying the inner Subject / From headers.
  let j = loadCapturedFixture("email-parse-rfc822-stalwart")
  let resp = envelope.Response.fromWire(j).expect("envelope.Response.fromJson")
  doAssert resp.methodResponses.len == 1
  let inv = resp.methodResponses[0]
  doAssert inv.rawName == "Email/parse"

  let parseResp = EmailParseResponse.fromWire(resp.argumentsNode(0)).expect(
      "EmailParseResponse.fromWire"
    )
  doAssert parseResp.parsed.len == 1,
    "captured fixture parses one blob (got " & $parseResp.parsed.len & ")"
  for blobId, parsed in parseResp.parsed:
    doAssert ($blobId).len > 0, "parsed map keys must be non-empty BlobIds"
    doAssert parsed.subject.isSome,
      "parsed inner email must carry the inner Subject header"
    doAssert parsed.fromAddr.isSome,
      "parsed inner email must carry the inner From header"
    doAssert parsed.fromAddr.unsafeGet.len == 1,
      "parsed.fromAddr must contain one entry (got " & $parsed.fromAddr.unsafeGet.len &
        ")"

testCase tcapturedEmailQueryWithSnippets:
  ## Parser-only replay for the captured ``Email/query +
  ## SearchSnippet/get`` chained response (RFC 8620 §3.7 + RFC 8621
  ## §5.1). Two invocations parse independently; the snippet payload
  ## carries ``<mark>``-bracketed highlights for the matched term.
  forEachCapturedServer("email-query-with-snippets", j):
    let resp = envelope.Response.fromWire(j).expect("envelope.Response.fromJson")
    doAssert resp.methodResponses.len == 2,
      "expected two chained invocations (got " & $resp.methodResponses.len & ")"

    let queryInv = resp.methodResponses[0]
    doAssert queryInv.rawName == "Email/query", "first invocation must be Email/query"
    let queryResp = QueryResponse[Email].fromWire(resp.argumentsNode(0)).expect(
        "QueryResponse[Email].fromWire"
      )
    doAssert queryResp.ids.len >= 1, "Email/query must surface the seeded matches"

    let snipInv = resp.methodResponses[1]
    doAssert snipInv.rawName == "SearchSnippet/get",
      "second invocation must be SearchSnippet/get"
    let snipResp = SearchSnippetGetResponse.fromWire(resp.argumentsNode(1)).expect(
        "SearchSnippetGetResponse.fromWire"
      )
    doAssert snipResp.list.len >= 1, "SearchSnippet/get must surface at least one entry"
    var sawMark = false
    for snippet in snipResp.list:
      let raw = snippet.subject.unsafeGet
      if "<mark>" in raw and "</mark>" in raw:
        sawMark = true
    doAssert sawMark,
      "at least one snippet must carry RFC 8621 §5.1 <mark>...</mark> highlight markup"
