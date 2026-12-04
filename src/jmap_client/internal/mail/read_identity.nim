# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the Identity entity (RFC 8621 §6): the full record, the sparse
## projection and the payload of a created identity.
##
## Several members of a full identity may be omitted on the wire and are held
## with a default: the name and the two signatures default to the empty
## string, and ``mayDelete``, which Stalwart 0.15.5 omits, to
## ``daUnreported``. Each reads as its default when absent, ``null`` or of
## the wrong kind, as an optional member reads as none. Nothing here passes
## through a constructor: what is read is moved into the value.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_field_echo
import ../serialisation/read_primitives
import ./addresses
import ./identity
import ./read_addresses

# The generic list and optional readers find the address reader by mixin
# where they are instantiated; an instance made earlier elsewhere is reused,
# so the import alone may count as unused. Re-exported, it always counts.
export read_addresses

{.pragma: rd, raises: [IOError, JmapReadError].}

type
  IdentityWire = object ## A full identity's members as sent.
    id*: Id
    name*: Opt[string]
    # RFC 8621 §6.1 makes ``email`` a String with no non-empty rule. Cyrus
    # 3.12.2 sends an empty one for a server-default identity; any string is
    # accepted.
    email*: string
    replyTo*: Opt[seq[EmailAddress]]
    bcc*: Opt[seq[EmailAddress]]
    textSignature*: Opt[string]
    htmlSignature*: Opt[string]
    mayDelete*: Opt[bool]

  CreatedWire = object ## A created identity's members as sent.
    id*: Id
    mayDelete*: Opt[bool]

func orEmpty(o: sink Opt[string]): string =
  ## The string held, moved out, or the empty default.
  var held = o
  case held.isOk
  of true:
    move(held.unsafeValue)
  of false:
    ""

func authority(o: Opt[bool]): DeleteAuthority =
  ## ``mayDelete`` as sent, or ``daUnreported`` when it was not.
  case o.isOk
  of true:
    if o.unsafeValue: daYes else: daNo
  of false:
    daUnreported

proc readValue*(r: var JmapReader, v: var Identity) {.rd.} =
  ## A full identity: its id and address are required.
  var wire = default(IdentityWire)
  r.readRecord(wire)
  v = Identity(
    id: move(wire.id),
    name: orEmpty(move(wire.name)),
    email: move(wire.email),
    replyTo: move(wire.replyTo),
    bcc: move(wire.bcc),
    textSignature: orEmpty(move(wire.textSignature)),
    htmlSignature: orEmpty(move(wire.htmlSignature)),
    mayDelete: authority(wire.mayDelete),
  )

template expectedKind*(T: type Identity): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var IdentityCreatedItem) {.rd.} =
  ## What Identity/set sends back for a created identity: its id, and
  ## ``mayDelete`` when the server reports it.
  var wire = default(CreatedWire)
  r.readRecord(wire)
  v = IdentityCreatedItem(id: move(wire.id), mayDelete: authority(wire.mayDelete))

template expectedKind*(T: type IdentityCreatedItem): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var PartialIdentity) {.rd.} =
  ## A sparse projection: every member may be omitted, and ``replyTo`` and
  ## ``bcc`` keep ``null`` apart from absent.
  r.readRecord(v)

template expectedKind*(T: type PartialIdentity): JsonKind =
  ## An object.
  discard $T
  jkObject
