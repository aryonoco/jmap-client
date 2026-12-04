# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the VacationResponse singleton and its sparse projection
## (RFC 8621 §8).

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_field_echo
import ../serialisation/read_primitives
import ./vacation

{.pragma: rd, raises: [IOError, JmapReadError].}

type
  SingletonId = enum
    ## The ``id`` member, checked and not kept: RFC 8621 §8 fixes it to
    ## ``singleton``, so the value holds no id of its own.
    siSingleton = "singleton"

  VacationWire = object ## The vacation response's members as sent.
    id*: SingletonId
    isEnabled*: bool
    fromDate*: Opt[UTCDate]
    toDate*: Opt[UTCDate]
    subject*: Opt[string]
    textBody*: Opt[string]
    htmlBody*: Opt[string]

proc readValue(r: var JmapReader, v: var SingletonId) {.rd.} =
  ## The id, which must be ``singleton``; the string read is dropped.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  if raw != VacationResponseSingletonId:
    r.failWith(
      SerdeViolation(
        kind: svkEnumNotRecognised,
        enumTypeLabel: "VacationResponse id",
        rawValue: move(raw),
      )
    )
  let rawOctets = r.heldOctets - before
  raw = ""
  r.refund(rawOctets)
  v = siSingleton

proc readValue*(r: var JmapReader, v: var VacationResponse) {.rd.} =
  ## The singleton: its id and ``isEnabled`` are required, the rest may be
  ## omitted or ``null``.
  var wire = default(VacationWire)
  r.readRecord(wire)
  v = VacationResponse(
    isEnabled: wire.isEnabled,
    fromDate: move(wire.fromDate),
    toDate: move(wire.toDate),
    subject: move(wire.subject),
    textBody: move(wire.textBody),
    htmlBody: move(wire.htmlBody),
  )

template expectedKind*(T: type VacationResponse): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var PartialVacationResponse) {.rd.} =
  ## A sparse projection: every member may be omitted, and the five whose
  ## ``null`` clears them keep it apart from absent.
  r.readRecord(v)

template expectedKind*(T: type PartialVacationResponse): JsonKind =
  ## An object.
  discard $T
  jkObject
