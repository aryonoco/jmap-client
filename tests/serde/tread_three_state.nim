# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Where RFC 8620 gives ``null`` a meaning of its own, a member is held as a
## ``FieldEcho``: absent, ``null`` and a value stay three states, and a value
## of the wrong JSON kind reads as absent.

import results

import jmap_client/internal/types/field_echo

import ../mdecode

type Echoed = object
  s*: FieldEcho[string]

proc readValue(r: var JmapReader, v: var Echoed) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member name is its wire name.
  r.readRecord(v)

block absentNullAndValueAreThreeStates:
  let absent = Echoed.fromWireText("{}").get().s
  let null = Echoed.fromWireText("""{"s":null}""").get().s
  let value = Echoed.fromWireText("""{"s":"x"}""").get().s
  doAssert absent.kind == fekAbsent
  doAssert null.kind == fekNull
  doAssert value == fieldValue("x")
  doAssert absent != null and null != value and absent != value

block wrongKindReadsAsAbsent:
  doAssert Echoed.fromWireText("""{"s":5}""").get().s.kind == fekAbsent

block rightKindWrongInsideIsAViolation:
  let e = Echoed.fromWireText("{\"s\":\"\xFF\"}").error()
  doAssert e.violation.kind == svkInvalidUtf8
