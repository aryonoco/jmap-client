# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of a keyword and of a keyword set (RFC 8621 §4.1.1), and of the
## shape such a set shares with the mailbox id set: an object whose member
## names are the items and whose every value is ``true``.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../serialisation/read_core
import ./keyword

{.pragma: rd, raises: [IOError, JmapReadError].}

proc keywordOf(
    r: var JmapReader, raw: string, v: var Keyword
) {.raises: [JmapReadError].} =
  ## ``raw`` through the lenient constructor. It keeps a lower-cased copy,
  ## or its refusal keeps ``raw``: one copy either way, charged first.
  r.charge(stringOctets(raw.len))
  var outcome = parseKeywordFromServer(raw)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))

proc readValue*(r: var JmapReader, v: var Keyword) {.rd.} =
  ## A keyword as the server sent it. The string read is dropped once the
  ## constructor has its copy.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  r.keywordOf(raw, v)
  raw = ""
  r.refund(rawOctets)

proc readKey*(
    r: var JmapReader, raw: string, v: var Keyword
) {.raises: [JmapReadError].} =
  ## A keyword named by a member; the name is the reader's own buffer.
  r.keywordOf(raw, v)

template expectedKind*(T: type Keyword): JsonKind =
  ## A string.
  discard $T
  jkString

proc readTrue(r: var JmapReader, label: string) {.rd.} =
  ## The value of a set's member: ``true``. A ``false`` would say the item
  ## is not in the set, which the wire never says this way.
  r.expectKind(jkBool)
  var flag = false
  readValue(r, flag)
  if not flag:
    r.failWith(
      SerdeViolation(
        kind: svkEnumNotRecognised, enumTypeLabel: label, rawValue: "false"
      )
    )

proc readTrueSet*[T](r: var JmapReader, label: string, v: var WireSet[T]) {.rd.} =
  ## An object of ``item: true`` members, counted, charged for the items
  ## and the index together, and built once; a repeated item collapses to
  ## the first. ``label`` names what a ``false`` value would have been.
  mixin readKey
  r.expectKind(jkObject)
  let count = r.countAhead()
  r.charge(wireSetOctets(T, count))
  var items = newSeqOfCap[T](count)
  r.forMembers(wireKey):
    if items.len >= count:
      r.failWith(
        SerdeViolation(
          kind: svkSyntax, syntaxDetail: "more items than the scanner counted"
        )
      )
    var item = default(T)
    r.withMember(wireKey):
      readKey(r, wireKey, item)
      r.readTrue(label)
    items.add move(item)
  v = wireSetFromOwned(move(items))

proc readValue*(r: var JmapReader, v: var KeywordSet) {.rd.} =
  ## ``{"keyword": true, ...}``; the set read is handed over whole.
  var items = default(WireSet[Keyword])
  r.readTrueSet("keyword value", items)
  v = keywordSetFromOwned(move(items))

template expectedKind*(T: type KeywordSet): JsonKind =
  ## An object.
  discard $T
  jkObject
