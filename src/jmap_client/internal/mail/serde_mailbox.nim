# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for Mailbox entity and supporting types (RFC 8621 §2).
## MailboxCreate is toJson-only — creation models flow client-to-server only.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../serialisation/serde_field_echo
import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../types
import ./mailbox

# =============================================================================
# MailboxRole
# =============================================================================

func toJson*(r: MailboxRole): JsonNode =
  ## Serialise ``MailboxRole`` to its RFC 8621 §2 wire identifier. For the
  ## ten well-known kinds this is the enum backing string; for ``mrOther``
  ## it is the captured vendor-extension identifier.
  return %r.identifier

# =============================================================================
# MailboxIdSet
# =============================================================================

func toJson*(ms: MailboxIdSet): JsonNode =
  ## Serialise MailboxIdSet as ``{"id": true, ...}``. Empty set yields ``{}``.
  var node = newJObject()
  for id in ms:
    node[$id] = newJBool(true)
  return node

# =============================================================================
# NonEmptyMailboxIdSet (Part E §4.2)
# =============================================================================
# Creation-context distinct HashSet: toJson-only per R1-3. The non-empty
# invariant is guaranteed by ``parseNonEmptyMailboxIdSet`` at construction;
# the serialiser simply projects the backing set onto the ``{id: true, ...}``
# wire shape — identical to ``MailboxIdSet`` but retyped at the signature.

func toJson*(ms: NonEmptyMailboxIdSet): JsonNode =
  ## Serialise NonEmptyMailboxIdSet as ``{"id": true, ...}``. Wire shape
  ## matches ``MailboxIdSet``; the non-empty invariant is enforced at
  ## construction, not here.
  var node = newJObject()
  for id in ms:
    node[$id] = newJBool(true)
  return node

# =============================================================================
# MailboxRights
# =============================================================================

func toJson*(mr: MailboxRights): JsonNode =
  ## Serialise MailboxRights to JSON with all 9 boolean fields.
  var node = newJObject()
  node["mayReadItems"] = %mr.mayReadItems
  node["mayAddItems"] = %mr.mayAddItems
  node["mayRemoveItems"] = %mr.mayRemoveItems
  node["maySetSeen"] = %mr.maySetSeen
  node["maySetKeywords"] = %mr.maySetKeywords
  node["mayCreateChild"] = %mr.mayCreateChild
  node["mayRename"] = %mr.mayRename
  node["mayDelete"] = %mr.mayDelete
  node["maySubmit"] = %mr.maySubmit
  return node

# =============================================================================
# Mailbox
# =============================================================================

func toJsonForFixture*(mbx: Mailbox): JsonNode =
  ## TEST-FIXTURE ONLY. Emits null for every Opt.none, which is NOT a
  ## conformant /get response (RFC 8620 §5.1 returns only the requested
  ## properties, absent not null). Production code never serialises a full
  ## Email/Mailbox — receive models are decoded by the Partial* readers and
  ## re-emitted via Partial*.toJson, which omit absent fields. The distinct
  ## name prevents accidental reuse as a response serialiser.
  ##
  ## All fields emitted; parentId/role as value or null.
  var node = newJObject()
  node["id"] = mbx.id.toJson()
  node["name"] = %mbx.name
  for pid in mbx.parentId:
    node["parentId"] = pid.toJson()
  if mbx.parentId.isNone:
    node["parentId"] = newJNull()
  for r in mbx.role:
    node["role"] = r.toJson()
  if mbx.role.isNone:
    node["role"] = newJNull()
  node["sortOrder"] = mbx.sortOrder.toJson()
  node["totalEmails"] = mbx.totalEmails.toJson()
  node["unreadEmails"] = mbx.unreadEmails.toJson()
  node["totalThreads"] = mbx.totalThreads.toJson()
  node["unreadThreads"] = mbx.unreadThreads.toJson()
  node["myRights"] = mbx.myRights.toJson()
  node["isSubscribed"] = %mbx.isSubscribed
  return node

# =============================================================================
# MailboxCreatedItem — Mailbox/set ``created[cid]`` payload (RFC 8620 §5.3)
# =============================================================================

func toJson*(item: MailboxCreatedItem): JsonNode =
  ## Serialise ``MailboxCreatedItem`` to JSON. Emits ``id`` always; the
  ## five server-set fields only when present (round-trips Stalwart's
  ## elision symmetrically — Postel's law on send too).
  var node = newJObject()
  node["id"] = item.id.toJson()
  for v in item.totalEmails:
    node["totalEmails"] = v.toJson()
  for v in item.unreadEmails:
    node["unreadEmails"] = v.toJson()
  for v in item.totalThreads:
    node["totalThreads"] = v.toJson()
  for v in item.unreadThreads:
    node["unreadThreads"] = v.toJson()
  for v in item.myRights:
    node["myRights"] = v.toJson()
  return node

# =============================================================================
# MailboxCreate
# =============================================================================

func toJson*(mc: MailboxCreate): JsonNode =
  ## Serialise MailboxCreate to JSON. ``parentId`` is always emitted
  ## (value or null) because the wire shape distinguishes "top-level
  ## mailbox" (null) from "nested under X" (value). ``role`` and
  ## ``sortOrder`` are emitted only when explicitly set: Stalwart
  ## accepts both omitted and explicit-null/zero forms, but James 3.9
  ## treats either field as a server-set property and rejects creation
  ## with ``invalidArguments`` whenever they appear in the payload
  ## (``MailboxSetMethod.scala`` allow-list). RFC 8621 §2.5 leaves
  ## both as optional client suggestions, so omitting them when the
  ## caller did not supply a value is RFC-conformant on both targets.
  var node = newJObject()
  node["name"] = %mc.name
  for pid in mc.parentId:
    node["parentId"] = pid.toJson()
  if mc.parentId.isNone:
    node["parentId"] = newJNull()
  for r in mc.role:
    node["role"] = r.toJson()
  if mc.sortOrder.toInt64 != 0:
    node["sortOrder"] = mc.sortOrder.toJson()
  node["isSubscribed"] = %mc.isSubscribed
  return node

# =============================================================================
# MailboxUpdate
# =============================================================================

func toJson*(u: MailboxUpdate): (string, JsonNode) =
  ## Emit the ``(wire-key, wire-value)`` pair for a single Mailbox update.
  ## RFC 8621 §2 settable Mailbox properties are whole-value replace — each
  ## variant maps to exactly one top-level property, no sub-path flattening.
  case u.kind
  of muSetName:
    ("name", %u.name)
  of muSetParentId:
    ("parentId", u.parentId.optToJsonOrNull())
  of muSetRole:
    ("role", u.role.optToJsonOrNull())
  of muSetSortOrder:
    ("sortOrder", u.sortOrder.toJson())
  of muSetIsSubscribed:
    ("isSubscribed", %u.isSubscribed)

func toJson*(us: MailboxUpdateSet): JsonNode =
  ## Flatten the validated update-set to an RFC 8620 §5.3 wire patch.
  ## ``initMailboxUpdateSet`` has already rejected duplicate target
  ## properties, so blind aggregation cannot shadow a prior entry.
  var node = newJObject()
  for u in us.asSeq:
    let (key, value) = u.toJson()
    node[key] = value
  return node

func toJson*(upd: NonEmptyMailboxUpdates): JsonNode =
  ## Flatten the whole-container update algebra to the RFC 8620 §5.3
  ## wire ``update`` value — ``{mailboxId: patchObj, ...}``.
  ## ``parseNonEmptyMailboxUpdates`` has already enforced non-empty
  ## input and distinct ids, so blind aggregation cannot shadow a
  ## prior entry.
  var node = newJObject()
  for id, patchSet in upd.toTable:
    node[$id] = patchSet.toJson()
  return node

# =============================================================================
# PartialMailbox (A4 + A3.6)
# =============================================================================

func emitPartialMailboxCore(node: JsonNode, p: PartialMailbox) =
  ## Identity + classification fields of ``PartialMailbox`` for ``toJson``.
  ## Extracted so the public ``toJson`` stays under the cyclomatic
  ## complexity ceiling.
  for v in p.id:
    node["id"] = v.toJson()
  for v in p.name:
    node["name"] = v.toJson()
  emitPartialFieldEcho[Id](node, "parentId", p.parentId)
  emitPartialFieldEcho[MailboxRole](node, "role", p.role)
  for v in p.sortOrder:
    node["sortOrder"] = v.toJson()
  for v in p.isSubscribed:
    node["isSubscribed"] = v.toJson()
  for v in p.myRights:
    node["myRights"] = v.toJson()

func emitPartialMailboxCounts(node: JsonNode, p: PartialMailbox) =
  ## Count fields of ``PartialMailbox`` for ``toJson``.
  for v in p.totalEmails:
    node["totalEmails"] = v.toJson()
  for v in p.unreadEmails:
    node["unreadEmails"] = v.toJson()
  for v in p.totalThreads:
    node["totalThreads"] = v.toJson()
  for v in p.unreadThreads:
    node["unreadThreads"] = v.toJson()

func toJson*(p: PartialMailbox): JsonNode =
  ## Emit a partial Mailbox echo — only the fields whose ``Opt`` is
  ## ``Some`` or whose ``FieldEcho`` is ``fekValue`` / ``fekNull``.
  ## ``fekAbsent`` and ``Opt.none`` omit the key entirely (D5/D3.7).
  result = newJObject()
  emitPartialMailboxCore(result, p)
  emitPartialMailboxCounts(result, p)
