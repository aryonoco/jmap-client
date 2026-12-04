# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serde for the RFC 8621 §7 EmailSubmission entity, creation blueprint,
## update algebra, filter + comparator, and ``IdOrCreationRef`` map key.
##
## ``AnyEmailSubmission`` and ``EmailSubmissionCreatedItem`` are received
## only and are read by ``read_email_submission``.
##
## Surface:
##   * ``toJson`` for ``PartialEmailSubmission`` (A4 + A3.6 D7 —
##     receive-only at the public surface; ``toJson`` exists for D3.7
##     round-trip symmetry).
##   * ``toJson``-only: ``EmailSubmissionBlueprint``,
##     ``EmailSubmissionUpdate``, ``NonEmptyEmailSubmissionUpdates``,
##     ``EmailSubmissionFilterCondition``, ``EmailSubmissionComparator``,
##     ``IdOrCreationRef``.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../serialisation/serde_field_echo
import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../types
import ./email_submission
import ./submission_envelope
import ./submission_status
import ./serde_email
import ./serde_email_update
import ./serde_submission_envelope
import ./serde_submission_status

# Re-export the sibling serde modules so the ``toJson`` of
# ``PartialEmailSubmission`` resolves the emitters of ``Envelope`` /
# ``DeliveryStatusMap`` / ``UndoStatus`` at every callsite, and so the
# implicit-Email/set arm of ``addEmailSubmissionSet`` finds the emitters of
# ``serde_email``.
export serde_submission_envelope
export serde_submission_status
export serde_email

# =============================================================================
# IdOrCreationRef — creation-reference key for onSuccessUpdate/Destroy maps
# =============================================================================

func idOrCreationRefWireKey*(r: IdOrCreationRef): string =
  ## Raw wire string form — the ``Id`` verbatim or ``"#"`` +
  ## ``CreationId`` per RFC 8620 §5.3 / RFC 8621 §7.5 ¶3. Exported for
  ## Table-key stringification by the compound builder, where the
  ## wrapping ``JsonNode`` layer is unnecessary.
  case r.kind
  of icrDirect:
    # invariant: kind == icrDirect proves Ok
    $r.asDirectRef.get()
  of icrCreation:
    # invariant: kind == icrCreation proves Ok
    "#" & $r.asCreationRef.get()

func toJson*(r: IdOrCreationRef): JsonNode =
  ## JSON string form of ``idOrCreationRefWireKey`` — used when
  ## ``IdOrCreationRef`` appears as a list element (e.g.,
  ## ``onSuccessDestroyEmail``) rather than a map key.
  return %idOrCreationRefWireKey(r)

func toJson*(v: NonEmptyOnSuccessUpdateEmail): JsonNode =
  ## Flatten to RFC 8621 §7.5 ¶3 wire shape
  ## ``{idOrCreationRefKey: patchObj, ...}``. Non-empty + distinct-key
  ## invariants enforced by ``parseNonEmptyOnSuccessUpdateEmail``.
  var node = newJObject()
  for k, patchSet in v.toTable:
    node[idOrCreationRefWireKey(k)] = patchSet.toJson()
  return node

func toJson*(v: NonEmptyOnSuccessDestroyEmail): JsonNode =
  ## Flatten to RFC 8621 §7.5 ¶3 wire shape
  ## ``[idOrCreationRefKey, ...]``.
  var arr = newJArray()
  for r in v.asSeq:
    arr.add(%idOrCreationRefWireKey(r))
  return arr

# =============================================================================
# EmailSubmissionBlueprint — /set create value
# =============================================================================

func toJson*(bp: EmailSubmissionBlueprint): JsonNode =
  ## RFC 8621 §7.5 create value: ``{identityId, emailId, envelope?}``.
  ## Absent ``envelope`` is omitted entirely — the server synthesises it
  ## from the referenced Email's headers per §7.5 ¶4 (RFC 8620 §5.3 also
  ## mandates the client MUST omit any server-only property; the blueprint
  ## carries none by design, so there is nothing additional to strip).
  var node = newJObject()
  node["identityId"] = bp.identityId.toJson()
  node["emailId"] = bp.emailId.toJson()
  for env in bp.envelope:
    node["envelope"] = env.toJson()
  return node

# =============================================================================
# EmailSubmissionUpdate / NonEmptyEmailSubmissionUpdates — /set update value
# =============================================================================

when EmailSubmissionUpdateVariantKind.low != EmailSubmissionUpdateVariantKind.high:
  {.
    error:
      "a new EmailSubmissionUpdate variant was added; rewrite toJson as a case dispatch"
  .}

func toJson*(u: EmailSubmissionUpdate): (string, JsonNode) =
  ## Emit one PatchObject entry as ``(JSON-Pointer key, wire value)``. RFC
  ## 8620 §5.3 PatchObject keys carry an implicit leading ``/``, so the
  ## bare ``"undoStatus"`` is spec-conformant. The module-scope ``when``
  ## guard above breaks the build the moment a second
  ## ``EmailSubmissionUpdateVariantKind`` is introduced — that is the
  ## signal to rewrite this body as a ``case`` dispatch. Today's single-
  ## arm form is direct because nimalyzer forbids a ``case`` with fewer
  ## than two branches, and the ``tno_asserts_in_src`` compliance test
  ## forbids runtime ``doAssert`` calls in ``src/`` even inside
  ## ``static:`` (invariants belong in the type system).
  discard u
  ("undoStatus", %"canceled")

func toJson*(us: NonEmptyEmailSubmissionUpdates): JsonNode =
  ## Wire shape ``{subId: {patchKey: patchVal, ...}, ...}``. The L1
  ## container maps one ``EmailSubmissionUpdate`` per id, so each inner
  ## PatchObject has exactly one key — today ``undoStatus``.
  var node = newJObject()
  for id, update in pairs(us.toTable):
    let (key, value) = update.toJson()
    var patch = newJObject()
    patch[key] = value
    node[$id] = patch
  return node

# =============================================================================
# EmailSubmissionFilterCondition — /query filter (RFC 8621 §7.3)
# =============================================================================

func emitNonEmptyIdArray(node: JsonNode, key: string, opt: Opt[NonEmptyIdSeq]) =
  ## Sparse emission: ``Opt.none`` leaves the key out; ``Opt.some`` expands
  ## the non-empty id sequence to a JSON array.
  for v in opt:
    var arr = newJArray()
    for id in v:
      arr.add(id.toJson())
    node[key] = arr

func toJson*(fc: EmailSubmissionFilterCondition): JsonNode =
  ## Sparse-emission filter condition. ``Opt.none`` fields disappear from
  ## the wire entirely — same convention as ``EmailFilterCondition``.
  ## ``NonEmptyIdSeq`` is stricter than the RFC (G37): the wire permits
  ## empty arrays but an empty filter list matches nothing, almost always
  ## a client bug. Strictness on the client side is RFC-compliant.
  var node = newJObject()
  node.emitNonEmptyIdArray("identityIds", fc.identityIds)
  node.emitNonEmptyIdArray("emailIds", fc.emailIds)
  node.emitNonEmptyIdArray("threadIds", fc.threadIds)
  for v in fc.undoStatus:
    node["undoStatus"] = v.toJson()
  for v in fc.before:
    node["before"] = v.toJson()
  for v in fc.after:
    node["after"] = v.toJson()
  return node

# =============================================================================
# EmailSubmissionComparator — /query sort criterion (RFC 8621 §7.3)
# =============================================================================

func toJson*(c: EmailSubmissionComparator): JsonNode =
  ## Emit ``rawProperty`` verbatim — it is authoritative for ``esspOther``
  ## vendor tokens and equal to ``$c.property`` for the three RFC-defined
  ## properties (``emailId``, ``threadId``, ``sentAt``). The wire token is
  ## ``sentAt``, deliberately NOT the entity field name ``sendAt`` (G19,
  ## an RFC quirk preserved verbatim). ``isAscending`` is emitted per
  ## ``direction`` (omitted for ``sdServerDefault``); ``collation`` is sparse.
  var node = newJObject()
  node["property"] = %c.rawProperty
  emitSortDirection(node, c.direction)
  for col in c.collation:
    node["collation"] = %($col)
  return node

# =============================================================================
# PartialEmailSubmission (A4 + A3.6)
# =============================================================================

func toJson*(p: PartialEmailSubmission): JsonNode =
  ## Emit a partial EmailSubmission echo — D5/D3.7 unidirectional serde
  ## symmetry. ``fekAbsent`` and ``Opt.none`` omit the key.
  var node = newJObject()
  for v in p.id:
    node["id"] = v.toJson()
  for v in p.identityId:
    node["identityId"] = v.toJson()
  for v in p.emailId:
    node["emailId"] = v.toJson()
  for v in p.threadId:
    node["threadId"] = v.toJson()
  emitPartialFieldEcho[Envelope](node, "envelope", p.envelope)
  for v in p.sendAt:
    node["sendAt"] = v.toJson()
  for v in p.undoStatus:
    node["undoStatus"] = v.toJson()
  emitPartialFieldEcho[DeliveryStatusMap](node, "deliveryStatus", p.deliveryStatus)
  for v in p.dsnBlobIds:
    node["dsnBlobIds"] = v.toJson()
  for v in p.mdnBlobIds:
    node["mdnBlobIds"] = v.toJson()
  return node
