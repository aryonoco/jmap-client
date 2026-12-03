# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serde-dependent test helpers, separated from mfixtures.nim to avoid
## coupling Layer 1 tests to Layer 2 serde modules.

import std/json

import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/serialisation/serde_helpers
import jmap_client/internal/types/validation
import jmap_client/internal/serialisation/read_core

proc intToJson*(c: int): JsonNode =
  ## Serialise an int condition to a JSON object for Filter[int] tests.
  ## Retained for the ``Filter[int].fromJson`` callback slot (the deserialiser
  ## still carries an explicit condition parser). Construction-side
  ## (``Filter[int].toJson``) picks up ``toJson*(c: int)`` below via ``mixin``.
  %*{"value": c}

proc toJson*(c: int): JsonNode =
  ## UFCS serialiser for ``int`` — the mixin-resolved path inside
  ## ``Filter[C].toJson`` uses this overload when ``C = int``. Same body as
  ## ``intToJson`` to keep the wire shape identical across both slots.
  %*{"value": c}

proc fromIntCondition*(
    n: JsonNode, path: JsonPath = emptyJsonPath()
): Result[int, SerdeViolation] =
  ## Deserialise a JSON object to int for Filter[int] tests.
  ?expectKind(n, JObject, path)
  let vNode = ?fieldJInt(n, "value", path)
  ok(vNode.getInt(0))

type IntCondition = object ## The wire shape of an ``int`` condition.
  value*: int64

proc readValue(
    r: var JmapReader, v: var IntCondition
) {.raises: [IOError, JmapReadError].} =
  ## A plain record: its member name is its wire name.
  r.readRecord(v)

proc readValue*(r: var JmapReader, v: var int) {.raises: [IOError, JmapReadError].} =
  ## Reads an ``int`` condition, ``{"value": n}``, for ``Filter[int]`` tests:
  ## the typed reader's counterpart of ``fromIntCondition``.
  var wire = IntCondition(value: 0)
  readValue(r, wire)
  v = int(wire.value)

template expectedKind*(T: type int): JsonKind =
  ## An ``int`` condition is an object.
  discard $T
  jkObject
