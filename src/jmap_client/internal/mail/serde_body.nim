# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for body sub-types (RFC 8621 sections 4.1.4, 4.6).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../types
import ./body
import ./headers
import ./serde_headers

# =============================================================================
# PartId
# =============================================================================

defineDistinctStringToJson(PartId)

# =============================================================================
# EmailBodyPart — toJson
# =============================================================================

func emitLanguageOrNull(node: var JsonNode, opt: Opt[seq[string]]) =
  ## Emit optional language array as value when present, null when absent.
  if opt.isSome:
    var arr = newJArray()
    for lang in opt.get():
      arr.add(%lang)
    node["language"] = arr
  else:
    node["language"] = newJNull()

func toJsonImpl(part: EmailBodyPart, depth: int): JsonNode =
  ## Recursive depth-limited serialisation of EmailBodyPart.
  var node = newJObject()
  node["type"] = %part.contentType
  if depth <= 0:
    return node

  # Shared fields — headers always emitted
  var headersArr = newJArray()
  for eh in part.headers:
    headersArr.add(eh.toJson())
  node["headers"] = headersArr

  # Optional strings: Opt.none → null
  node["name"] = part.name.optStringToJsonOrNull()
  node["charset"] = part.charset.optStringToJsonOrNull()
  if part.disposition.isSome:
    node["disposition"] = %($part.disposition.get())
  else:
    node["disposition"] = newJNull()
  node["cid"] = part.cid.optStringToJsonOrNull()
  emitLanguageOrNull(node, part.language)
  node["location"] = part.location.optStringToJsonOrNull()
  node["size"] = part.size.toJson()

  # Branch-specific — case on isMultipart (not if) for strictCaseObjects.
  case part.isMultipart
  of true:
    var subPartsArr = newJArray()
    for child in part.subParts:
      subPartsArr.add(toJsonImpl(child, depth - 1))
    node["subParts"] = subPartsArr
  of false:
    node["partId"] = part.partId.toJson()
    node["blobId"] = part.blobId.toJson()

  return node

func toJson*(part: EmailBodyPart): JsonNode =
  ## Serialise EmailBodyPart to JSON. Recursive with depth limit for totality.
  return toJsonImpl(part, MaxBodyPartDepth)

# =============================================================================
# EmailBodyValue
# =============================================================================

func toJson*(bv: EmailBodyValue): JsonNode =
  ## Serialise EmailBodyValue to JSON. Always emits all three fields.
  var node = newJObject()
  node["value"] = %bv.value
  node["isEncodingProblem"] = %bv.isEncodingProblem
  node["isTruncated"] = %bv.isTruncated
  return node

# =============================================================================
# BlueprintBodyValue — toJson only (creation type, R1-3)
# =============================================================================

func toJson*(v: BlueprintBodyValue): JsonNode =
  ## Serialise BlueprintBodyValue to ``{"value": "..."}`` (Design §4.1.3).
  ## Sent only — creation types are unidirectional.
  return %*{"value": v.value}

# =============================================================================
# BlueprintBodyPart — toJson only (creation type, Decision C31)
# =============================================================================

func emitOpt(node: var JsonNode, key: string, opt: Opt[string]) =
  ## Emit optional string field only when present; omit when absent.
  for val in opt:
    node[key] = %val

func emitLanguage(node: var JsonNode, opt: Opt[seq[string]]) =
  ## Emit optional language array only when present; omit when absent.
  for langs in opt:
    var arr = newJArray()
    for lang in langs:
      arr.add(%lang)
    node["language"] = arr

func emitLeafContent(node: var JsonNode, leaf: BlueprintLeafPart) =
  ## Emit the content reference of a leaf part. An inline leaf emits only
  ## its ``partId`` — the value itself is harvested by
  ## ``EmailBlueprint.toJson`` into the top-level ``bodyValues`` object; a
  ## blob-ref leaf emits the reference plus the metadata it declares.
  case leaf.source
  of bpsInline:
    for partId in leaf.partId:
      node["partId"] = partId.toJson()
  of bpsBlobRef:
    for blobId in leaf.blobId:
      node["blobId"] = blobId.toJson()
    for val in leaf.size:
      node["size"] = val.toJson()
    for val in leaf.charset:
      node["charset"] = %val

func bpToJsonImpl(bp: BlueprintBodyPart): JsonNode =
  ## Recursive serialisation of BlueprintBodyPart. Unbounded by construction:
  ## ``parseEmailBlueprint`` rejects trees exceeding ``MaxBodyPartDepth``
  ## via ``ebcBodyPartDepthExceeded``, so a well-typed blueprint's tree is
  ## guaranteed to fit the stack budget.
  var node = newJObject()
  node["type"] = %bp.contentType

  # Shared optional fields: OMIT when Opt.none (not null)
  emitOpt(node, "name", bp.name)
  for d in bp.disposition:
    node["disposition"] = %($d)
  emitOpt(node, "cid", bp.cid)
  emitLanguage(node, bp.language)
  emitOpt(node, "location", bp.location)

  # extraHeaders (Design §5.2): wire-key composed here per §4.5.3 — the
  # multi-value type has no standalone wire identity.
  for name, mv in bp.extraHeaders:
    let isAll = multiLen(mv) > 1
    node[composeHeaderKey(name, mv.form, isAll)] = blueprintMultiValueToJson(mv)

  # Branch-specific. A container emits "subParts" even when empty, so the
  # branch cannot collapse into an unconditional walk of the (neutral-empty)
  # children; a leaf always carries content, so its loop body runs once.
  case bp.isMultipart
  of true:
    var subPartsArr = newJArray()
    for child in bp.subParts:
      subPartsArr.add(bpToJsonImpl(child))
    node["subParts"] = subPartsArr
  of false:
    for leaf in bp.leaf:
      emitLeafContent(node, leaf)

  return node

func toJson*(bp: BlueprintBodyPart): JsonNode =
  ## Serialise BlueprintBodyPart to JSON. ``Opt.none`` fields are omitted
  ## (not emitted as null). Bounded by construction — see ``bpToJsonImpl``.
  return bpToJsonImpl(bp)
