# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Emission helpers for L2 serde — optional values as JSON or ``null``,
## and the sort direction's ``isAscending`` key. Consumed by sibling L2
## modules and by direct in-tree callers under `internal/protocol/` and
## `internal/mail/`.
##
## L2-private. Reach from in-tree callers via direct H10 import.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../types

func optToJsonOrNull*[T](opt: Opt[T]): JsonNode =
  ## Convert an optional value to JSON via ``toJson`` when present, or
  ## ``newJNull()`` when absent. Call site:
  ## ``node[key] = opt.optToJsonOrNull()``.
  result = newJNull()
  for val in opt:
    result = val.toJson()

func optStringToJsonOrNull*(opt: Opt[string]): JsonNode =
  ## Convert an optional string to a JSON string when present, or
  ## ``newJNull()`` when absent. Specialised because ``string`` has no
  ## ``toJson`` overload in this codebase (``%`` is the idiom).
  result = newJNull()
  for val in opt:
    result = %val

func emitSortDirection*(node: JsonNode, direction: SortDirection) =
  ## Map a ``SortDirection`` onto the optional RFC 8620 §5.5 ``isAscending``
  ## key: ``sdServerDefault`` omits it, ``sdAscending`` emits ``true``,
  ## ``sdDescending`` emits ``false``. The single wire-mapping site shared by
  ## all three comparator types (functional-core "translation at the boundary").
  case direction
  of sdServerDefault:
    discard
  of sdAscending:
    node["isAscending"] = %true
  of sdDescending:
    node["isAscending"] = %false
