# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The Email/parse (RFC 8621 §4.9) and SearchSnippet/get (§5.1) result
## scenarios that once tested the module-private tree parsers of
## ``internal/mail/mail_methods.nim``. Those parsers went with the
## cut-over to deferred decoding, so the same scenarios now run through the
## typed reader, the door ``dr.get(handle)`` takes.

{.push raises: [].}

import std/json

import jmap_client/internal/mail/email
import jmap_client/internal/mail/snippet

import ../../mdecode
import ../../mfixtures
import ../../mtestblock

# =============================================================================
# A. SearchSnippetGetResponse / EmailParseResponse reader scenarios
# =============================================================================

testCase searchSnippetGetResponseNotFoundNull: # scenario 66
  ## notFound: null collapses to empty seq.
  let j = %*{"accountId": "acct1", "list": [], "notFound": nil}
  let res = SearchSnippetGetResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().notFound.len == 0

testCase searchSnippetGetResponseNotFoundArray: # scenario 67
  ## notFound array with entries.
  let j = %*{"accountId": "acct1", "list": [], "notFound": ["id1", "id2"]}
  let res = SearchSnippetGetResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().notFound.len == 2

testCase searchSnippetGetResponseNotFoundAbsent: # scenario 68
  ## notFound key absent collapses to empty seq.
  let j = %*{"accountId": "acct1", "list": []}
  let res = SearchSnippetGetResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().notFound.len == 0

testCase snippetGetResponseListNull: # scenario 111
  ## list: null — implementation is lenient (ok with empty list), not err.
  let j = %*{"accountId": "acct1", "list": nil, "notFound": []}
  let res = SearchSnippetGetResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().list.len == 0

testCase emailParseResponseParsedNull: # scenario 69
  ## parsed: null collapses to empty Table.
  let j = %*{"accountId": "acct1", "parsed": nil, "notParsable": [], "notFound": []}
  let res = EmailParseResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().parsed.len == 0

testCase emailParseResponseParsedEntries: # scenario 70
  ## Fixture produces a 1-entry parsed Table.
  let j = makeEmailParseResponseJson()
  let res = EmailParseResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().parsed.len == 1

testCase emailParseResponseParsedAbsent: # scenario 71
  ## parsed key absent collapses to empty Table.
  let j = %*{"accountId": "acct1", "notParsable": [], "notFound": []}
  let res = EmailParseResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().parsed.len == 0

testCase emailParseResponseNotParsableRfcKey: # scenario 72
  ## RFC wire key "notParsable" populates notParseable field.
  let j = %*{"accountId": "acct1", "parsed": {}, "notParsable": ["b1"], "notFound": []}
  let res = EmailParseResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().notParseable.len == 1

testCase emailParseResponseNotParseableNimKeyIgnored: # scenario 73
  ## Nim-spelled key "notParseable" is NOT read — only RFC key is recognised.
  let j = %*{"accountId": "acct1", "parsed": {}, "notParseable": ["b1"], "notFound": []}
  let res = EmailParseResponse.fromWire(j)
  doAssert res.isOk
  doAssert res.get().notParseable.len == 0

testCase responseTypesNonObject: # scenario 74
  ## Both readers reject a value that is not an object.
  let arr = newJArray()
  doAssert SearchSnippetGetResponse.fromWire(arr).isErr
  doAssert EmailParseResponse.fromWire(arr).isErr
