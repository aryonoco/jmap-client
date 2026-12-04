# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serialisation for header sub-types (RFC 8621 section 4.1.2).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../serialisation/serde
import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../types
import ./headers
import ./addresses
import ./serde_addresses

# =============================================================================
# EmailHeader
# =============================================================================

func toJson*(eh: EmailHeader): JsonNode =
  ## Serialise EmailHeader to JSON object with ``name`` and ``value``.
  var node = newJObject()
  node["name"] = %eh.name
  node["value"] = %eh.value
  return node

# =============================================================================
# HeaderValue — toJson
# =============================================================================

func optSeqToJsonArray[T](opt: Opt[seq[T]]): JsonNode =
  ## Emit a JSON array — each element rendered via its ``toJson`` — when the
  ## option holds a value, or ``null`` when absent (RFC 8621 §4.1.3 wire
  ## shape for a requested single-instance header the message lacks).
  result = newJNull()
  for items in opt:
    var arr = newJArray()
    for item in items:
      arr.add(item.toJson())
    result = arr

func optStringSeqToJsonArray(opt: Opt[seq[string]]): JsonNode =
  ## Emit a JSON array of strings when the option holds a value, or ``null``
  ## when absent (RFC 8621 §4.1.3 absent single-instance wire shape).
  result = newJNull()
  for items in opt:
    var arr = newJArray()
    for s in items:
      arr.add(%s)
    result = arr

func toJson*(v: HeaderValue): JsonNode =
  ## Serialise HeaderValue to JSON. ``Opt.none`` on any variant produces
  ## ``null`` — RFC 8621 §4.1.3 wire shape for an absent single instance.
  case v.form
  of hfRaw:
    optStringToJsonOrNull(v.rawValue)
  of hfText:
    optStringToJsonOrNull(v.textValue)
  of hfAddresses:
    optSeqToJsonArray(v.addresses)
  of hfGroupedAddresses:
    optSeqToJsonArray(v.groups)
  of hfMessageIds:
    optStringSeqToJsonArray(v.messageIds)
  of hfDate:
    optToJsonOrNull(v.date)
  of hfUrls:
    optStringSeqToJsonArray(v.urls)

# =============================================================================
# BlueprintEmailHeaderName (Design §4.3.3)
# =============================================================================
# Distinct-string wire projection: ``toJson`` emits the wrapped lowercase
# name; the type is sent only, so it has no decoder. The
# wire-key composition (``"header:<name>:as<Form>[:all]"``) is performed
# at the consumer aggregate (``EmailBlueprint.toJson``), not here.

defineDistinctStringToJson(BlueprintEmailHeaderName)

# =============================================================================
# BlueprintBodyHeaderName (Design §4.4.3)
# =============================================================================

defineDistinctStringToJson(BlueprintBodyHeaderName)

# =============================================================================
# BlueprintHeaderMultiValue wire composition (Design §4.5.3)
# =============================================================================
# ``BlueprintHeaderMultiValue`` has no standalone wire identity: the wire-key
# (``"header:<name>[:as<Form>][:all]"``) is composed at the consumer
# aggregate, with the value serialised via ``blueprintMultiValueToJson``.
# ``multiLen`` is the cardinality probe callers use to set the ``:all``
# suffix. The seven ``neXxxToJson`` helpers stay private — they are the
# dispatcher's implementation detail.

func multiLen*(m: BlueprintHeaderMultiValue): int =
  ## Length of the underlying ``NonEmptySeq`` for any variant. The case
  ## object wraps seven differently-named fields, so no borrowed ``len``
  ## exists on ``BlueprintHeaderMultiValue`` directly.
  case m.form
  of hfRaw: m.rawValues.len
  of hfText: m.textValues.len
  of hfAddresses: m.addressLists.len
  of hfGroupedAddresses: m.groupLists.len
  of hfMessageIds: m.messageIdLists.len
  of hfDate: m.dateValues.len
  of hfUrls: m.urlLists.len

func composeHeaderKey*[T: BlueprintEmailHeaderName or BlueprintBodyHeaderName](
    name: T, form: HeaderForm, isAll: bool
): string =
  ## Compose ``"header:<name>[:as<Form>][:all]"``. Form suffix omitted for
  ## ``hfRaw`` (matches ``headers.nim`` ``toPropertyString`` convention).
  ## ``:all`` is appended iff ``multiLen > 1`` (decided by the caller).
  ## Generic over both header-name newtypes because the wire rule is one
  ## fact — the two types share the newtype for context safety, not for
  ## wire-shape divergence.
  result = "header:" & $name
  if form != hfRaw:
    result &= ":" & $form
  if isAll:
    result &= ":all"

func neStringToJson(ne: NonEmptySeq[string]): JsonNode =
  ## Cardinality 1 → JString; otherwise JArray of JString. Used for
  ## ``hfRaw`` and ``hfText`` variants.
  if ne.len == 1:
    return %ne.head
  result = newJArray()
  for v in ne:
    result.add(%v)

func neAddrListsToJson(ne: NonEmptySeq[seq[EmailAddress]]): JsonNode =
  ## Cardinality 1 → JArray of address objects; otherwise JArray of JArrays.
  if ne.len == 1:
    result = newJArray()
    for ea in ne.head:
      result.add(ea.toJson())
    return
  result = newJArray()
  for lst in ne:
    var inner = newJArray()
    for ea in lst:
      inner.add(ea.toJson())
    result.add(inner)

func neGroupListsToJson(ne: NonEmptySeq[seq[EmailAddressGroup]]): JsonNode =
  ## Cardinality 1 → JArray of group objects; otherwise JArray of JArrays.
  if ne.len == 1:
    result = newJArray()
    for g in ne.head:
      result.add(g.toJson())
    return
  result = newJArray()
  for lst in ne:
    var inner = newJArray()
    for g in lst:
      inner.add(g.toJson())
    result.add(inner)

func neStringSeqToJson(ne: NonEmptySeq[seq[string]]): JsonNode =
  ## Cardinality 1 → flat JArray of JString; otherwise JArray of JArrays.
  ## Used for ``hfMessageIds`` and ``hfUrls`` variants.
  if ne.len == 1:
    result = newJArray()
    for s in ne.head:
      result.add(%s)
    return
  result = newJArray()
  for lst in ne:
    var inner = newJArray()
    for s in lst:
      inner.add(%s)
    result.add(inner)

func neDateToJson(ne: NonEmptySeq[Date]): JsonNode =
  ## Cardinality 1 → JString (RFC 3339); otherwise JArray of JString.
  if ne.len == 1:
    return ne.head.toJson()
  result = newJArray()
  for d in ne:
    result.add(d.toJson())

func blueprintMultiValueToJson*(m: BlueprintHeaderMultiValue): JsonNode =
  ## Variant dispatcher for ``BlueprintHeaderMultiValue`` serialisation.
  ## Public because consumer aggregates (``EmailBlueprint.toJson``,
  ## ``BlueprintBodyPart.toJson``) compose the wire-key and pair it with
  ## the output of this dispatcher. The value has no standalone wire
  ## identity (Design §4.5.3).
  case m.form
  of hfRaw:
    neStringToJson(m.rawValues)
  of hfText:
    neStringToJson(m.textValues)
  of hfAddresses:
    neAddrListsToJson(m.addressLists)
  of hfGroupedAddresses:
    neGroupListsToJson(m.groupLists)
  of hfMessageIds:
    neStringSeqToJson(m.messageIdLists)
  of hfDate:
    neDateToJson(m.dateValues)
  of hfUrls:
    neStringSeqToJson(m.urlLists)
