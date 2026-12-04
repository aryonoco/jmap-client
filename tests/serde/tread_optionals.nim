# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## One rule for every optional member: absent, ``null`` or of the wrong JSON
## kind reads as none; the right kind that is wrong inside is a violation at
## the path of what is wrong.

import std/strutils

import results

import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/wire_containers

import ../mdecode
import ../mtestblock

type
  Rec = object
    a*: int64

  Holder[T] = object
    l*: Opt[T]

proc readValue(r: var JmapReader, v: var Rec) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

template expectedKind(T: type Rec): JsonKind =
  ## A record is an object.
  discard $T
  jkObject

proc readValue[T](
    r: var JmapReader, v: var Holder[T]
) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

const everyKind = [
  (jkNull, "null"),
  (jkBool, "true"),
  (jkInteger, "1"),
  (jkNumber, "1.5"),
  (jkString, "\"x\""),
  (jkArray, "[\"x\"]"),
  (jkObject, "{\"a\":1}"),
]

proc noneUnlessExpected[T](expected: JsonKind) =
  ## Absent, null and every kind other than ``expected`` read as none;
  ## ``expected`` reads as a value.
  doAssert Holder[T].fromWireText("{}").get().l.isNone
  for (kind, text) in everyKind:
    let r = Holder[T].fromWireText("{\"l\":" & text & "}")
    doAssert r.isOk, $T & " " & text
    if kind == expected:
      doAssert r.get().l.isSome, $T & " " & text
    else:
      doAssert r.get().l.isNone, $T & " " & text

testCase wrongKindsReadAsNone:
  noneUnlessExpected[string](jkString)
  noneUnlessExpected[int64](jkInteger)
  noneUnlessExpected[bool](jkBool)
  noneUnlessExpected[seq[string]](jkArray)
  noneUnlessExpected[Rec](jkObject)
  noneUnlessExpected[WireMap[string, int64]](jkObject)

proc failsAt[T](body, path: string) =
  ## The right kind, wrong inside: an error naming ``path``.
  let r = Holder[T].fromWireText(body)
  doAssert r.isErr, body
  doAssert $r.error().violation.path == path, $r.error().violation.path

testCase rightKindWrongInside:
  failsAt[seq[string]]("""{"l":["a",1]}""", "/l/1")
  failsAt[Rec]("""{"l":{"a":"x"}}""", "/l/a")
  failsAt[Rec]("""{"l":{}}""", "/l")
  failsAt[WireMap[string, string]]("""{"l":{"k":"v","k~/":1}}""", "/l/k~0~1")
  failsAt[int64]("""{"l":""" & repeat('9', 30) & "}", "/l")
  failsAt[string]("{\"l\":\"\xFF\"}", "/l")

testCase wrongKindNotGrammarChecked:
  # Spec section 5.7: a wrong-kind optional is skipped by the scanner, not
  # lexed, so `+1` (which no integer read accepts) reads as none here.
  doAssert Holder[string].fromWireText("""{"l":+1}""").get().l.isNone
  doAssert Holder[int64].fromWireText("""{"l":+1}""").isErr

testCase mapAndSetValues:
  let m =
    Holder[WireMap[string, string]].fromWireText("""{"l":{"a":"1","b":"2","a":"3"}}""")
  let got = m.get().l.get()
  doAssert got.len == 2 and got.get("a").get() == "3"
  let s = WireSet[string].fromWireText("""["x","y","x"]""").get()
  doAssert s.len == 2 and "y" in s
