# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Emitters for ``FieldEcho[T]`` / ``NoCreate``, consumed by every
## ``Partial*.toJson``. Their readers are in ``read_field_echo.nim``.
##
## The type definitions live in ``internal/types/field_echo.nim``; this
## L2 module hosts what depends on ``JsonNode``, keeping the L1 module free
## of it.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../types

# =============================================================================
# NoCreate — symmetric emit
# =============================================================================

func toJson*(n: NoCreate): JsonNode =
  ## D3.7 unidirectional serde symmetry. The library never produces a
  ## value through this path; the function exists so round-trip tests
  ## over ``SetResponse[NoCreate, _].toJson`` compile.
  discard n
  return newJObject()

# =============================================================================
# Helper templates — every Partial*.toJson uses these uniformly
# =============================================================================

template emitPartialFieldEcho*[T](node: JsonNode, key: string, fe: FieldEcho[T]) =
  ## Emit a ``FieldEcho`` — omit when ``fekAbsent``; emit null when
  ## ``fekNull``; emit the value via ``mixin T.toJson`` when ``fekValue``.
  mixin toJson
  case fe.kind
  of fekAbsent:
    discard
  of fekNull:
    node[key] = newJNull()
  of fekValue:
    node[key] = fe.value.toJson()
