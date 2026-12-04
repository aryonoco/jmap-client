# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## JSON serialisation for EmailSubmission envelope types — RFC 5321
## address primitives, SMTP parameters, envelope composites, and
## recipient lists. Implements RFC 8621 §7.3 ``Address`` and
## ``Envelope`` wire formats.
##
## Sibling serde modules (Steps 11 and 12) build on this one:
##   - ``serde_submission_status.nim`` consumes ``RFC5321Mailbox``
##     serde for ``DeliveryStatusMap`` keys.
##   - ``serde_email_submission.nim`` consumes ``Envelope`` serde
##     for the entity read model and creation blueprint.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/strutils

import ../serialisation/serde_primitives
import ../types
import ../types/validation
import ./submission_envelope
import ./submission_param

# =============================================================================
# Local helpers — error-rail bridging, NOTIFY join
# =============================================================================

func notifyFlagsToWire(flags: set[DsnNotifyFlag]): string =
  ## Joins the NOTIFY flag set to the RFC 3461 §4.1 wire form.
  ## ``dnfNever`` short-circuits because ``notifyParam`` has already
  ## enforced its mutex with the other three; if the set somehow carries
  ## both, returning ``NEVER`` alone is the only spec-valid serialisation.
  if dnfNever in flags:
    return "NEVER"
  var parts: seq[string] = @[]
  for f in flags - {dnfNever}:
    parts.add($f)
  return parts.join(",")

# =============================================================================
# Distinct primitive ser/de — RFC5321Mailbox, RFC5321Keyword
# =============================================================================

defineDistinctStringToJson(RFC5321Mailbox)

defineDistinctStringToJson(RFC5321Keyword)

# =============================================================================
# SubmissionParam value codecs — twelve variants, each ``String|null``
# =============================================================================

func paramValueScalar(p: SubmissionParam): Opt[JsonNode] =
  ## Wire value for the scalar arms (BODY / SIZE / ENVID / RET); ``Opt.none``
  ## when ``p`` is none of them. Split out of ``paramValueToJson`` to keep
  ## each block under the cyclomatic-complexity bound.
  for e in p.asBody:
    return Opt.some(%($e))
  for o in p.asSize:
    return Opt.some(%($o.toInt64))
  for s in p.asEnvid:
    return Opt.some(%s)
  for r in p.asRet:
    return Opt.some(%($r))
  Opt.none(JsonNode)

func paramValueDsnAndHold(p: SubmissionParam): Opt[JsonNode] =
  ## Wire value for the DSN / FUTURERELEASE arms (NOTIFY / ORCPT / HOLDFOR /
  ## HOLDUNTIL); ``Opt.none`` when ``p`` is none of them.
  for n in p.asNotify:
    return Opt.some(%notifyFlagsToWire(n.flags))
  for oc in p.asOrcpt:
    return Opt.some(%($oc[0] & ";" & oc[1]))
  for h in p.asHoldFor:
    return Opt.some(%($h.toInt64))
  for d in p.asHoldUntil:
    return Opt.some(%($d))
  Opt.none(JsonNode)

func paramValueByPriorityExt(p: SubmissionParam): Opt[JsonNode] =
  ## Wire value for the remaining arms (BY / MT-PRIORITY / extension);
  ## ``Opt.none`` when ``p`` is none of them.
  for by in p.asBy:
    return Opt.some(%($by[0].toInt64 & ";" & $by[1]))
  for m in p.asMtPriority:
    return Opt.some(%($m.toInt))
  for ext in p.asExtension:
    # `case .isOk of true: .unsafeValue` — strict-safe (case proves the
    # discriminator) AND panic-free (unsafeValue bypasses withAssertOk, no
    # raiseResultDefect path). `.get()` would panic under --panics:on if
    # the invariant failed, ending the host process — catastrophic for the
    # FFI C ABI.
    return Opt.some(
      case ext[1].isOk
      of true:
        %ext[1].unsafeValue
      of false:
        newJNull()
    )
  Opt.none(JsonNode)

func paramValueToJson(p: SubmissionParam): JsonNode =
  ## Emits the wire value side of one ``SubmissionParam``. RFC 8621
  ## §7.3.2 constrains values to ``String|null``; numeric parameters ride
  ## as JSON strings of decimal digits, never JSON ints. ``SMTPUTF8`` is
  ## the sole valueless variant; it is guarded first, and the remaining arms
  ## are dispatched across three grouped helpers (exactly one fires).
  if p.kind == spkSmtpUtf8:
    return newJNull()
  for v in paramValueScalar(p):
    return v
  for v in paramValueDsnAndHold(p):
    return v
  for v in paramValueByPriorityExt(p):
    return v
  newJNull()

# --- Per-variant deserialisers ---------------------------------------------

# =============================================================================
# SubmissionParams ser/de
# =============================================================================

func toJson*(params: SubmissionParams): JsonNode =
  ## Emits the ``parameters`` wire object: one ``key: value`` entry per
  ## ``SubmissionParam``, with the wire key from ``SubmissionParamKind``
  ## backing strings (or ``extName`` for the open-world variant).
  var obj = newJObject()
  for key, param in pairs(params.toWireMap):
    let wireKey =
      case key.kind
      of spkExtension:
        $key.extName
      of spkBody, spkSmtpUtf8, spkSize, spkEnvid, spkRet, spkNotify, spkOrcpt,
          spkHoldFor, spkHoldUntil, spkBy, spkMtPriority:
        $key.kind
    obj[wireKey] = paramValueToJson(param)
  return obj

# =============================================================================
# SubmissionAddress ser/de
# =============================================================================

func toJson*(a: SubmissionAddress): JsonNode =
  ## Serialise ``SubmissionAddress`` as RFC 8621 §7.3 ``Address`` object:
  ## ``{"email": <mailbox>, "parameters": <object|null>}``.
  var obj = newJObject()
  obj["email"] = toJson(a.mailbox)
  # Strict-safe & panic-free — see spkExtension serialiser above.
  case a.parameters.isOk
  of true:
    obj["parameters"] = toJson(a.parameters.unsafeValue)
  of false:
    obj["parameters"] = newJNull()
  return obj

# =============================================================================
# ReversePath ser/de
# =============================================================================

func toJson*(p: ReversePath): JsonNode =
  ## Serialise the ``mailFrom`` reverse path. The null path renders as
  ## ``{"email": "", "parameters": <object|null>}``; a concrete mailbox
  ## delegates to ``SubmissionAddress.toJson``.
  case p.kind
  of rpkNullPath:
    var obj = newJObject()
    obj["email"] = %""
    # Strict-safe & panic-free — see spkExtension serialiser above.
    case p.nullPathParams.isOk
    of true:
      obj["parameters"] = toJson(p.nullPathParams.unsafeValue)
    of false:
      obj["parameters"] = newJNull()
    return obj
  of rpkMailbox:
    return toJson(p.sender)

# =============================================================================
# NonEmptyRcptList ser/de
# =============================================================================

func toJson*(nr: NonEmptyRcptList): JsonNode =
  ## Serialise as a JSON array of ``Address`` objects.
  var arr = newJArray()
  for a in items(nr):
    arr.add(toJson(a))
  return arr

# =============================================================================
# Envelope ser/de
# =============================================================================

func toJson*(e: Envelope): JsonNode =
  ## RFC 8621 §7.3 ``Envelope``: ``{"mailFrom": ..., "rcptTo": [...]}``.
  var obj = newJObject()
  obj["mailFrom"] = toJson(e.mailFrom)
  obj["rcptTo"] = toJson(e.rcptTo)
  return obj
