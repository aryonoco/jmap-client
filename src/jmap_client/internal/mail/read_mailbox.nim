# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the Mailbox entity and what it holds (RFC 8621 §2): the role,
## the rights, the full record, the sparse projection, the payload of a
## created mailbox, and the mailbox id set an Email carries.
##
## The records whose member names are their wire names are read straight
## into the value; only the role and the id set pass through a constructor.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_field_echo
import ../serialisation/read_primitives
import ./mailbox
import ./read_keyword

{.pragma: rd, raises: [IOError, JmapReadError].}

const messageOctets = 96 ## Longer than any message the role's constructor composes.

# =============================================================================
# MailboxRole
# =============================================================================

func roleWork(raw: string): int =
  ## What the role's constructor may allocate: its lower-cased copy and the
  ## normalised copy its kind lookup makes, or a refusal holding the role
  ## and its message.
  let one = stringOctets(raw.len)
  let copies =
    if one > int.high div 2:
      int.high
    else:
      2 * one
  if copies > int.high - stringOctets(messageOctets):
    int.high
  else:
    copies + stringOctets(messageOctets)

proc readValue*(r: var JmapReader, v: var MailboxRole) {.rd.} =
  ## A role, lower-cased; a vendor role keeps its lower-cased name.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let work = roleWork(raw)
  r.charge(work)
  var outcome = parseMailboxRole(raw)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  let kept =
    if v.kind == mrOther:
      stringOctets(raw.len)
    else:
      0
  raw = ""
  r.refund(work - kept + rawOctets)

template expectedKind*(T: type MailboxRole): JsonKind =
  ## A string.
  discard $T
  jkString

# =============================================================================
# MailboxIdSet
# =============================================================================

proc readValue*(r: var JmapReader, v: var MailboxIdSet) {.rd.} =
  ## ``{"id": true, ...}``; the set read is handed over whole.
  var items = default(WireSet[Id])
  r.readTrueSet("mailbox id value", items)
  v = mailboxIdSetFromOwned(move(items))

template expectedKind*(T: type MailboxIdSet): JsonKind =
  ## An object.
  discard $T
  jkObject

# =============================================================================
# MailboxRights, Mailbox, PartialMailbox, MailboxCreatedItem
# =============================================================================

proc readValue*(r: var JmapReader, v: var MailboxRights) {.rd.} =
  ## The nine rights, each required.
  r.readRecord(v)

template expectedKind*(T: type MailboxRights): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var Mailbox) {.rd.} =
  ## A full mailbox. RFC 8621 §2 requires a name of at least one character.
  r.readRecord(v)
  if v.name.len == 0:
    r.failAt("name", SerdeViolation(kind: svkEmptyRequired, emptyFieldLabel: "name"))

template expectedKind*(T: type Mailbox): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var PartialMailbox) {.rd.} =
  ## A sparse projection: every member may be omitted, and ``parentId`` and
  ## ``role`` keep ``null`` apart from absent.
  r.readRecord(v)

template expectedKind*(T: type PartialMailbox): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var MailboxCreatedItem) {.rd.} =
  ## What Mailbox/set sends back for a created mailbox: its id, and the
  ## server-set members Stalwart omits.
  r.readRecord(v)

template expectedKind*(T: type MailboxCreatedItem): JsonKind =
  ## An object.
  discard $T
  jkObject
