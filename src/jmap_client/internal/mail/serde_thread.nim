# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for Thread entity (RFC 8621 section 3).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../serialisation/serde_primitives
import ../types
import ./thread

# =============================================================================
# Thread
# =============================================================================

func toJson*(t: thread.Thread): JsonNode =
  ## Serialise Thread to JSON. Emits id and emailIds array.
  var node = newJObject()
  node["id"] = t.id.toJson()
  var arr = newJArray()
  for eid in t.emailIds:
    arr.add(eid.toJson())
  node["emailIds"] = arr
  return node

# =============================================================================
# PartialThread (A3.6) — Thread has no /set per RFC 8621 §3, partial is
# sparse /get only.
# =============================================================================

func toJson*(p: PartialThread): JsonNode =
  ## Emit a partial Thread echo — D3.7 unidirectional serde symmetry.
  ## ``Opt.none`` omits the key entirely.
  var node = newJObject()
  for v in p.id:
    node["id"] = v.toJson()
  for v in p.emailIds:
    node["emailIds"] = v.toJson()
  return node
