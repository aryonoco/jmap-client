# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Unit tests for ``isStrictUtf8``, the RFC 3629 validator. The table is the
## specification: encoded surrogates, overlong forms and values above U+10FFFF
## are refused. The last block is the control: the standard library accepts an
## encoded surrogate, so this table would not pass against it.

import std/unicode

import jmap_client/internal/types/utf8

import ../mtestblock

testCase acceptsWellFormed:
  for s in ["", "abc", "\xC3\xA9", "\xE2\x82\xAC", "\xF0\x9F\x98\x80", "\x00"]:
    doAssert isStrictUtf8(s), "should accept " & $s.len & " octets"

testCase acceptsUpperBound:
  doAssert isStrictUtf8("\xF4\x8F\xBF\xBF")

testCase refusesEncodedSurrogates:
  for s in ["\xED\xA0\x80", "\xED\xBF\xBF"]:
    doAssert not isStrictUtf8(s)

testCase refusesOverlongForms:
  for s in [
    "\xC0\x80", "\xC1\xBF", "\xE0\x80\x80", "\xE0\x9F\xBF", "\xF0\x80\x80\x80",
    "\xF0\x8F\xBF\xBF",
  ]:
    doAssert not isStrictUtf8(s)

testCase refusesAboveUnicodeRange:
  for s in ["\xF4\x90\x80\x80", "\xF5\x80\x80\x80"]:
    doAssert not isStrictUtf8(s)

testCase refusesLoneContinuation:
  for s in ["\x80", "a\xBF"]:
    doAssert not isStrictUtf8(s)

testCase refusesTruncated:
  for s in ["\xC3", "\xE2\x82", "\xF0\x9F\x98"]:
    doAssert not isStrictUtf8(s)

testCase refusesInvalidLeadOctets:
  for s in ["\xFE", "\xFF"]:
    doAssert not isStrictUtf8(s)

testCase standardLibraryAcceptsSurrogate:
  ## The control of the table: ``validateUtf8`` returns -1 (valid) for an
  ## encoded surrogate, which is why it is not used.
  doAssert validateUtf8("\xED\xA0\x80") == -1
  doAssert not isStrictUtf8("\xED\xA0\x80")
