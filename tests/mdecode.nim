# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Test-side decode helper: the tests reach the typed reader through the
## same door the library does, from either a ``JsonNode`` literal (the
## shape the existing fixtures hold) or wire text.

{.push raises: [].}

import std/json

import results

import jmap_client/internal/serialisation/decode
import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/types/limits

export decode, limits

func prefixed(path: JsonPath, v: SerdeViolation): SerdeViolation =
  ## ``v`` with ``path`` in front of its own path, as if the literal had
  ## been decoded where ``path`` points.
  result = v
  result.path = JsonPath(rawValue: path.rawValue & v.path.rawValue)

proc fromWire*[T](
    target: typedesc[T], node: JsonNode, path = emptyJsonPath()
): Result[T, SerdeViolation] =
  ## Renders the literal, decodes it under ``defaultLimits()`` and puts
  ## ``path`` in front of a violation's own path. A nil node, which the tree
  ## decoders refused as absent, renders as an empty body: on the wire there
  ## is nothing else it could be.
  let text =
    if node.isNil:
      ""
    else:
      $node
  let decoded = decodeBody[target](text, defaultLimits())
  if decoded.isOk:
    let value = decoded.get().value
    ok(value)
  else:
    err(prefixed(path, decoded.error().violation))

proc fromWireText*[T](
    target: typedesc[T], text: string, limits = defaultLimits()
): Result[T, DecodeError] =
  ## Decodes wire text as it stands, octet for octet.
  let decoded = decodeBody[target](text, limits)
  if decoded.isOk:
    let value = decoded.get().value
    ok(value)
  else:
    err(decoded.error())
