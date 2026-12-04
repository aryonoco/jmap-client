# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The accepted grammar, row by row, each accepted row beside a rejected
## twin and each rejected row beside an accepted one.

import std/strutils

import results

import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/raw_json

import ../mdecode
import ../mtestblock

type Rec = object
  a*: int64
  s*: Opt[string]

proc readValue(r: var JmapReader, v: var Rec) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

func decodes(body: string): bool =
  ## Whether ``body`` decodes as a ``Rec``, for the tables below.
  Rec.fromWireText(body).isOk

testCase acceptedSyntax:
  for body in [
    """{"a":1,}""", """{"a":1/* c */}""", """{"a":1}//c""", """{"a":01}""",
    "{\"a\":1,\"s\":\"x\x01y\"}", "{\"a\":1,\"s\":\"x\x1Fy\"}",
    """{"a":1 // c
}""",
  ]:
    doAssert decodes(body), body.escape

testCase acceptedSyntaxTwins:
  for body in [
    """{"a":1,,}""", """{,"a":1}""", """{"a":1/* c }""", """{"a":1}/""",
    """{"a":0x1}""", "{\"a\":1,\"s\":\"x\x00y\"}",
  ]:
    doAssert not decodes(body), body.escape

testCase leadingFraction:
  doAssert seq[RawJson].fromWireText("[.5]").get()[0].text == ".5"
  doAssert seq[RawJson].fromWireText("[,.5]").isErr

testCase leadingZeroValue:
  doAssert Rec.fromWireText("""{"a":007}""").get().a == 7

testCase rawControlCharacterKept:
  doAssert Rec.fromWireText("{\"a\":1,\"s\":\"x\x01y\"}").get().s.get() == "x\x01y"

testCase duplicateMemberLastWins:
  doAssert Rec.fromWireText("""{"a":1,"a":2}""").get().a == 2
  doAssert Rec.fromWireText("""{"a":1,"s":"x","s":null}""").get().s.isNone

testCase unknownMemberIgnored:
  let r = Rec.fromWireText("""{"a":1,"zz":{"deep":[1,{"x":null}]}}""")
  doAssert r.get().a == 1
  doAssert Rec.fromWireText("""{"zz":1}""").error().violation.kind == svkMissingField

testCase optionalOfWrongKindIsNone:
  doAssert Rec.fromWireText("""{"a":1,"s":5}""").get().s.isNone
  doAssert Rec.fromWireText("""{"a":1,"s":"5"}""").get().s.get() == "5"

testCase rejectedSyntax:
  for body in ["""{"a":+1}""", """{"a":NaN}""", """{'a':1}""", """{"a":1}}"""]:
    doAssert not decodes(body), body
  doAssert decodes("""{"a":-1}""")

testCase notJsonAtAll:
  for body in ["hello", "<html></html>", "{", "]"]:
    doAssert not decodes(body), body

testCase rawInvalidUtf8Refused:
  let e = Rec.fromWireText("{\"a\":1,\"s\":\"\xFF\"}").error()
  doAssert e.violation.kind == svkInvalidUtf8
  doAssert $e.violation.path == "/s"
  doAssert decodes("{\"a\":1,\"s\":\"\xC3\xA9\"}")

testCase illFormedSurrogateEscapesRefused:
  for body in [
    """{"a":1,"s":"\udc00"}""", """{"a":1,"s":"\ud800A"}""",
    """{"a":1,"s":"\ud800\u0041"}""",
  ]:
    let r = Rec.fromWireText(body)
    doAssert r.isErr and r.error().violation.kind == svkInvalidUtf8, body

testCase wellFormedNonBmp:
  const grin = "\xF0\x9F\x98\x80"
  doAssert Rec.fromWireText("{\"a\":1,\"s\":\"" & grin & "\"}").get().s.get() == grin
  doAssert Rec.fromWireText("""{"a":1,"s":"\ud83d\ude00"}""").get().s.get() == grin

testCase nulCharacter:
  doAssert not decodes("{\"a\":1,\"s\":\"\x00\"}")
  let s = Rec.fromWireText("""{"a":1,"s":"\u0000"}""").get().s.get()
  doAssert s.len == 1 and s[0] == '\x00'
