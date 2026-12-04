# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The maps and sets the decoder fills (Layer 1). Immutable once built, and
## every allocation size is computed here, so the decoder can charge its
## memory budget exactly before it allocates. ``std/tables`` grows by a rule
## of its own and allocates 64 slots for one entry; restating that rule would
## be a second source of truth.
##
## Entries sit in one sequence in wire order. A second sequence, the index,
## is open-addressed over the positions of the entries; its length is a
## function of the number of entries handed in and of nothing else. A
## container too small to profit from an index has none, and a container
## left at its zero value is the empty one.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/hashes
import std/math

import ./validation

const
  capacityWordOctets = 8
    ## Nim's sequence payload begins with a capacity word, so a sequence of
    ## ``n`` elements is requested as this much plus ``n * sizeof(elem)``.
  linearMax = 8
    ## At or below this many entries a scan is as quick as a probe, and the
    ## index would be most of the container.
  indexedMax = 1 shl 29
    ## Above this the index would not fit a 32-bit slot on every target, so
    ## the container is scanned; no decoder limit is anywhere near it.
  keyAt = 0
    ## Where a map entry keeps its key. A tuple is read in place, so no key
    ## or value is ever copied to be compared; a named position says which
    ## half is meant, which a bare ``0`` does not.
  valueAt = 1 ## Where a map entry keeps its value.

type
  Slot = int32 ## One position plus one, so that the zero-filled index is empty.

  WireMap*[K, V] {.ruleOff: "objects".} = object
    ## Sealed Pattern-A object; both fields are module-private. ``K`` needs
    ## ``hash`` and ``==``.
    entries: seq[(K, V)]
    index: seq[Slot]

  WireSet*[T] {.ruleOff: "objects".} = object
    ## Sealed Pattern-A object; both fields are module-private. ``T`` needs
    ## ``hash`` and ``==``.
    items: seq[T]
    index: seq[Slot]

# ---------------------------------------------------------------------------
# The index: sizes, and the probe both containers share
# ---------------------------------------------------------------------------

func seqOctets(count, elem: int): int =
  ## What ``newSeq`` or ``newSeqOfCap`` requests for ``count`` elements of
  ## ``elem`` octets each, saturating at ``int.high``: a figure no budget
  ## admits, so a hostile count is refused rather than wrapped.
  if count <= 0:
    0
  elif count > (int.high - capacityWordOctets) div elem:
    int.high
  else:
    capacityWordOctets + count * elem

func plusSaturating(a, b: int): int =
  ## ``a + b`` for non-negative operands, held at ``int.high``.
  if a > int.high - b:
    int.high
  else:
    a + b

func indexLength(count: int): int =
  ## Slots for ``count`` entries: none when a scan will do, else the next
  ## power of two at or above twice the count, which keeps the load at or
  ## under a half so a probe always meets an empty slot.
  if count <= linearMax or count > indexedMax:
    0
  else:
    nextPowerOfTwo(2 * count)

func indexOctets(count: int): int =
  ## What ``newSeq[Slot](indexLength(count))`` requests; an empty sequence
  ## allocates nothing.
  seqOctets(indexLength(count), sizeof(Slot))

func startSlot[K](key: K, slots: int): int =
  ## Where the probe for ``key`` begins; ``slots`` is a power of two. The
  ## mixing step makes consecutive or aligned integer keys spread.
  mixin hash
  int(!$(Hash(0) !& int(hash(key)))) and (slots - 1)

template probe(
    index: seq[Slot], upTo: int, key: untyped, same: untyped, vacant: var int
): int =
  ## The position of the entry that ``same`` accepts, or -1. ``same`` is
  ## called with a position below ``upTo``. When the index is in use and the
  ## entry is absent, ``vacant`` is set to the empty slot where it belongs.
  ## Every loop is bounded by a length, so the probe is total even on an
  ## index that was not built by this module.
  block:
    var found = -1
    if index.len == 0:
      var p = 0
      while found < 0 and p < upTo:
        if same(p):
          found = p
        inc p
    else:
      var s = startSlot(key, index.len)
      var steps = 0
      while steps < index.len:
        let q = int(index[s]) - 1
        if q < 0:
          vacant = s
          break
        if same(q):
          found = q
          break
        s = (s + 1) and (index.len - 1)
        inc steps
    found

# ---------------------------------------------------------------------------
# WireMap
# ---------------------------------------------------------------------------

func locate[K, V](
    entries: openArray[(K, V)], index: seq[Slot], upTo: int, key: K, vacant: var int
): int =
  ## Position of ``key`` among the first ``upTo`` entries, or -1.
  template same(p: int): bool =
    ## Whether the entry at ``p`` has the key sought.
    entries[p][keyAt] == key

  probe(index, upTo, key, same, vacant)

func find[K, V](m: WireMap[K, V], key: K): int =
  ## Position of ``key``, or -1.
  var vacant = -1
  locate(m.entries, m.index, m.entries.len, key, vacant)

func wireMapOctets*(K, V: typedesc, count: int): int =
  ## Exactly the octets a map of ``count`` entries holds on the heap, the
  ## 8-octet capacity word of each allocation included: the sequence of
  ## entries and the index. The decoder allocates the first, sized for
  ## ``count``, and ``wireMapFromOwned`` requests the second and nothing
  ## else; the sum is what the decoder charges before either exists. Zero
  ## entries hold nothing, and a ``count`` too large to count saturates at
  ## ``int.high``.
  plusSaturating(seqOctets(count, sizeof((K, V))), indexOctets(count))

func wireMapFromOwned*[K, V](entries: sink seq[(K, V)]): WireMap[K, V] =
  ## Takes the sequence as allocated and compacts repeats in place: a
  ## repeated key keeps the position of its first occurrence and the value of
  ## its last. The only allocation is the index, sized from the length handed
  ## in, so ``wireMapOctets`` of that length less the sequence's own
  ## ``8 + n * sizeof((K, V))`` is exact.
  var owned = entries
  var index = newSeq[Slot](indexLength(owned.len))
  var kept = 0
  for r in 0 ..< owned.len:
    var vacant = -1
    let at = locate(owned, index, kept, owned[r][keyAt], vacant)
    if at >= 0:
      owned[at][valueAt] = move(owned[r][valueAt])
    else:
      if kept != r:
        owned[kept] = move(owned[r])
      if vacant >= 0:
        index[vacant] = Slot(kept + 1)
      inc kept
  owned.setLen(kept)
  WireMap[K, V](entries: owned, index: index)

func toWireMap*[K, V](pairs: openArray[(K, V)]): WireMap[K, V] =
  ## For the application and the tests; a repeated key keeps its first
  ## position and its last value.
  wireMapFromOwned(@pairs)

func len*[K, V](m: WireMap[K, V]): int =
  ## The number of distinct keys.
  m.entries.len

func contains*[K, V](m: WireMap[K, V], key: K): bool =
  ## Whether ``key`` is present.
  m.find(key) >= 0

func get*[K, V](m: WireMap[K, V], key: K): Opt[V] =
  ## The value under ``key``, or none.
  let at = m.find(key)
  if at < 0:
    Opt.none(V)
  else:
    Opt.some(m.entries[at][valueAt])

iterator pairs*[K, V](m: WireMap[K, V]): lent (K, V) =
  ## Entries in wire order, lent: a wire key can be as long as a string may
  ## be, and a copy made to iterate would be memory no decoder charged.
  for i in 0 ..< m.entries.len:
    yield m.entries[i]

iterator keys*[K, V](m: WireMap[K, V]): lent K =
  ## Keys in wire order, lent, as ``pairs``.
  for i in 0 ..< m.entries.len:
    yield m.entries[i][keyAt]

iterator values*[K, V](m: WireMap[K, V]): lent V =
  ## Values in wire order, lent, as ``pairs``.
  for i in 0 ..< m.entries.len:
    yield m.entries[i][valueAt]

func `==`*[K, V](a, b: WireMap[K, V]): bool =
  ## Equality as maps: the order of the entries does not count.
  if a.len != b.len:
    return false
  for e in a.entries:
    let at = b.find(e[keyAt])
    if at < 0 or b.entries[at][valueAt] != e[valueAt]:
      return false
  true

func `$`*[K, V](m: WireMap[K, V]): string =
  ## ``{"a": 1, "b": 2}``, in wire order.
  result = "{"
  for i, e in m.entries:
    if i > 0:
      result.add ", "
    result.addQuoted e[keyAt]
    result.add ": "
    result.addQuoted e[valueAt]
  result.add "}"

# ---------------------------------------------------------------------------
# WireSet
# ---------------------------------------------------------------------------

func locate[T](
    items: openArray[T], index: seq[Slot], upTo: int, item: T, vacant: var int
): int =
  ## Position of ``item`` among the first ``upTo`` items, or -1.
  template same(p: int): bool =
    ## Whether the item at ``p`` is the one sought.
    items[p] == item

  probe(index, upTo, item, same, vacant)

func find[T](s: WireSet[T], item: T): int =
  ## Position of ``item``, or -1.
  var vacant = -1
  locate(s.items, s.index, s.items.len, item, vacant)

func wireSetOctets*(T: typedesc, count: int): int =
  ## Exactly the octets a set of ``count`` items holds on the heap, the
  ## 8-octet capacity word of each allocation included: the sequence of items
  ## the decoder allocates and the index ``wireSetFromOwned`` requests. See
  ## ``wireMapOctets``.
  plusSaturating(seqOctets(count, sizeof(T)), indexOctets(count))

func wireSetFromOwned*[T](items: sink seq[T]): WireSet[T] =
  ## Takes the sequence as allocated and compacts repeats in place, keeping
  ## the position of the first occurrence. The only allocation is the index.
  var owned = items
  var index = newSeq[Slot](indexLength(owned.len))
  var kept = 0
  for r in 0 ..< owned.len:
    var vacant = -1
    if locate(owned, index, kept, owned[r], vacant) < 0:
      if kept != r:
        owned[kept] = move(owned[r])
      if vacant >= 0:
        index[vacant] = Slot(kept + 1)
      inc kept
  owned.setLen(kept)
  WireSet[T](items: owned, index: index)

func toWireSet*[T](items: openArray[T]): WireSet[T] =
  ## For the application and the tests; repeats collapse to the first.
  wireSetFromOwned(@items)

func len*[T](s: WireSet[T]): int =
  ## The number of distinct items.
  s.items.len

func contains*[T](s: WireSet[T], item: T): bool =
  ## Whether ``item`` is present.
  s.find(item) >= 0

iterator items*[T](s: WireSet[T]): lent T =
  ## Items in wire order, lent, as ``WireMap.pairs``.
  for i in 0 ..< s.items.len:
    yield s.items[i]

func `==`*[T](a, b: WireSet[T]): bool =
  ## Equality as sets: the order of the items does not count.
  if a.len != b.len:
    return false
  for item in a.items:
    if b.find(item) < 0:
      return false
  true

func `$`*[T](s: WireSet[T]): string =
  ## ``{"x", "y"}``, in wire order.
  result = "{"
  for i, item in s.items:
    if i > 0:
      result.add ", "
    result.addQuoted item
  result.add "}"
