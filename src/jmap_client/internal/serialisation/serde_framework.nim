# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for JMAP framework types: FilterOperator, Comparator,
## Filter[C], and AddedItem (RFC 8620 sections 5.5, 5.6).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ./serde
import ./serde_helpers
import ./serde_primitives
import ../types

# =============================================================================
# FilterOperator
# =============================================================================

func toJson*(op: FilterOperator): JsonNode =
  ## Serialise FilterOperator to its RFC string.
  return %($op)

# =============================================================================
# Comparator
# =============================================================================

func toJson*(c: Comparator): JsonNode =
  ## Serialise Comparator to JSON (RFC 8620 section 5.5). ``isAscending`` is
  ## emitted per the comparator's ``direction`` (omitted for ``sdServerDefault``).
  var node = %*{"property": $c.property}
  emitSortDirection(node, c.direction)
  for col in c.collation:
    node["collation"] = %($col)
  return node

# =============================================================================
# Filter[C]
# =============================================================================

func toJson*[C](f: Filter[C]): JsonNode =
  ## Serialise Filter[C] to JSON. Leaf condition ``C.toJson`` resolves via
  ## ``mixin`` at the caller's instantiation scope — every entity that uses
  ## ``Filter[C]`` must have ``C.toJson`` in import scope at the builder
  ## call site. The recursive ``child.toJson()`` call dispatches back to
  ## this overload for nested operator nodes (same-module lookup, no mixin
  ## needed).
  mixin toJson
  case f.kind
  of fkCondition:
    return f.condition.toJson()
  of fkOperator:
    var conditions = newJArray()
    for child in operands(f):
      conditions.add(child.toJson())
    return %*{"operator": $f.operator, "conditions": conditions}

# =============================================================================
# AddedItem
# =============================================================================

func toJson*(item: AddedItem): JsonNode =
  ## Serialise AddedItem to JSON (RFC 8620 section 5.6).
  return %*{"id": $item.id, "index": item.index.toInt64}
