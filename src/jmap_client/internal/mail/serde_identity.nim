# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for Identity entity (RFC 8621 section 6).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../serialisation/serde_field_echo
import ../serialisation/serde_primitives
import ../types
import ./addresses
import ./identity
import ./serde_addresses

# Re-export the sibling address serde so the ``toJson`` of ``Identity`` /
# ``PartialIdentity`` resolves ``EmailAddress`` through the mixin chain at
# every callsite. Mirrors ``serde_email``'s
# re-export of its nested-type serde.
export serde_addresses

# =============================================================================
# Helpers
# =============================================================================

func emitMayDelete(node: JsonNode, authority: DeleteAuthority) =
  ## Emit ``mayDelete`` symmetric with ``parseMayDelete``: ``daUnreported``
  ## omits the key, ``daYes``/``daNo`` emit the boolean.
  case authority
  of daUnreported:
    discard
  of daYes:
    node["mayDelete"] = %true
  of daNo:
    node["mayDelete"] = %false

# =============================================================================
# Identity
# =============================================================================

func toJson*(ident: Identity): JsonNode =
  ## Serialise Identity to JSON. All fields emitted; replyTo/bcc as array or null.
  var node = newJObject()
  node["id"] = ident.id.toJson()
  node["name"] = %ident.name
  node["email"] = %ident.email
  for addrs in ident.replyTo:
    var arr = newJArray()
    for ea in addrs:
      arr.add(ea.toJson())
    node["replyTo"] = arr
  if ident.replyTo.isNone:
    node["replyTo"] = newJNull()
  for addrs in ident.bcc:
    var arr = newJArray()
    for ea in addrs:
      arr.add(ea.toJson())
    node["bcc"] = arr
  if ident.bcc.isNone:
    node["bcc"] = newJNull()
  node["textSignature"] = %ident.textSignature
  node["htmlSignature"] = %ident.htmlSignature
  node.emitMayDelete(ident.mayDelete)
  return node

# =============================================================================
# IdentityCreate
# =============================================================================

func toJson*(ic: IdentityCreate): JsonNode =
  ## Serialise IdentityCreate to JSON. Emits all 6 fields (no id or mayDelete).
  var node = newJObject()
  node["email"] = %ic.email
  node["name"] = %ic.name
  for addrs in ic.replyTo:
    var arr = newJArray()
    for ea in addrs:
      arr.add(ea.toJson())
    node["replyTo"] = arr
  if ic.replyTo.isNone:
    node["replyTo"] = newJNull()
  for addrs in ic.bcc:
    var arr = newJArray()
    for ea in addrs:
      arr.add(ea.toJson())
    node["bcc"] = arr
  if ic.bcc.isNone:
    node["bcc"] = newJNull()
  node["textSignature"] = %ic.textSignature
  node["htmlSignature"] = %ic.htmlSignature
  return node

# =============================================================================
# IdentityCreatedItem — Identity/set ``created[cid]`` payload (RFC 8620 §5.3)
# =============================================================================

func toJson*(item: IdentityCreatedItem): JsonNode =
  ## Serialise IdentityCreatedItem to JSON. Emits ``id`` always; ``mayDelete``
  ## only when reported (round-trips Stalwart's elision symmetrically).
  var node = newJObject()
  node["id"] = item.id.toJson()
  node.emitMayDelete(item.mayDelete)
  return node

# =============================================================================
# PartialIdentity (A4 + A3.6)
# =============================================================================

func toJson*(p: PartialIdentity): JsonNode =
  ## Emit a partial Identity echo — D5/D3.7 unidirectional serde
  ## symmetry. ``fekAbsent`` and ``Opt.none`` omit the key.
  var node = newJObject()
  for v in p.id:
    node["id"] = v.toJson()
  for v in p.name:
    node["name"] = v.toJson()
  for v in p.email:
    node["email"] = v.toJson()
  emitPartialFieldEcho[seq[EmailAddress]](node, "replyTo", p.replyTo)
  emitPartialFieldEcho[seq[EmailAddress]](node, "bcc", p.bcc)
  for v in p.textSignature:
    node["textSignature"] = v.toJson()
  for v in p.htmlSignature:
    node["htmlSignature"] = v.toJson()
  for v in p.mayDelete:
    node["mayDelete"] = v.toJson()
  return node
