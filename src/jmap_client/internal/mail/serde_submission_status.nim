# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serde for RFC 8621 §7 EmailSubmission status vocabulary: ``UndoStatus``,
## ``ParsedDeliveredState``, ``ParsedDisplayedState``, ``DeliveryStatus``
## and ``DeliveryStatusMap``.
##
## Direction of flow determines the surface. The two ``Parsed*`` open-world
## enums and ``DeliveryStatusMap`` flow server → client only and are read by
## ``read_submission_status``; this module holds the emitters:
##   * ``UndoStatus`` ships ``toJson`` because it appears client → server
##     inside ``EmailSubmissionFilterCondition`` (Step 12).
##   * ``DeliveryStatus`` ships ``toJson`` for the H24 canonicalisation
##     round-trip contract — CRLF/CR ingress is normalised to LF on
##     emission, with the exact ingress bytes preserved in
##     ``ParsedSmtpReply.raw``.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../types
import ./submission_envelope
import ./submission_status

# =============================================================================
# UndoStatus — RFC 8621 §7 ¶7 closed lifecycle enum
# =============================================================================

func toJson*(s: UndoStatus): JsonNode =
  ## Emit the backing string (``"pending"`` / ``"final"`` / ``"canceled"``).
  ## Only used client → server inside ``EmailSubmissionFilterCondition``.
  return %($s)

# =============================================================================
# DeliveryStatus — three-field composite; owns the SmtpReply parse
# =============================================================================

func toJson*(x: DeliveryStatus): JsonNode =
  ## Emit the canonical wire form (H24). ``smtpReply`` renders via
  ## ``renderSmtpReply`` — LF-terminated, no trailing whitespace;
  ## ingress CRLF is normalised out. ``delivered`` / ``displayed``
  ## round-trip via their preserved raw backing tokens.
  result = newJObject()
  result["smtpReply"] = %renderSmtpReply(x.smtpReply)
  result["delivered"] = %x.delivered.rawBacking
  result["displayed"] = %x.displayed.rawBacking

# =============================================================================
# DeliveryStatusMap — recipient-keyed delivery outcome table
# =============================================================================

func toJson*(m: DeliveryStatusMap): JsonNode =
  ## D3.7 unidirectional serde symmetry — required for the
  ## ``PartialEmailSubmission`` round-trip (the library never sends
  ## ``DeliveryStatusMap`` in production; this exists so the partial-echo
  ## ``toJson`` over ``FieldEcho[DeliveryStatusMap]`` resolves).
  result = newJObject()
  for mbx, ds in m.toWireMap.pairs:
    result[$mbx] = ds.toJson()
