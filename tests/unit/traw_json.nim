# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Unit tests for ``RawJson``: the text is kept as sent, checked for strict
## UTF-8 and nothing else.

import jmap_client/internal/types/raw_json
import jmap_client/internal/types/validation

import ../mtestblock

testCase keepsOctetsUnchanged:
  ## Not checked to be JSON: a trailing comma is kept.
  let r = parseRawJson("{\"a\":1,}").get()
  doAssert r.text == "{\"a\":1,}"
  doAssert $r == "{\"a\":1,}"

testCase keepsEmptyAndNonJson:
  doAssert parseRawJson("").get().text == ""
  doAssert parseRawJson("not json at all").get().text == "not json at all"

testCase refusesInvalidUtf8:
  let r = parseRawJson("\xED\xA0\x80")
  doAssert r.isErr
  doAssert r.error.typeName == "RawJson"

testCase equalityIsOctetEquality:
  doAssert parseRawJson("[1]").get() == parseRawJson("[1]").get()
  doAssert parseRawJson("[1]").get() != parseRawJson("[ 1 ]").get()
