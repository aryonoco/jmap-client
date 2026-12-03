# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Member names are checked like values; raw JSON text comes back octet for
## octet and is checked to be UTF-8.

import results

import jmap_client/internal/serialisation/serde
import jmap_client/internal/types/raw_json

import ../mdecode
import ../mtestblock

type
  Rec = object
    a*: int64

  Raw = object
    raw*: RawJson

proc readValue(r: var JmapReader, v: var Rec) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

proc readValue(r: var JmapReader, v: var Raw) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member names are its wire names.
  r.readRecord(v)

testCase memberNameNotUtf8:
  for body in ["{\"a\":1,\"\xFF\":1}", "{\"\xC0\x80\":1,\"a\":1}"]:
    let r = Rec.fromWireText(body)
    doAssert r.isErr and r.error().violation.kind == svkInvalidUtf8
  doAssert Rec.fromWireText("{\"a\":1,\"\xC3\xA9\":1}").isOk

testCase rawJsonOctetForOctet:
  const inner = """{"k":[1,2,],/*c*/"z":.5}"""
  doAssert Raw.fromWireText("""{"raw":""" & inner & "}").get().raw.text == inner
  doAssert Raw.fromWireText("""{"raw":  "aé" }""").get().raw.text == "\"aé\""

testCase rawJsonNotUtf8:
  let r = Raw.fromWireText("{\"raw\":[\"\xFF\"]}")
  doAssert r.isErr and r.error().violation.kind == svkInvalidUtf8

testCase stringLimit:
  let limits = parseLimits(maxStringBytes = Opt.some(3)).get()
  doAssert seq[string].fromWireText("""["abc"]""", limits).isOk
  let v = seq[string].fromWireText("""["abcd"]""", limits).error().violation
  case v.kind
  of svkLimit:
    doAssert v.limit == lkStringBytes and v.configured == 3
  else:
    doAssert false, $v.kind
  # escapes count as what they decode to
  doAssert seq[string].fromWireText("""["\u0041B\n"]""", limits).isOk
