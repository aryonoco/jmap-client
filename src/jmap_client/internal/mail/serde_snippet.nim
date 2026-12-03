# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for SearchSnippet (RFC 8621 §5).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ./snippet

func toJson*(ss: SearchSnippet): JsonNode =
  ## Serialise SearchSnippet to JSON. Emits all fields always (D5):
  ## ``Opt.none`` emits null.
  var node = newJObject()
  node["emailId"] = ss.emailId.toJson()
  node["subject"] = ss.subject.optStringToJsonOrNull()
  node["preview"] = ss.preview.optStringToJsonOrNull()
  return node
