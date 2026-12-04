# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of an EmailSubmission's status (RFC 8621 §7): the undo status,
## the two per-recipient states, one recipient's delivery status and the map
## of them by recipient.
##
## ``undoStatus`` is a closed set: an unknown value is a violation, as it
## must be for the lifecycle the submission's type is indexed on. The two
## per-recipient states are open: an unknown one lands in its catch-all arm
## with the wire token kept. The SMTP reply is parsed once, here.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import std/strutils

import ../types/wire_containers
import ../serialisation/read_core
import ./read_submission_envelope
import ./submission_mailbox
import ./submission_status

# The generic map reader finds the mailbox's key reader by mixin where it is
# instantiated; an instance made earlier elsewhere is reused, so the import
# alone may count as unused. Re-exported, it always counts.
export read_submission_envelope

{.pragma: rd, raises: [IOError, JmapReadError].}

const
  messageOctets = 96 ## Longer than any message the reply's parser composes.
  copiesPerReply = 10
    ## Copies of a reply's text the parser may hold at once: two normalised
    ## forms while one is built, its lines four times over, the text it
    ## assembles and the copy it keeps.
  octetsPerLine = 512
    ## What the parser may hold per line beyond the text: an entry in each
    ## of its lists of lines, codes and status codes, those lists' growth,
    ## and the header of each copy of the line.

func plusOctets(a, b: int): int =
  ## ``a + b`` for non-negative operands, held at ``int.high``.
  if a > int.high - max(b, 0):
    int.high
  else:
    a + max(b, 0)

func timesOctets(factor, octets: int): int =
  ## ``factor`` copies of ``octets``, held at ``int.high``.
  if factor > 0 and octets > int.high div factor:
    int.high
  else:
    factor * max(octets, 0)

# =============================================================================
# UndoStatus
# =============================================================================

proc readValue*(r: var JmapReader, v: var UndoStatus) {.rd.} =
  ## ``pending``, ``final`` or ``canceled``, exactly; anything else is
  ## refused with the value as sent.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let status = undoStatusOf(raw)
  case status.isOk
  of true:
    v = status.unsafeValue
  of false:
    r.failWith(
      SerdeViolation(
        kind: svkEnumNotRecognised, enumTypeLabel: "UndoStatus", rawValue: move(raw)
      )
    )
  raw = ""
  r.refund(rawOctets)

template expectedKind*(T: type UndoStatus): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# ParsedDeliveredState, ParsedDisplayedState
# =============================================================================

template readState(r: var JmapReader, v: untyped, parser: untyped) =
  ## A state through its total parser, which keeps a copy of the token and
  ## normalises another for its lookup. The string read is then dropped.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let copy = stringOctets(raw.len)
  r.charge(timesOctets(2, copy))
  v = parser(raw)
  raw = ""
  r.refund(plusOctets(copy, rawOctets))

proc readValue*(r: var JmapReader, v: var ParsedDeliveredState) {.rd.} =
  ## ``delivered``; an unknown token is ``dsOther``.
  r.readState(v, parseDeliveredState)

template expectedKind*(T: type ParsedDeliveredState): JsonKind =
  ## A string.
  discard $T
  jkString

proc readValue*(r: var JmapReader, v: var ParsedDisplayedState) {.rd.} =
  ## ``displayed``; an unknown token is ``dpOther``.
  r.readState(v, parseDisplayedState)

template expectedKind*(T: type ParsedDisplayedState): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# The SMTP reply, DeliveryStatus, DeliveryStatusMap
# =============================================================================

func lineCount(raw: string): int =
  ## Lines the parser may split ``raw`` into: one more than its line breaks,
  ## where CR LF is one break and a CR or LF alone is another.
  1 + raw.count('\r') + raw.count('\n') - raw.count("\r\n")

func replyWork(raw: string): int =
  ## What ``parseSmtpReply`` may allocate on ``raw``, or its refusal, which
  ## holds a copy of ``raw``.
  plusOctets(
    plusOctets(
      timesOctets(copiesPerReply, stringOctets(raw.len)),
      timesOctets(octetsPerLine, lineCount(raw)),
    ),
    stringOctets(messageOctets),
  )

proc readValue(r: var JmapReader, v: var ParsedSmtpReply) {.rd.} =
  ## ``smtpReply`` (RFC 5321 §4.2, with an RFC 3463 enhanced code). The
  ## parsed reply keeps the text as sent and its text lines joined; the
  ## string read is dropped.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let work = replyWork(raw)
  r.charge(work)
  var outcome = parseSmtpReply(raw)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  let kept = plusOctets(stringOctets(v.raw.len), stringOctets(v.text.len))
  raw = ""
  r.refund(plusOctets(work - kept, rawOctets))

proc readValue*(r: var JmapReader, v: var DeliveryStatus) {.rd.} =
  ## One recipient's status: all three members are required.
  r.readRecord(v)

template expectedKind*(T: type DeliveryStatus): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var DeliveryStatusMap) {.rd.} =
  ## Statuses by recipient, in wire order; a recipient is a mailbox read
  ## leniently. The map read is handed over whole.
  var m = default(WireMap[RFC5321Mailbox, DeliveryStatus])
  readValue(r, m)
  v = deliveryStatusMapFromOwned(move(m))

template expectedKind*(T: type DeliveryStatusMap): JsonKind =
  ## An object.
  discard $T
  jkObject
