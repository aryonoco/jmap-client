# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the parsed address forms (RFC 8621 §4.1.2.3, §4.1.2.4). The
## display name is optional: absent, ``null`` or of the wrong kind, it reads
## as none.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../serialisation/read_core
import ./addresses

{.pragma: rd, raises: [IOError, JmapReadError].}

type AddressWire = object ## An address's members as sent.
  name*: Opt[string]
  email*: string

proc readValue*(r: var JmapReader, v: var EmailAddress) {.rd.} =
  ## An address. The constructor copies both strings, so a second copy of
  ## what was read is charged for the call; once the wire pieces die, their
  ## charge stands for the copy. Its one refusal holds nothing it allocates.
  let before = r.heldOctets
  var wire = default(AddressWire)
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  r.charge(wireOctets)
  var outcome = parseEmailAddress(wire.email, wire.name)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  r.refund(wireOctets)

template expectedKind*(T: type EmailAddress): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var EmailAddressGroup) {.rd.} =
  ## A group: its member names are its wire names, and it carries no
  ## invariant beyond its members' own.
  r.readRecord(v)

template expectedKind*(T: type EmailAddressGroup): JsonKind =
  ## An object.
  discard $T
  jkObject
