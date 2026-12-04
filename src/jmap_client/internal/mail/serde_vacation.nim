# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for VacationResponse entity (RFC 8621 section 8).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../serialisation/serde_field_echo
import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../types
import ./vacation

# =============================================================================
# Helpers — toJson
# =============================================================================

func emitOptUtcDate(node: JsonNode, key: string, opt: Opt[UTCDate]) =
  ## Emits an optional UTCDate field as its serialised value or null.
  for val in opt:
    node[key] = val.toJson()
    return
  node[key] = newJNull()

func emitOptString(node: JsonNode, key: string, opt: Opt[string]) =
  ## Emits an optional string field as its value or null.
  for val in opt:
    node[key] = %val
    return
  node[key] = newJNull()

# =============================================================================
# VacationResponse
# =============================================================================

func toJson*(vr: VacationResponse): JsonNode =
  ## Serialise VacationResponse to JSON. Emits the singleton id field in the
  ## JSON output even though the Nim type has no id field.
  var node = newJObject()
  node["id"] = %VacationResponseSingletonId
  node["isEnabled"] = %vr.isEnabled
  node.emitOptUtcDate("fromDate", vr.fromDate)
  node.emitOptUtcDate("toDate", vr.toDate)
  node.emitOptString("subject", vr.subject)
  node.emitOptString("textBody", vr.textBody)
  node.emitOptString("htmlBody", vr.htmlBody)
  return node

# =============================================================================
# VacationResponseUpdate
# =============================================================================

func toJson*(u: VacationResponseUpdate): (string, JsonNode) =
  ## Emit the ``(wire-key, wire-value)`` pair for a single VacationResponse
  ## update. RFC 8621 §8 settable properties are whole-value replace.
  case u.kind
  of vruSetIsEnabled:
    ("isEnabled", %u.isEnabled)
  of vruSetFromDate:
    ("fromDate", u.fromDate.optToJsonOrNull())
  of vruSetToDate:
    ("toDate", u.toDate.optToJsonOrNull())
  of vruSetSubject:
    ("subject", u.subject.optStringToJsonOrNull())
  of vruSetTextBody:
    ("textBody", u.textBody.optStringToJsonOrNull())
  of vruSetHtmlBody:
    ("htmlBody", u.htmlBody.optStringToJsonOrNull())

func toJson*(us: VacationResponseUpdateSet): JsonNode =
  ## Flatten the validated update-set to an RFC 8620 §5.3 wire patch.
  ## ``initVacationResponseUpdateSet`` has already rejected duplicate
  ## target properties, so blind aggregation cannot shadow.
  var node = newJObject()
  for u in us.asSeq:
    let (key, value) = u.toJson()
    node[key] = value
  return node

# =============================================================================
# PartialVacationResponse (A4 + A3.6)
# =============================================================================

func toJson*(p: PartialVacationResponse): JsonNode =
  ## Emit a partial VacationResponse echo — ``fekAbsent`` and
  ## ``Opt.none`` omit the key entirely.
  var node = newJObject()
  for v in p.isEnabled:
    node["isEnabled"] = v.toJson()
  emitPartialFieldEcho[UTCDate](node, "fromDate", p.fromDate)
  emitPartialFieldEcho[UTCDate](node, "toDate", p.toDate)
  emitPartialFieldEcho[string](node, "subject", p.subject)
  emitPartialFieldEcho[string](node, "textBody", p.textBody)
  emitPartialFieldEcho[string](node, "htmlBody", p.htmlBody)
  return node
