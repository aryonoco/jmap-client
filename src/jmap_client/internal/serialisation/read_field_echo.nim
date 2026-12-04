# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of ``FieldEcho[T]`` and ``NoCreate`` (Layer 2).
##
## A ``FieldEcho`` member keeps the three states RFC 8620 gives a member
## whose ``null`` means something: a record leaves it absent until it is
## read, ``null`` reads as null, and a value of the expected kind as that
## value. A value of any other kind reads as absent, as an optional member of
## the wrong kind reads as none.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/field_echo
import ./read_core

{.pragma: rd, raises: [IOError, JmapReadError].}

proc readValue*[T](r: var JmapReader, v: var FieldEcho[T]) {.rd.} =
  ## Null, a value of ``expectedKind(T)``, or absent for any other kind,
  ## which is then skipped.
  mixin readValue, expectedKind
  let k = r.kind()
  if k == jkNull:
    r.readNull()
    v = fieldNull(T)
  elif k != expectedKind(T):
    r.skipValue()
    v = fieldAbsent(T)
  else:
    var item = default(T)
    readValue(r, item)
    v = FieldEcho[T](kind: fekValue, value: move(item))

template expectedKind*[T](E: type FieldEcho[T]): JsonKind =
  ## What the echoed value expects.
  mixin expectedKind
  discard $E
  expectedKind(T)

proc readValue*(r: var JmapReader, v: var NoCreate) {.raises: [JmapReadError].} =
  ## A ``created`` entry on a ``/set`` that creates nothing should not occur
  ## (RFC 8621 §7); it carries nothing of use, so whatever was sent is
  ## skipped unread.
  r.skipValue()
  v = NoCreate()

template expectedKind*(T: type NoCreate): JsonKind =
  ## An object, as any created entry is.
  discard $T
  jkObject
