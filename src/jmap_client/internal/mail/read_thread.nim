# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the Thread entity and its sparse projection (RFC 8621 §3).

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_primitives
import ./thread

{.pragma: rd, raises: [IOError, JmapReadError].}

type ThreadWire = object ## A thread's members as sent.
  id*: Id
  emailIds*: seq[Id]

proc readValue*(r: var JmapReader, v: var thread.Thread) {.rd.} =
  ## A thread holds at least one email. The constructor copies the id and
  ## the list, charged for the call; once the wire pieces die, their charge
  ## stands for the copy. Its one refusal holds nothing it allocates.
  let before = r.heldOctets
  var wire = default(ThreadWire)
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  r.charge(wireOctets)
  var outcome = parseThread(wire.id, wire.emailIds)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  r.refund(wireOctets)

template expectedKind*(T: type thread.Thread): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var PartialThread) {.rd.} =
  ## A sparse projection: either member may be omitted.
  r.readRecord(v)

template expectedKind*(T: type PartialThread): JsonKind =
  ## An object.
  discard $T
  jkObject
