# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the identifier and scalar types (Layer 2): every distinct
## string and integer type, the two date types and ``MaxChanges``. Each reads
## the wire value, then hands it to the type's own smart constructor; a
## refusal is a violation at the value's path.
##
## A string type's constructor copies what it is given, into the value or
## into the refusal. That copy is charged before the call, and the string
## read for it is refunded once it is dropped, so what stays charged is what
## the value holds.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/identifiers
import ../types/framework
import ../types/primitives
import ../types/validation
import ./read_core

{.pragma: rd, raises: [IOError, JmapReadError].}

const decimalOctets = 20
  ## The longest decimal rendering of an ``int64``, which an integer
  ## constructor puts into its refusal.

template settle(r: var JmapReader, v, outcome: untyped) =
  ## Takes the constructor's outcome, held in the variable ``outcome``: the
  ## value, or the refusal raised at the current path. Both are moved.
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))

template readThroughString(r: var JmapReader, v, parser: untyped) =
  ## A JSON string handed to ``parser``. The string read is dropped once the
  ## constructor has its copy.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  r.charge(stringOctets(raw.len))
  var outcome = parser(raw)
  raw = ""
  r.refund(rawOctets)
  r.settle(v, outcome)

template readThroughInt(r: var JmapReader, v, parser: untyped) =
  ## A JSON integer handed to ``parser``. Only a refusal allocates, and only
  ## the rendered number, so that is charged for the call and given back.
  var raw = 0'i64
  readValue(r, raw)
  r.charge(stringOctets(decimalOctets))
  var outcome = parser(raw)
  r.refund(stringOctets(decimalOctets))
  r.settle(v, outcome)

template keyThroughString(r: var JmapReader, raw: string, v, parser: untyped) =
  ## A map key handed to ``parser``; the key itself is the reader's buffer.
  r.charge(stringOctets(raw.len))
  var outcome = parser(raw)
  r.settle(v, outcome)

template defineStringReader*(T: typedesc, parser: untyped) =
  ## The reader, the map-key reader and the expected kind of a type whose
  ## wire form is a string.
  proc readValue*(r: var JmapReader, v: var T) {.rd.} =
    ## A JSON string, through the type's smart constructor.
    r.readThroughString(v, parser)

  proc readKey*(r: var JmapReader, raw: string, v: var T) {.raises: [JmapReadError].} =
    ## A member name, through the type's smart constructor.
    r.keyThroughString(raw, v, parser)

  template expectedKind*(t: type T): JsonKind =
    ## A string.
    discard $t
    jkString

template defineIntReader(T: typedesc, parser: untyped) =
  ## The reader and the expected kind of a type whose wire form is an
  ## integer.
  proc readValue*(r: var JmapReader, v: var T) {.rd.} =
    ## A JSON integer, through the type's smart constructor.
    r.readThroughInt(v, parser)

  template expectedKind*(t: type T): JsonKind =
    ## An integer: a number with a fraction or an exponent reads as none.
    discard $t
    jkInteger

defineStringReader(Id, parseIdFromServer)
defineStringReader(AccountId, parseAccountId)
defineStringReader(JmapState, parseJmapState)
defineStringReader(MethodCallId, parseMethodCallId)
defineStringReader(CreationId, parseCreationId)
defineStringReader(BlobId, parseBlobId)
defineStringReader(PropertyName, parsePropertyName)
defineStringReader(Date, parseDate)
defineStringReader(UTCDate, parseUtcDate)

defineIntReader(UnsignedInt, parseUnsignedInt)
defineIntReader(JmapInt, parseJmapInt)

func parseMaxChangesWire(raw: int64): Result[MaxChanges, ValidationError] =
  ## ``MaxChanges`` is an ``UnsignedInt`` above zero; both refusals stand.
  parseMaxChanges(?parseUnsignedInt(raw))

defineIntReader(MaxChanges, parseMaxChangesWire)
