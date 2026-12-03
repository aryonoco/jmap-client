# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Whitebox tests for the module-private Email/parse (RFC 8621 §4.9) and
## SearchSnippet/get (§5.1) response parsers in
## ``internal/mail/mail_methods.nim``. ``emailParseResponseFromJson``,
## ``searchSnippetGetResponseFromJson`` and the two typedesc ``fromJson``
## overloads carry no ``*`` — application developers receive
## ``EmailParseResponse`` / ``SearchSnippetGetResponse`` through
## ``dr.get(handle)``, never by parsing raw JSON. Nim's ``include``
## directive brings the ``*``-stripped parsers into scope for tests; H10
## lint exempts ``tests/`` from the internal-boundary rule and ``include``
## is the textual counterpart for private symbols (the A1b precedent —
## see ``tests/protocol/tdispatch_whitebox.nim``).

include jmap_client/internal/mail/mail_methods
{.pop.}

# No helper that reaches the decoding doors is imported: they import this
# module, and a generic it instantiates there first would leave the copy
# included here with imports that look unused. The captured replays of
# these responses are in ``tcaptured_email_parse_and_snippets``.
import ../../mfixtures
import ../../mtestblock

# =============================================================================
# A. SearchSnippetGetResponse / EmailParseResponse parser unit tests
# =============================================================================

testCase searchSnippetGetResponseNotFoundNull: # scenario 66
  ## notFound: null collapses to empty seq.
  let j = %*{"accountId": "acct1", "list": [], "notFound": nil}
  let res = searchSnippetGetResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().notFound.len == 0

testCase searchSnippetGetResponseNotFoundArray: # scenario 67
  ## notFound array with entries.
  let j = %*{"accountId": "acct1", "list": [], "notFound": ["id1", "id2"]}
  let res = searchSnippetGetResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().notFound.len == 2

testCase searchSnippetGetResponseNotFoundAbsent: # scenario 68
  ## notFound key absent collapses to empty seq.
  let j = %*{"accountId": "acct1", "list": []}
  let res = searchSnippetGetResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().notFound.len == 0

testCase snippetGetResponseListNull: # scenario 111
  ## list: null — implementation is lenient (ok with empty list), not err.
  let j = %*{"accountId": "acct1", "list": nil, "notFound": []}
  let res = searchSnippetGetResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().list.len == 0

testCase emailParseResponseParsedNull: # scenario 69
  ## parsed: null collapses to empty Table.
  let j = %*{"accountId": "acct1", "parsed": nil, "notParsable": [], "notFound": []}
  let res = emailParseResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().parsed.len == 0

testCase emailParseResponseParsedEntries: # scenario 70
  ## Fixture produces a 1-entry parsed Table.
  let j = makeEmailParseResponseJson()
  let res = emailParseResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().parsed.len == 1

testCase emailParseResponseParsedAbsent: # scenario 71
  ## parsed key absent collapses to empty Table.
  let j = %*{"accountId": "acct1", "notParsable": [], "notFound": []}
  let res = emailParseResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().parsed.len == 0

testCase emailParseResponseNotParsableRfcKey: # scenario 72
  ## RFC wire key "notParsable" populates notParseable field.
  let j = %*{"accountId": "acct1", "parsed": {}, "notParsable": ["b1"], "notFound": []}
  let res = emailParseResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().notParseable.len == 1

testCase emailParseResponseNotParseableNimKeyIgnored: # scenario 73
  ## Nim-spelled key "notParseable" is NOT read — only RFC key is recognised.
  let j = %*{"accountId": "acct1", "parsed": {}, "notParseable": ["b1"], "notFound": []}
  let res = emailParseResponseFromJson(j)
  doAssert res.isOk
  doAssert res.get().notParseable.len == 0

testCase responseTypesNonObject: # scenario 74
  ## Both fromJson functions reject non-JObject input.
  let arr = newJArray()
  doAssert searchSnippetGetResponseFromJson(arr).isErr
  doAssert emailParseResponseFromJson(arr).isErr
