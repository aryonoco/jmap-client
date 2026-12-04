# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## libFuzzer targets over every decode door. Built by
## ``scripts/build_fuzz.sh`` into one static library, which never joins the
## shipped one; ``fuzz/harness.c`` is linked against it once per target. A
## Defect ends in ``abort()``, which libFuzzer reports as a crash, instead
## of Nim's trace and ``exit``, which it would report as the target exiting.
##
## The captured fixtures are whole responses, so a method target decodes
## its input as the method's arguments and, when the input is an envelope,
## each invocation's arguments too: the seeds then reach the method readers
## from the first run.

{.push raises: [].}

import results
import json_serialization/lexer

import jmap_client/internal/mail/decode_mail
import jmap_client/internal/mail/email
import jmap_client/internal/mail/email_submission
import jmap_client/internal/mail/identity
import jmap_client/internal/mail/mailbox
import jmap_client/internal/mail/mailbox_changes_response
import jmap_client/internal/mail/snippet
import jmap_client/internal/mail/thread as mail_thread
import jmap_client/internal/mail/vacation
import jmap_client/internal/protocol/methods
import jmap_client/internal/serialisation/scan
import jmap_client/internal/types/envelope
import jmap_client/internal/types/errors
import jmap_client/internal/types/field_echo
import jmap_client/internal/types/raw_json
import jmap_client/internal/types/session

type FuzzInput = ptr UncheckedArray[byte] ## The octets libFuzzer hands in.

proc cAbort() {.importc: "abort", header: "<stdlib.h>", noreturn, raises: [], tags: [].}
  ## libc's ``abort``: SIGABRT, which libFuzzer reports with a stack.

proc onOutOfMem() {.nimcall, tags: [], gcsafe, raises: [].} =
  ## Nim out of memory: a crash, not a message and ``exit``.
  cAbort()

proc onUnhandled(e: ref Exception) {.nimcall, tags: [], gcsafe, raises: [].} =
  ## A Defect: a crash, not a trace and ``exit``.
  discard e
  cAbort()

proc fuzzInstallHooks() {.exportc: "fuzz_install_hooks", cdecl, raises: [].} =
  ## Called by the harness before ``fuzzNimMain``, which may already
  ## allocate; both hooks are process globals that it does not reset.
  outOfMemHook = onOutOfMem
  unhandledExceptionHook = onUnhandled

proc toText(data: FuzzInput, len: csize_t): string =
  ## The input as a string the decoders own.
  let n = int(len)
  result = newString(n)
  if n > 0:
    copyMem(addr result[0], addr data[0], n)

proc whole(body: string): Span =
  ## The whole of ``body`` as a slice.
  Span(a: 0, b: body.len)

proc asEnvelope(body: string): Opt[Response] =
  ## The envelope ``body`` holds, when it is one.
  let decoded = decodeResponse(body, defaultLimits())
  decoded.optValue()

template methodTarget(cname: static string, T: typedesc) =
  ## A target that decodes its input as the arguments of one method result,
  ## and as every invocation's arguments when it is an envelope.
  proc entry(
      data: FuzzInput, len: csize_t
  ): cint {.gensym, exportc: cname, cdecl, raises: [].} =
    ## The libFuzzer entry for one method result.
    let body = toText(data, len)
    discard decodeMethod(T, body, whole(body), defaultLimits())
    for response in asEnvelope(body):
      for inv in response.methodResponses:
        discard decodeMethod(T, response.body, inv.argumentsSpan, defaultLimits())
    0

methodTarget("fuzz_get_email", GetResponse[Email])
methodTarget("fuzz_get_partial_email", GetResponse[PartialEmail])
methodTarget("fuzz_get_mailbox", GetResponse[Mailbox])
methodTarget("fuzz_get_thread", GetResponse[mail_thread.Thread])
methodTarget("fuzz_get_identity", GetResponse[Identity])
methodTarget("fuzz_get_submission", GetResponse[AnyEmailSubmission])
methodTarget("fuzz_get_vacation", GetResponse[VacationResponse])
methodTarget("fuzz_set_email", SetResponse[EmailCreatedItem, PartialEmail])
methodTarget("fuzz_set_mailbox", SetResponse[MailboxCreatedItem, PartialMailbox])
methodTarget("fuzz_set_identity", SetResponse[IdentityCreatedItem, PartialIdentity])
methodTarget(
  "fuzz_set_submission", SetResponse[EmailSubmissionCreatedItem, PartialEmailSubmission]
)
methodTarget("fuzz_set_vacation", SetResponse[NoCreate, PartialVacationResponse])
methodTarget("fuzz_copy_email", CopyResponse[EmailCreatedItem])
methodTarget("fuzz_import_email", EmailImportResponse)
methodTarget("fuzz_parse_email", EmailParseResponse)
methodTarget("fuzz_snippets", SearchSnippetGetResponse)
methodTarget("fuzz_changes", ChangesResponse[Email])
methodTarget("fuzz_mailbox_changes", MailboxChangesResponse)
methodTarget("fuzz_query", QueryResponse[Email])
methodTarget("fuzz_query_changes", QueryChangesResponse[Email])

proc fuzzSession(
    data: FuzzInput, len: csize_t
): cint {.exportc: "fuzz_session", cdecl, raises: [].} =
  ## The session (RFC 8620 §2).
  discard decodeBody[Session](toText(data, len), defaultLimits())
  0

proc fuzzEnvelope(
    data: FuzzInput, len: csize_t
): cint {.exportc: "fuzz_envelope", cdecl, raises: [].} =
  ## The response envelope (RFC 8620 §3.4), then every invocation's
  ## arguments as raw text.
  for response in asEnvelope(toText(data, len)):
    for inv in response.methodResponses:
      discard decodeSlice[RawJson](response.body, inv.argumentsSpan, defaultLimits())
  0

proc fuzzProblem(
    data: FuzzInput, len: csize_t
): cint {.exportc: "fuzz_problem", cdecl, raises: [].} =
  ## Problem details (RFC 7807), as a request-level error.
  discard decodeBody[RequestError](toText(data, len), defaultLimits())
  0

proc fuzzMethodError(
    data: FuzzInput, len: csize_t
): cint {.exportc: "fuzz_method_error", cdecl, raises: [].} =
  ## A method error (RFC 8620 §3.6.2), whole and as each invocation's
  ## arguments.
  let body = toText(data, len)
  discard decodeBody[MethodError](body, defaultLimits())
  for response in asEnvelope(body):
    for inv in response.methodResponses:
      discard
        decodeSlice[MethodError](response.body, inv.argumentsSpan, defaultLimits())
  0

const libraryFlags = {
  JsonReaderFlag.allowUnknownFields, JsonReaderFlag.trailingComma,
  JsonReaderFlag.allowComments, JsonReaderFlag.leadingFraction,
  JsonReaderFlag.rawControlChars, JsonReaderFlag.leadingZeros,
} ## The reader's flags, so the skipper accepts what the reader would.

proc libraryEnd(body: string): Opt[int] =
  ## Where the library's skipper ends the value that fills ``body``: none
  ## when it refuses the value, or when anything but white space and
  ## comments follows it.
  var lex =
    JsonLexer.init(unsafeMemoryInput(body).s, libraryFlags, defaultJsonReaderConf)
  try:
    discard lex.nonws()
    if lex.isErr:
      return Opt.none(int)
    var skipped = JsonVoid()
    lex.scanValue(skipped)
    if lex.isErr:
      return Opt.none(int)
    let ends = lex.stream.pos
    discard lex.nonws()
    if lex.isErr or lex.stream.readable:
      return Opt.none(int)
    Opt.some(ends)
  except IOError:
    Opt.none(int)

proc fuzzScanner(
    data: FuzzInput, len: csize_t
): cint {.exportc: "fuzz_scanner", cdecl, raises: [].} =
  ## The structural scanner against the library's skipper: where the
  ## skipper takes the input as one value, ``valueEnd`` must end it at the
  ## same octet; anywhere else it need only return.
  let body = toText(data, len)
  let mine = valueEnd(body, 0)
  for ends in libraryEnd(body):
    doAssert mine == Opt.some(ends),
      "scanner ends at " & $mine & ", the library at " & $ends
  0

proc readPastEnd(a: openArray[byte]): byte =
  ## Through an ``openArray``, so the bounds check is emitted and fails as
  ## an IndexDefect; a ``ptr UncheckedArray`` index is not checked at all.
  a[a.len]

proc fuzzPlanted(
    data: FuzzInput, len: csize_t
): cint {.exportc: "fuzz_planted", cdecl, raises: [].} =
  ## The control: a bug behind four octet compares, which only coverage
  ## feedback from the Nim objects leads the fuzzer to. A run that does not
  ## crash here means the build lost its instrumentation or its hooks.
  let n = int(len)
  if n >= 4 and data[0] == byte('J') and data[1] == byte('M') and data[2] == byte('A') and
      data[3] == byte('P'):
    discard readPastEnd(toOpenArray(data, 0, n - 1))
  0
