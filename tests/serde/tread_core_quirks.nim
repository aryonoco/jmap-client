# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## What the core readers forgive, carried over from the tree decoders, and
## where they look ahead: a filter's ``operator`` found past comments, an
## integer too wide for 64 bits on a lenient member, and a set error's
## payload read only by the arm that carries it.

import results

import jmap_client/internal/types/errors
import jmap_client/internal/types/framework
import jmap_client/internal/types/primitives

import ../mdecode

type Cond = object ## A filter condition that skips what it does not know.
  value*: int64

proc readValue(r: var JmapReader, v: var Cond) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member name is its wire name.
  r.readRecord(v)

block operatorFoundPastComments:
  let f = Filter[Cond]
    .fromWireText(
      "{ /* a */ \"operator\" // b\n : \"NOT\", \"conditions\" : [{\"value\":1},] }"
    )
    .get()
  doAssert f.kind == fkOperator and f.operator == foNot

block escapedOperatorIsFound:
  # The look-ahead compares the name as the lexer decodes it, so an escape
  # cannot turn an operator node into a condition.
  for name in ["\\u006fperator", "op\\u0065rator", "\\u006F\\u0070erator"]:
    let f = Filter[Cond]
      .fromWireText("{\"" & name & "\":\"NOT\",\"conditions\":[{\"value\":1}]}")
      .get()
    doAssert f.kind == fkOperator and f.operator == foNot, name
  for name in ["\\u006fperators", "\\u006fperato", "\\u0000operator", "\\\"operator"]:
    let f = Filter[Cond].fromWireText("{\"" & name & "\":1,\"value\":3}").get()
    doAssert f.kind == fkCondition and f.condition.value == 3, name

block nestedOperatorIsNotTheNodes:
  let f = Filter[Cond]
    .fromWireText("""{"value":2,"x":{"operator":"AND"},"y":"operator"}""")
    .get()
  doAssert f.kind == fkCondition and f.condition.value == 2

block operatorArityAtConditions:
  let e = Filter[Cond]
    .fromWireText("""{"operator":"NOT","conditions":[{"value":1},{"value":2}]}""")
    .error()
  doAssert e.violation.kind == svkArrayLength and $e.violation.path == "/conditions"

block wideStatusReadsAsNone:
  let e = RequestError
    .fromWireText("""{"type":"x","status":99999999999999999999,"title":"t"}""")
    .get()
  doAssert e.status.isNone and e.title == Opt.some("t")

block widestStatusStillReads:
  let e =
    RequestError.fromWireText("""{"type":"x","status":-9223372036854775808}""").get()
  doAssert e.status == Opt.some(int.low)

block wideMaxRecipientsFallsBack:
  let e =
    SetError.fromWireText("""{"type":"tooManyRecipients","maxRecipients":1e3}""").get()
  doAssert e.kind == setUnknown and e.rawType == "tooManyRecipients"

block strayElementStandsOnlyForItsArm:
  let unused =
    SetError.fromWireText("""{"type":"forbidden","properties":["a",1]}""").get()
  doAssert unused.kind == setForbidden
  doAssert unused.extras.get().text == """{"properties":["a",1]}"""
  let used = SetError
    .fromWireText("""{"type":"invalidProperties","properties":["a",1]}""")
    .error()
  doAssert used.violation.kind == svkWrongKind and
    $used.violation.path == "/properties/1"

block payloadOfTheArmIsNotAnExtra:
  let e = SetError
    .fromWireText("""{"type":"alreadyExists","existingId":"e1","properties":[]}""")
    .get()
  doAssert e.kind == setAlreadyExists and $e.existingId == "e1"
  doAssert e.extras.get().text == """{"properties":[]}"""

block refusedPayloadFallsBack:
  let e = SetError.fromWireText("""{"type":"alreadyExists","existingId":""}""").get()
  doAssert e.kind == setUnknown

block extrasHoldOnlyUtf8:
  let e = MethodError.fromWireText("{\"type\":\"x\",\"y\":\"\xFF\"}").error()
  doAssert e.violation.kind == svkInvalidUtf8
