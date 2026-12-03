# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the method framework types (Layer 2): ``FilterOperator``,
## ``Comparator``, ``Filter[C]`` and ``AddedItem`` (RFC 8620 §5.5, §5.6).
##
## Where a constructor takes what was read by copy, the wire pieces are read
## first into a record of their own, the copies are charged at twice what
## that record holds (a constructor that wraps a sequence copies it twice
## before one copy is kept), and the record is dropped before the charge is
## settled to what the value holds.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/collation
import ../types/framework
import ../types/validation
import ./read_core
import ./read_primitives
import ./sort_direction

{.pragma: rd, raises: [IOError, JmapReadError].}

# =============================================================================
# FilterOperator
# =============================================================================

proc readValue*(r: var JmapReader, v: var FilterOperator) {.rd.} =
  ## One of the three operators RFC 8620 §5.5 defines; any other is refused.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  case raw
  of "AND":
    v = foAnd
  of "OR":
    v = foOr
  of "NOT":
    v = foNot
  else:
    r.failWith(
      SerdeViolation(
        kind: svkEnumNotRecognised, enumTypeLabel: "FilterOperator", rawValue: move(raw)
      )
    )
  raw = ""
  r.refund(rawOctets)

template expectedKind*(T: type FilterOperator): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# Comparator
# =============================================================================

type ComparatorWire = object ## A comparator's members as sent.
  property*: PropertyName
  isAscending*: Opt[bool]
  collation*: Opt[string]

proc readValue(r: var JmapReader, v: var ComparatorWire) {.rd.} =
  ## Member names are wire names.
  r.readRecord(v)

proc collationOf*(
    r: var JmapReader, raw: Opt[string], v: var Opt[CollationAlgorithm]
) {.raises: [JmapReadError].} =
  ## An empty string is the RFC default, as absent; anything else goes
  ## through the collation's constructor.
  v = Opt.none(CollationAlgorithm)
  for text in raw:
    if text.len > 0:
      var outcome = parseCollationAlgorithm(text)
      case outcome.isOk
      of true:
        v = Opt.some(move(outcome.unsafeValue))
      of false:
        r.failAt(
          "collation",
          SerdeViolation(kind: svkFieldParserFailed, inner: move(outcome.unsafeError)),
        )

proc build(
    r: var JmapReader, wire: sink ComparatorWire, v: var Comparator
) {.raises: [JmapReadError].} =
  ## The comparator from its wire pieces, which die here.
  var collation = Opt.none(CollationAlgorithm)
  r.collationOf(wire.collation, collation)
  v = parseComparator(wire.property, sortDirectionFromWire(wire.isAscending), collation)

proc readValue*(r: var JmapReader, v: var Comparator) {.rd.} =
  ## A sort criterion (RFC 8620 §5.5). ``isAscending`` of the wrong kind
  ## reads as absent, the server default; ``collation`` likewise.
  let before = r.heldOctets
  var wire = default(ComparatorWire)
  readValue(r, wire)
  let wireOctets = r.heldOctets - before
  r.charge(2 * wireOctets)
  r.build(move(wire), v)
  r.refund(2 * wireOctets)

template expectedKind*(T: type Comparator): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# Filter[C]
# =============================================================================

type OperatorWire[C] = object
  ## An operator node's members as sent. It has no reader of its own: the
  ## filter's reader walks it with ``readRecord`` directly, as each frame
  ## between one level of filter and the next counts against the ceiling.
  operator*: FilterOperator
  conditions*: seq[Filter[C]]

proc failArity(
    r: var JmapReader, v: sink SerdeViolation
) {.noreturn, raises: [JmapReadError].} =
  ## The operands do not fit the operator; reported at ``conditions``.
  r.failAt("conditions", v)

proc build[C](
    r: var JmapReader, wire: sink OperatorWire[C], v: var Filter[C]
) {.raises: [JmapReadError].} =
  ## RFC 8620 §5.5: ``NOT`` takes exactly one operand, ``AND`` and ``OR`` one
  ## or more.
  let count = wire.conditions.len
  case wire.operator
  of foNot:
    if count != 1:
      r.failArity(
        SerdeViolation(kind: svkArrayLength, expectedLen: 1, actualLen: count)
      )
    for only in wire.conditions:
      v = filterNot(only)
  of foAnd, foOr:
    if count == 0:
      r.failArity(
        SerdeViolation(kind: svkEmptyRequired, emptyFieldLabel: "filter conditions")
      )
    var made =
      if wire.operator == foAnd:
        filterAnd(wire.conditions)
      else:
        filterOr(wire.conditions)
    case made.isOk
    of true:
      v = move(made.unsafeValue)
    of false:
      r.failInner(move(made.unsafeError))

template readOperator[C](r: var JmapReader, v: var Filter[C]) =
  ## An operator node and its operands. A template, so that a level of
  ## filter costs its own reader, the record walk and the list of operands:
  ## three frames for the two JSON levels of the object and its list.
  let before = r.heldOctets
  var wire = default(OperatorWire[C])
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  r.charge(2 * wireOctets)
  r.build(move(wire), v)
  r.refund(2 * wireOctets)

proc readCondition[C](r: var JmapReader, v: var Filter[C]) {.rd.} =
  ## A leaf, read by the condition's own reader.
  mixin readValue
  let before = r.heldOctets
  var condition = default(C)
  readValue(r, condition)
  let conditionOctets = r.heldOctets - before
  r.charge(conditionOctets)
  v = filterCondition(condition)
  condition = default(C)
  r.refund(conditionOctets)

proc readValue*[C](r: var JmapReader, v: var Filter[C]) {.rd.} =
  ## A filter tree (RFC 8620 §5.5): an object with an ``operator`` member is
  ## an operator node, any other object a condition, read by the reader of
  ## ``C`` resolved where the filter is decoded. Nesting is bounded by
  ## ``maxDepth``, which holds on the stack because a level of filter
  ## costs at most two frames per JSON level.
  r.expectKind(jkObject)
  if r.hasMemberAhead("operator"):
    r.readOperator(v)
  else:
    r.readCondition(v)

template expectedKind*[C](T: type Filter[C]): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# AddedItem
# =============================================================================

proc readValue*(r: var JmapReader, v: var AddedItem) {.rd.} =
  ## An item added to query results (RFC 8620 §5.6): its member names are
  ## its wire names, and both are required.
  r.readRecord(v)

template expectedKind*(T: type AddedItem): JsonKind =
  ## An object.
  discard $T
  jkObject
