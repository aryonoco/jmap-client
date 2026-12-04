# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Primitive emitters — `string`/`bool`/`seq[T]`/`Table[K,V]`/`WireMap[K,V]`
## toJson, the `defineDistinct*` templates that generate per-newtype
## overloads, the 11 instantiations for the L1 distinct types (Id,
## AccountId, JmapState, MethodCallId, CreationId, BlobId, PropertyName,
## Date, UTCDate, UnsignedInt, JmapInt), and `MaxChanges`. The receive side
## is the typed reader (`read_primitives`).
##
## L2-private. Reach from in-tree callers via direct H10 import.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../types
import ./serde

# =============================================================================
# Primitive ``string``/``bool`` toJson — feed the mixin-uniform helpers in
# ``serde_field_echo.nim`` for ``Opt[string]`` / ``Opt[bool]`` /
# ``FieldEcho[string]`` partial fields.
# =============================================================================

func toJson*(s: string): JsonNode =
  ## Serialise ``string`` to a JSON string node.
  return newJString(s)

func toJson*(b: bool): JsonNode =
  ## Serialise ``bool`` to a JSON boolean node.
  return newJBool(b)

# =============================================================================
# Generic ``seq[T]`` toJson — element type resolves via ``mixin``
# =============================================================================

func toJson*[T](xs: seq[T]): JsonNode =
  ## Emit a ``seq[T]`` as a JSON array via ``mixin T.toJson``. Empty seq
  ## emits ``[]``.
  mixin toJson
  result = newJArray()
  for x in xs:
    result.add(x.toJson())

# =============================================================================
# Generic ``Table[K, V]`` and ``WireMap[K, V]`` toJson — keys via ``$``,
# values via ``mixin V.toJson``
# =============================================================================

func toJson*[K, V](tbl: Table[K, V]): JsonNode =
  ## Emit a ``Table[K, V]`` as a JSON object. Keys serialise via ``$``
  ## (``K`` is ``Id``/``PartId``/``HeaderPropertyKey`` — all carry a
  ## ``$`` yielding the wire token); values via ``mixin V.toJson``. Empty
  ## table emits ``{}``.
  mixin toJson
  result = newJObject()
  for k, v in tbl.pairs:
    result[$k] = v.toJson()

func toJson*[K, V](m: WireMap[K, V]): JsonNode =
  ## Emit a ``WireMap[K, V]`` as a JSON object, in wire order. Keys
  ## serialise via ``$``, values via ``mixin V.toJson``.
  mixin toJson
  result = newJObject()
  for k, v in m.pairs:
    result[$k] = v.toJson()

# =============================================================================
# Serde templates for distinct types
# =============================================================================
#
# Each template generates a concrete toJson overload.

template defineDistinctStringToJson*(T: typedesc) =
  ## Generates a ``toJson`` overload that serialises a string-backed
  ## sealed type to a JSON string node. The type must expose ``$`` —
  ## supplied by ``defineSealedStringOps`` / ``defineSealedOpaqueStringOps``.
  func toJson*(x: T): JsonNode =
    ## Serialise sealed string type to JSON string.
    return %($x)

template defineDistinctIntToJson*(T: typedesc, asInt: untyped) =
  ## Generates a ``toJson`` overload that serialises a sealed int type
  ## to a JSON integer node via the given projection (e.g. ``toInt64``).
  func toJson*(x: T): JsonNode =
    ## Serialise sealed int type to JSON integer.
    return %asInt(x)

# --- toJson: distinct string types ---

defineDistinctStringToJson(Id)
defineDistinctStringToJson(AccountId)
defineDistinctStringToJson(JmapState)
defineDistinctStringToJson(MethodCallId)
defineDistinctStringToJson(CreationId)
defineDistinctStringToJson(BlobId)
defineDistinctStringToJson(PropertyName)
defineDistinctStringToJson(Date)
defineDistinctStringToJson(UTCDate)

# --- toJson: distinct int types ---

defineDistinctIntToJson(UnsignedInt, toInt64)
defineDistinctIntToJson(JmapInt, toInt64)

# --- toJson: MaxChanges ---

func toJson*(x: MaxChanges): JsonNode =
  ## Serialise MaxChanges to JSON integer.
  return %x.toInt64
