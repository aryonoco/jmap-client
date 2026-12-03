# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the method-result shapes (RFC 8620 §5.1-§5.6). A result that
## carries no entity records is read whole. One that does (``/get``,
## ``/set``, ``/copy``) is read first as its head: its plain members, and for
## each entity record only where it sits in the body. Each record is then
## decoded from its own slice by ``decode_methods``, so that a fault inside
## one costs that one record.
##
## Where the std/json decoder forgave a member whose value its constructor
## refuses (a ``/set`` state, a query's ``total``), the member is read as a
## ``Forgiven`` value and the refusal reads as none.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/errors
import ../types/framework
import ../types/identifiers
import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_primitives
import ../serialisation/read_framework
import ../serialisation/read_errors
import ./methods

export read_primitives, read_framework, read_errors

{.pragma: rd, raises: [IOError, JmapReadError].}

const decimalOctets = 20
  ## The longest decimal rendering of an ``int64``, which an integer
  ## constructor puts into its refusal.

type
  Forgiven*[T] = object
    ## A member whose constructor may refuse what the wire sent: the tree
    ## decoder read a refusal as none, and so does the reader.
    value*: Opt[T]

  ObjectSpan* = object
    ## Where an object value sits in the body; any other kind reads as none
    ## through ``Opt``.
    span*: Span

  KeyedEntries*[K, V] = object
    ## An object's members in wire order, repeats kept, so that the values
    ## can be moved out rather than copied.
    entries*: seq[tuple[key: K, value: V]]

  IdProbe* = object
    ## An entity record's own ``id``, wherever it stands among its members;
    ## every other member is skipped unread.
    id*: Opt[Id]

  GetHead* = object
    ## A ``/get`` result before its records are decoded: the plain members,
    ## and where each record of ``list`` sits.
    accountId*: AccountId
    state*: JmapState
    list*: seq[Span]
    notFound*: Opt[seq[Id]]

  SetHead* = object
    ## A ``/set`` result before its echoes are decoded: the plain members,
    ## the set errors, and where each echo sits.
    accountId*: AccountId
    oldState*: Opt[Forgiven[JmapState]]
    newState*: Opt[Forgiven[JmapState]]
    created*: Opt[WireMap[string, Span]]
    notCreated*: Opt[KeyedEntries[CreationId, SetError]]
    updated*: Opt[WireMap[string, Opt[ObjectSpan]]]
    notUpdated*: Opt[KeyedEntries[Id, SetError]]
    destroyed*: Opt[seq[Id]]
    notDestroyed*: Opt[KeyedEntries[Id, SetError]]

  CopyHead* = object
    ## A ``/copy`` result before its echoes are decoded: the plain members,
    ## the set errors, and where each echo sits.
    fromAccountId*: AccountId
    accountId*: AccountId
    oldState*: Opt[Forgiven[JmapState]]
    newState*: Opt[Forgiven[JmapState]]
    created*: Opt[WireMap[string, Span]]
    notCreated*: Opt[KeyedEntries[CreationId, SetError]]

  QueryHead = object ## A ``/query`` result as sent.
    accountId*: AccountId
    queryState*: JmapState
    canCalculateChanges*: bool
    position*: UnsignedInt
    ids*: seq[Id]
    total*: Opt[Forgiven[UnsignedInt]]
    limit*: Opt[Forgiven[UnsignedInt]]

  QueryChangesHead = object ## A ``/queryChanges`` result as sent.
    accountId*: AccountId
    oldQueryState*: JmapState
    newQueryState*: JmapState
    total*: Opt[Forgiven[UnsignedInt]]
    removed*: seq[Id]
    added*: seq[AddedItem]

func forgiven*[T](o: sink Opt[Forgiven[T]]): Opt[T] =
  ## None when the member was absent, of the wrong kind, or refused.
  var held = o
  case held.isOk
  of true:
    move(held.unsafeValue.value)
  of false:
    Opt.none(T)

# =============================================================================
# Forgiven members
# =============================================================================

proc readValue*(r: var JmapReader, v: var Forgiven[JmapState]) {.rd.} =
  ## A state through its constructor; a refusal, and the copy it holds, is
  ## dropped.
  let before = r.heldOctets
  var raw = ""
  readValue(r, raw)
  let rawOctets = r.heldOctets - before
  let copyOctets = stringOctets(raw.len)
  r.charge(copyOctets)
  var outcome = parseJmapState(raw)
  raw = ""
  case outcome.isOk
  of true:
    v.value = Opt.some(move(outcome.unsafeValue))
    r.refund(rawOctets)
  of false:
    v.value = Opt.none(JmapState)
    r.refund(rawOctets + copyOctets)

template expectedKind*(T: type Forgiven[JmapState]): JsonKind =
  ## A string.
  discard $T
  jkString

proc readValue*(r: var JmapReader, v: var Forgiven[UnsignedInt]) {.rd.} =
  ## An unsigned integer through its constructor; one too wide for 64 bits,
  ## or refused, reads as none. Only a refusal allocates, the rendered
  ## number, and it is dropped at once.
  var raw = Opt.none(int64)
  r.readInt64OrNone(raw)
  v.value = Opt.none(UnsignedInt)
  for n in raw:
    r.charge(stringOctets(decimalOctets))
    let outcome = parseUnsignedInt(n)
    r.refund(stringOctets(decimalOctets))
    for u in outcome.values:
      v.value = Opt.some(u)

template expectedKind*(T: type Forgiven[UnsignedInt]): JsonKind =
  ## An integer.
  discard $T
  jkInteger

# =============================================================================
# Where things sit
# =============================================================================

proc readValue*(r: var JmapReader, v: var ObjectSpan) {.rd.} =
  ## The object's place in the body; nothing inside it is read.
  readValue(r, v.span)

template expectedKind*(T: type ObjectSpan): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*[K, V](r: var JmapReader, v: var KeyedEntries[K, V]) {.rd.} =
  ## Counted, charged and allocated once, like a map but without its index.
  mixin readValue, readKey
  r.expectKind(jkObject)
  let count = r.countAhead()
  r.charge(seqOctets(count, sizeof(tuple[key: K, value: V])))
  var entries = newSeqOfCap[tuple[key: K, value: V]](count)
  r.forMembers(wireKey):
    if entries.len >= count:
      r.failWith(
        SerdeViolation(
          kind: svkSyntax, syntaxDetail: "more members than the scanner counted"
        )
      )
    var k = default(K)
    var item = default(V)
    r.withMember(wireKey):
      readKey(r, wireKey, k)
      readValue(r, item)
    entries.add (key: move(k), value: move(item))
  v.entries = move(entries)

template expectedKind*[K, V](T: type KeyedEntries[K, V]): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var IdProbe) {.rd.} =
  ## Only ``id``; an entity that is not an object, or whose ``id`` its
  ## constructor refuses, fails the read.
  r.readRecord(v)

# =============================================================================
# Heads of the results that carry entity records
# =============================================================================

proc readValue*(r: var JmapReader, v: var GetHead) {.rd.} =
  ## ``list`` is required; ``notFound`` that is not a list reads as none.
  r.readRecord(v)

proc readValue*(r: var JmapReader, v: var SetHead) {.rd.} =
  ## Every rail may be omitted, and one of the wrong kind reads as empty.
  r.readRecord(v)

proc readValue*(r: var JmapReader, v: var CopyHead) {.rd.} =
  ## Both account ids are required.
  r.readRecord(v)

# =============================================================================
# Results read whole
# =============================================================================

proc readValue*[T](r: var JmapReader, v: var ChangesResponse[T]) {.rd.} =
  ## Every member required. The three id lists may overlap (RFC 8620 §5.2).
  r.readRecord(v)

template expectedKind*[T](R: type ChangesResponse[T]): JsonKind =
  ## An object.
  discard $R
  jkObject

proc readValue*[T](r: var JmapReader, v: var QueryResponse[T]) {.rd.} =
  ## ``total`` and ``limit`` read as none when absent, of the wrong kind or
  ## refused.
  var head = default(QueryHead)
  r.readRecord(head)
  v = QueryResponse[T](
    accountId: move(head.accountId),
    queryState: move(head.queryState),
    canCalculateChanges: head.canCalculateChanges,
    position: head.position,
    ids: move(head.ids),
    total: forgiven(move(head.total)),
    limit: forgiven(move(head.limit)),
  )

template expectedKind*[T](R: type QueryResponse[T]): JsonKind =
  ## An object.
  discard $R
  jkObject

proc readValue*[T](r: var JmapReader, v: var QueryChangesResponse[T]) {.rd.} =
  ## ``total`` reads as none when absent, of the wrong kind or refused.
  ## ``removed`` and ``added`` may overlap (RFC 8620 §5.6).
  var head = default(QueryChangesHead)
  r.readRecord(head)
  v = QueryChangesResponse[T](
    accountId: move(head.accountId),
    oldQueryState: move(head.oldQueryState),
    newQueryState: move(head.newQueryState),
    total: forgiven(move(head.total)),
    removed: move(head.removed),
    added: move(head.added),
  )

template expectedKind*[T](R: type QueryChangesResponse[T]): JsonKind =
  ## An object.
  discard $R
  jkObject
