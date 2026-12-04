# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for Keyword and KeywordSet (RFC 8621 §4.1.1).
## Keywords serialise as JSON strings. KeywordSet serialises as a JSON object
## mapping keyword strings to ``true`` (RFC 8621 patch-object pattern).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../serialisation/serde_primitives
import ./keyword

defineDistinctStringToJson(Keyword)

func toJson*(ks: KeywordSet): JsonNode =
  ## Serialise KeywordSet as ``{"keyword": true, ...}``. Empty set yields ``{}``.
  var node = newJObject()
  for kw in ks:
    node[$kw] = newJBool(true)
  return node
