# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for email address sub-types (RFC 8621 section 4.1.2.3-4).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../types
import ./addresses

# =============================================================================
# EmailAddress
# =============================================================================

func toJson*(ea: EmailAddress): JsonNode =
  ## Serialise EmailAddress to JSON. Name emitted as string or null.
  var node = newJObject()
  for name in ea.name:
    node["name"] = %name
  if ea.name.isNone:
    node["name"] = newJNull()
  node["email"] = %ea.email
  return node

# =============================================================================
# EmailAddressGroup
# =============================================================================

func toJson*(group: EmailAddressGroup): JsonNode =
  ## Serialise EmailAddressGroup to JSON. Name emitted as string or null.
  var node = newJObject()
  for name in group.name:
    node["name"] = %name
  if group.name.isNone:
    node["name"] = newJNull()
  var arr = newJArray()
  for ea in group.addresses:
    arr.add(ea.toJson())
  node["addresses"] = arr
  return node
