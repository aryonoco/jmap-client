# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The door to the typed reader for mail (Layer 3): the doors of
## ``decode_methods``, re-exported with the readers of the RFC 8621 types,
## and the ``decodeMethod`` of the three mail results that carry entity
## records. A generic door resolves the reader of ``T`` where it is
## instantiated, so a module that decodes a mail type imports this one.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ../types/identifiers
import ../types/primitives
import ../protocol/decode_methods
import ./email
import ./mail_methods
import ./snippet
import ./read_addresses
import ./read_headers
import ./read_keyword
import ./read_mailbox
import ./read_thread
import ./read_identity
import ./read_vacation
import ./read_snippet
import ./read_body
import ./read_email
import ./read_submission_envelope
import ./read_submission_status
import ./read_email_submission
import ./read_mail_methods

export
  decode_methods, read_addresses, read_headers, read_keyword, read_mailbox, read_thread,
  read_identity, read_vacation, read_snippet, read_body, read_email,
  read_submission_envelope, read_submission_status, read_email_submission,
  read_mail_methods

func decodeMethod*(
    target: typedesc[EmailImportResponse], body: string, span: Span, limits: Limits
): Result[EmailImportResponse, DecodeError] =
  ## An Email/import result (RFC 8621 §4.8), its ``created`` echoes record
  ## by record.
  discard $target
  var head = ?decodeSlice[ImportHead](body, span, limits)
  var budget = limits.maxMemoryBytes - head.charged
  var failures: seq[ItemFailure] = @[]
  var created = ?mergeCreated[CreationId, EmailCreatedItem](
    body,
    head.value.created,
    move(head.value.notCreated),
    parseCreationId,
    root() / "created",
    limits,
    budget,
    failures,
  )
  let response = EmailImportResponse(
    accountId: move(head.value.accountId),
    oldState: move(head.value.oldState),
    newState: move(head.value.newState),
    createResults: move(created),
    failures: move(failures),
  )
  ok(response)

func decodeMethod*(
    target: typedesc[EmailParseResponse], body: string, span: Span, limits: Limits
): Result[EmailParseResponse, DecodeError] =
  ## An Email/parse result (RFC 8621 §4.9), its ``parsed`` messages record
  ## by record.
  discard $target
  var head = ?decodeSlice[ParseHead](body, span, limits)
  var budget = limits.maxMemoryBytes - head.charged
  var failures: seq[ItemFailure] = @[]
  var parsed = ?decodeRecordMap[BlobId, ParsedEmail](
    body, head.value.parsed, parseBlobId, root() / "parsed", limits, budget, failures
  )
  let response = EmailParseResponse(
    accountId: move(head.value.accountId),
    parsed: move(parsed),
    notParseable: taken(move(head.value.notParsable)),
    notFound: taken(move(head.value.notFound)),
    failures: move(failures),
  )
  ok(response)

func decodeMethod*(
    target: typedesc[SearchSnippetGetResponse], body: string, span: Span, limits: Limits
): Result[SearchSnippetGetResponse, DecodeError] =
  ## A SearchSnippet/get result (RFC 8621 §5.1), its ``list`` record by
  ## record.
  discard $target
  var head = ?decodeSlice[SnippetHead](body, span, limits)
  var budget = limits.maxMemoryBytes - head.charged
  var failures: seq[ItemFailure] = @[]
  let spans = taken(move(head.value.list))
  var list = ?decodeEntityList[SearchSnippet](
    body, spans, root() / "list", limits, budget, failures
  )
  let response = SearchSnippetGetResponse(
    accountId: move(head.value.accountId),
    list: move(list),
    notFound: taken(move(head.value.notFound)),
    failures: move(failures),
  )
  ok(response)
