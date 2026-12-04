# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The door to the typed reader for method results (Layer 3). A result that
## carries entity records is decoded in two steps: one read of its slice
## takes its plain members and, for each record, only where it sits; then
## each record is decoded from its own slice by a fresh reader, under what
## is left of the budget. A record that fails costs that record alone and is
## reported as an ``ItemFailure`` (RFC 8620 §5.1, §5.3 and §5.4 name the
## records: ``list``, the ``created`` and ``updated`` echoes).
##
## Two faults inside a record still fail the call: the budget running out,
## and a body that ends inside the record, which the first read already
## cannot delimit.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ../types/errors
import ../types/identifiers
import ../types/primitives
import ../types/validation
import ../serialisation/decode
import ./methods
import ./read_methods

export decode, read_methods

type KeyedRecord*[T] = tuple[key: string, value: T]
  ## A record decoded from a map, beside a copy of its key.

type KeyedSpan* = object
  ## A record under a map key: the key as sent, and where the record sits.
  key*: string
  span*: Span

# =============================================================================
# The budget
# =============================================================================

func plusSaturating(a, b: int): int =
  ## ``a + b`` for non-negative operands, held at ``int.high``.
  if a > int.high - b:
    int.high
  else:
    a + b

func take(budget: var int, octets: int): bool =
  ## Takes ``octets`` from the budget, before they are allocated; false, and
  ## nothing taken, when they do not fit.
  if octets > budget:
    return false
  budget -= max(octets, 0)
  true

func giveBack(budget: var int, octets: int) =
  ## Returns what a dropped allocation was charged.
  budget = plusSaturating(budget, max(octets, 0))

func taken*[T](o: sink Opt[T]): T =
  ## What the option holds, moved out, or the empty value.
  var held = o
  case held.isOk
  of true:
    move(held.unsafeValue)
  of false:
    default(T)

func memoryError(limits: Limits, at: JsonPath, offset: int): DecodeError =
  ## The budget ran out while the result was being assembled.
  DecodeError(
    violation: SerdeViolation(
      kind: svkLimit, path: at, limit: lkMemoryBytes, configured: limits.maxMemoryBytes
    ),
    offset: offset,
  )

# =============================================================================
# What a failure holds
# =============================================================================

func heldBy(s: string): int =
  ## What a string holds on the heap. A literal holds nothing of its own,
  ## so this over-counts it, which keeps the figure a bound.
  stringOctets(max(s.capacity, s.len))

func pathOctets(path: openArray[JsonPathElement]): int =
  ## What the names of a path hold; its sequence is counted apart.
  result = 0
  for e in path:
    case e.kind
    of jpeKey:
      result = plusSaturating(result, heldBy(e.key))
    of jpeIndex:
      discard

func detailOctets(v: SerdeViolation): int =
  ## What the violation's own detail holds.
  case v.kind
  of svkMissingField:
    heldBy(v.missingFieldName)
  of svkEmptyRequired:
    heldBy(v.emptyFieldLabel)
  of svkFieldParserFailed:
    plusSaturating(
      plusSaturating(heldBy(v.inner.typeName), heldBy(v.inner.reason)),
      heldBy(v.inner.value),
    )
  of svkConflictingFields:
    plusSaturating(
      plusSaturating(heldBy(v.conflictKeyA), heldBy(v.conflictKeyB)),
      heldBy(v.conflictRule),
    )
  of svkEnumNotRecognised:
    plusSaturating(heldBy(v.enumTypeLabel), heldBy(v.rawValue))
  of svkSyntax:
    heldBy(v.syntaxDetail)
  of svkWrongKind, svkArrayLength, svkInvalidUtf8, svkTrailingData, svkLimit:
    0

func placedPath(
    at: JsonPath, position: sink JsonPathElement, inner: sink JsonPath
): JsonPath =
  ## ``at``, the record's position, then the path inside the record, whose
  ## segments are moved rather than copied.
  var placed = newSeqOfCap[JsonPathElement](at.rawValue.len + 1 + inner.rawValue.len)
  for e in at.rawValue:
    placed.add e
  placed.add move(position)
  for e in inner.rawValue.mitems:
    placed.add move(e)
  JsonPath(rawValue: placed)

func placedOctets(at: JsonPath, position: JsonPathElement, inner: JsonPath): int =
  ## What ``placedPath`` holds once built.
  let count = at.rawValue.len + 1 + inner.rawValue.len
  plusSaturating(
    seqOctets(count, sizeof(JsonPathElement)),
    plusSaturating(
      plusSaturating(pathOctets(at.rawValue), pathOctets([position])),
      pathOctets(inner.rawValue),
    ),
  )

func roomForOne(failures: var seq[ItemFailure], budget: var int): bool =
  ## Room for one more failure: the list grows by doubling, the new capacity
  ## charged before it is allocated and the old one given back.
  if failures.len < failures.capacity:
    return true
  let old = failures.capacity
  let grown = max(4, 2 * old)
  if not budget.take(seqOctets(grown, sizeof(ItemFailure))):
    return false
  var bigger = newSeqOfCap[ItemFailure](grown)
  for f in failures.mitems:
    bigger.add move(f)
  failures = move(bigger)
  budget.giveBack(seqOctets(old, sizeof(ItemFailure)))
  true

# =============================================================================
# One record
# =============================================================================

func isMemoryLimit(v: SerdeViolation): bool =
  ## The budget ran out inside the record.
  case v.kind
  of svkLimit:
    v.limit == lkMemoryBytes
  of svkWrongKind, svkMissingField, svkEmptyRequired, svkArrayLength,
      svkFieldParserFailed, svkConflictingFields, svkEnumNotRecognised, svkInvalidUtf8,
      svkSyntax, svkTrailingData:
    false

func recoverId(
    body: string, span: Span, at: JsonPath, limits: Limits, budget: var int
): Result[Opt[Id], DecodeError] =
  ## The record's own ``id`` by a second, lenient read of its slice: none
  ## when that read fails, the id itself being the fault or the record not
  ## being an object. A budget spent by that read is not "no id": it fails
  ## the call, at ``at``.
  var probe = decodeScannedWithin[IdProbe](body, span, limits, budget)
  case probe.isOk
  of true:
    budget -= probe.unsafeValue.charged
    ok(move(probe.unsafeValue.value.id))
  of false:
    if isMemoryLimit(probe.unsafeError.violation):
      return err(memoryError(limits, at, span.a))
    ok(Opt.none(Id))

func idOctets(id: Opt[Id]): int =
  ## What a recovered id holds.
  result = 0
  for i in id:
    result = stringOctets(i.len)

func failureAt(
    position: JsonPathElement, id: sink Opt[Id], violation: sink SerdeViolation
): ItemFailure =
  ## The failure, placed as the record was: by index in a list, by key in a
  ## map.
  case position.kind
  of jpeIndex:
    ItemFailure(
      positionKind: ipIndex, index: position.idx, id: id, violation: violation
    )
  of jpeKey:
    ItemFailure(positionKind: ipKey, key: position.key, id: id, violation: violation)

func recordFailure(
    body: string,
    span: Span,
    at: JsonPath,
    position: JsonPathElement,
    limits: Limits,
    budget: var int,
    failed: sink DecodeError,
    failures: var seq[ItemFailure],
): Result[void, DecodeError] =
  ## A record that did not decode. Running out of budget fails the call; any
  ## other fault becomes an item failure, whose octets are charged like the
  ## records', and fail the call when they do not fit.
  var v = move(failed.violation)
  if isMemoryLimit(v):
    # The budget is spent, so the placed path is built only when what is
    # left still holds it; otherwise the fault is reported at ``at``.
    v.path =
      if budget.take(placedOctets(at, position, v.path)):
        placedPath(at, position, move(v.path))
      else:
        at
    return err(DecodeError(violation: v, offset: failed.offset))
  let id = ?recoverId(body, span, at, limits, budget)
  # The violation's detail already exists; the placed path, the key the
  # failure keeps and the id are what it holds from here on.
  let held = plusSaturating(
    plusSaturating(placedOctets(at, position, v.path), detailOctets(v)),
    plusSaturating(pathOctets([position]), idOctets(id)),
  )
  if not failures.roomForOne(budget) or not budget.take(held):
    return err(memoryError(limits, at, span.a))
  # One copy of the position goes into the path, the other into the
  # failure; both were charged above.
  var placed = position
  v.path = placedPath(at, move(placed), move(v.path))
  failures.add failureAt(position, id, move(v))
  ok()

# =============================================================================
# The two helpers
# =============================================================================

func decodeEntityList*[T](
    body: string,
    spans: openArray[Span],
    at: JsonPath,
    limits: Limits,
    budget: var int,
    failures: var seq[ItemFailure],
): Result[seq[T], DecodeError] =
  ## Each record of a list from its own slice, in order. The list is
  ## allocated once, for every record, and charged first; a record that
  ## decodes gives what it holds to the budget. Every span must come from
  ## the scanner, as the head reader's do: each is read as one value with
  ## no second one after it.
  if not budget.take(seqOctets(spans.len, sizeof(T))):
    return err(memoryError(limits, at, -1))
  var items = newSeqOfCap[T](spans.len)
  for i, span in spans:
    var decoded = decodeScannedWithin[T](body, span, limits, budget)
    case decoded.isOk
    of true:
      budget -= decoded.unsafeValue.charged
      items.add move(decoded.unsafeValue.value)
    of false:
      ?recordFailure(
        body,
        span,
        at,
        JsonPathElement(kind: jpeIndex, idx: i),
        limits,
        budget,
        move(decoded.unsafeError),
        failures,
      )
  ok(items)

func decodeEntityMap*[T](
    body: string,
    entries: openArray[KeyedSpan],
    at: JsonPath,
    limits: Limits,
    budget: var int,
    failures: var seq[ItemFailure],
): Result[seq[KeyedRecord[T]], DecodeError] =
  ## Each record of a map from its own slice, in order, beside a copy of
  ## its key; as ``decodeEntityList``.
  if not budget.take(seqOctets(entries.len, sizeof(KeyedRecord[T]))):
    return err(memoryError(limits, at, -1))
  var items = newSeqOfCap[KeyedRecord[T]](entries.len)
  for entry in entries:
    var decoded = decodeScannedWithin[T](body, entry.span, limits, budget)
    case decoded.isOk
    of true:
      budget -= decoded.unsafeValue.charged
      if not budget.take(stringOctets(entry.key.len)):
        return err(memoryError(limits, at, entry.span.a))
      items.add (key: entry.key, value: move(decoded.unsafeValue.value))
    of false:
      # The position copies the key, so it is charged before it is built
      # and given back once the failure holds its own copies.
      let positionOctets = stringOctets(entry.key.len)
      if not budget.take(positionOctets):
        return err(memoryError(limits, at, entry.span.a))
      ?recordFailure(
        body,
        entry.span,
        at,
        JsonPathElement(kind: jpeKey, key: entry.key),
        limits,
        budget,
        move(decoded.unsafeError),
        failures,
      )
      budget.giveBack(positionOctets)
  ok(items)

# =============================================================================
# Maps of records, and the rails merged with them (RFC 8620 §5.3)
# =============================================================================

type KeyParser*[K] =
  proc(raw: string): Result[K, ValidationError] {.noSideEffect, raises: [].}
  ## The smart constructor of a map's key.

func keyPathOctets(at: JsonPath, key: string): int =
  ## What ``keyPath`` holds once built.
  plusSaturating(
    seqOctets(at.rawValue.len + 1, sizeof(JsonPathElement)),
    plusSaturating(pathOctets(at.rawValue), stringOctets(key.len)),
  )

func keyPath(at: JsonPath, key: string): JsonPath =
  ## ``at`` and one member name, allocated once, as ``keyPathOctets`` says.
  var path = newSeqOfCap[JsonPathElement](at.rawValue.len + 1)
  for e in at.rawValue:
    path.add e
  path.add JsonPathElement(kind: jpeKey, key: key)
  JsonPath(rawValue: path)

func keyOf[K](
    raw: string, parse: KeyParser[K], at: JsonPath, limits: Limits, budget: var int
): Result[K, DecodeError] =
  ## The key through its constructor, whose copy (or refusal) is charged
  ## first. A key the constructor refuses fails the call, as a bare id does,
  ## at the key's path when what is left of the budget holds it.
  if not budget.take(stringOctets(raw.len)):
    return err(memoryError(limits, at, -1))
  var parsed = parse(raw)
  case parsed.isOk
  of true:
    ok(move(parsed.unsafeValue))
  of false:
    let path =
      if budget.take(keyPathOctets(at, raw)):
        keyPath(at, raw)
      else:
        at
    err(
      DecodeError(
        violation: SerdeViolation(
          kind: svkFieldParserFailed, path: path, inner: move(parsed.unsafeError)
        ),
        offset: -1,
      )
    )

func placeOf(v: Span): Opt[Span] =
  ## A record that is any JSON value.
  Opt.some(v)

func placeOf(v: Opt[ObjectSpan]): Opt[Span] =
  ## An echo that is an object; ``null`` or any other kind holds no record.
  case v.isOk
  of true:
    Opt.some(v.unsafeValue.span)
  of false:
    Opt.none(Span)

func keyedSpans*[K, V](
    records: Opt[WireMap[string, V]],
    parse: KeyParser[K],
    at: JsonPath,
    limits: Limits,
    budget: var int,
): Result[seq[KeyedSpan], DecodeError] =
  ## Where each record of the map sits, beside a copy of its key; every key
  ## is checked by its constructor first. ``V`` is a ``Span``, or an
  ## ``Opt[ObjectSpan]`` whose none holds no record.
  var spans: seq[KeyedSpan] = @[]
  for m in records:
    for k, _ in m.pairs:
      discard ?keyOf(k, parse, at, limits, budget)
      budget.giveBack(stringOctets(k.len))
    if not budget.take(seqOctets(m.len, sizeof(KeyedSpan))):
      return err(memoryError(limits, at, -1))
    spans = newSeqOfCap[KeyedSpan](m.len)
    for k, v in m.pairs:
      for place in placeOf(v):
        if not budget.take(stringOctets(k.len)):
          return err(memoryError(limits, at, place.a))
        spans.add KeyedSpan(key: k, span: place)
  ok(spans)

func spansOctets(spans: openArray[KeyedSpan]): int =
  ## What a list of keyed spans holds.
  result = seqOctets(spans.len, sizeof(KeyedSpan))
  for s in spans:
    result = plusSaturating(result, stringOctets(s.key.len))

func decodedOctets[T](decoded: openArray[KeyedRecord[T]]): int =
  ## What the list of decoded records holds besides the records themselves,
  ## which pass into the result.
  result = seqOctets(decoded.len, sizeof(KeyedRecord[T]))
  for d in decoded:
    result = plusSaturating(result, stringOctets(d.key.len))

func recordCount[V](records: Opt[WireMap[string, V]]): int =
  ## Entries of a map that may be absent.
  result = 0
  for m in records:
    result = m.len

func mergeCreated*[K, T](
    body: string,
    created: Opt[WireMap[string, Span]],
    notCreated: sink Opt[KeyedEntries[K, SetError]],
    parse: KeyParser[K],
    at: JsonPath,
    limits: Limits,
    budget: var int,
    failures: var seq[ItemFailure],
): Result[WireMap[K, Result[T, SetError]], DecodeError] =
  ## ``created`` decoded record by record, then ``notCreated``: a key on
  ## both rails ends as the error. Within one map the last entry wins, and a
  ## record that failed appears in neither.
  let spans = ?keyedSpans(created, parse, at, limits, budget)
  var decoded = ?decodeEntityMap[T](body, spans, at, limits, budget, failures)
  var refused = taken(notCreated).entries
  let count = decoded.len + refused.len
  if not budget.take(wireMapOctets(K, Result[T, SetError], count)):
    return err(memoryError(limits, at, -1))
  var entries = newSeqOfCap[(K, Result[T, SetError])](count)
  for d in decoded.mitems:
    var key = ?keyOf(d.key, parse, at, limits, budget)
    entries.add (move(key), Result[T, SetError].ok(move(d.value)))
  for e in refused.mitems:
    entries.add (move(e.key), Result[T, SetError].err(move(e.value)))
  budget.giveBack(spansOctets(spans) + decodedOctets(decoded))
  ok(wireMapFromOwned(move(entries)))

func decodeRecordMap*[K, T](
    body: string,
    records: Opt[WireMap[string, Span]],
    parse: KeyParser[K],
    at: JsonPath,
    limits: Limits,
    budget: var int,
    failures: var seq[ItemFailure],
): Result[WireMap[K, T], DecodeError] =
  ## A map of records with no failure rail beside it, record by record.
  let spans = ?keyedSpans(records, parse, at, limits, budget)
  var decoded = ?decodeEntityMap[T](body, spans, at, limits, budget, failures)
  if not budget.take(wireMapOctets(K, T, decoded.len)):
    return err(memoryError(limits, at, -1))
  var entries = newSeqOfCap[(K, T)](decoded.len)
  for d in decoded.mitems:
    var key = ?keyOf(d.key, parse, at, limits, budget)
    entries.add (move(key), move(d.value))
  budget.giveBack(spansOctets(spans) + decodedOctets(decoded))
  ok(wireMapFromOwned(move(entries)))

func mergeUpdated[U](
    body: string,
    updated: Opt[WireMap[string, Opt[ObjectSpan]]],
    notUpdated: sink Opt[KeyedEntries[Id, SetError]],
    at: JsonPath,
    limits: Limits,
    budget: var int,
    failures: var seq[ItemFailure],
): Result[WireMap[Id, Result[Opt[U], SetError]], DecodeError] =
  ## ``updated`` record by record, then ``notUpdated``. An echo that is
  ## ``null`` or not an object is "confirmed, no echo".
  let spans = ?keyedSpans(updated, parseIdFromServer, at, limits, budget)
  var decoded = ?decodeEntityMap[U](body, spans, at, limits, budget, failures)
  var refused = taken(notUpdated).entries
  let count = recordCount(updated) + refused.len
  if not budget.take(wireMapOctets(Id, Result[Opt[U], SetError], count)):
    return err(memoryError(limits, at, -1))
  var entries = newSeqOfCap[(Id, Result[Opt[U], SetError])](count)
  var next = 0
  for m in updated:
    for k, echo in m.pairs:
      var key = ?keyOf(k, parseIdFromServer, at, limits, budget)
      if echo.isNone:
        entries.add (move(key), Result[Opt[U], SetError].ok(Opt.none(U)))
      elif next < decoded.len and decoded[next].key == k:
        entries.add (
          move(key), Result[Opt[U], SetError].ok(Opt.some(move(decoded[next].value)))
        )
        inc next
      else:
        # The echo failed and is reported among the failures alone.
        budget.giveBack(stringOctets(k.len))
  for e in refused.mitems:
    entries.add (move(e.key), Result[Opt[U], SetError].err(move(e.value)))
  budget.giveBack(spansOctets(spans) + decodedOctets(decoded))
  ok(wireMapFromOwned(move(entries)))

func mergeDestroyed(
    destroyed: sink Opt[seq[Id]],
    notDestroyed: sink Opt[KeyedEntries[Id, SetError]],
    at: JsonPath,
    limits: Limits,
    budget: var int,
): Result[WireMap[Id, Result[void, SetError]], DecodeError] =
  ## ``destroyed``, then ``notDestroyed``; ids, not records, so nothing here
  ## is decoded apart.
  var ids = taken(destroyed)
  var refused = taken(notDestroyed).entries
  let count = ids.len + refused.len
  if not budget.take(wireMapOctets(Id, Result[void, SetError], count)):
    return err(memoryError(limits, at, -1))
  var entries = newSeqOfCap[(Id, Result[void, SetError])](count)
  for id in ids.mitems:
    entries.add (move(id), Result[void, SetError].ok())
  for e in refused.mitems:
    entries.add (move(e.key), Result[void, SetError].err(move(e.value)))
  ok(wireMapFromOwned(move(entries)))

func unlisted(
    body: string,
    spans: openArray[Span],
    notFound: sink Opt[seq[Id]],
    limits: Limits,
    budget: var int,
): Result[seq[Id], DecodeError] =
  ## ``notFound`` without any id a ``list`` record carries on the wire,
  ## whether or not that record decoded: an id is found or missing, never
  ## both (RFC 8620 §5.1), and the record is the positive evidence.
  var ids = taken(notFound)
  if ids.len == 0:
    return ok(ids)
  let at = JsonPath(rawValue: @[]) / "notFound"
  if not budget.take(seqOctets(spans.len, sizeof(Id))):
    return err(memoryError(limits, at, -1))
  var listed = newSeqOfCap[Id](spans.len)
  for span in spans:
    var id = ?recoverId(body, span, at, limits, budget)
    case id.isOk
    of true:
      listed.add move(id.unsafeValue)
    of false:
      discard
  if not budget.take(wireSetOctets(Id, listed.len) - seqOctets(listed.len, sizeof(Id))):
    return err(memoryError(limits, at, -1))
  let found = wireSetFromOwned(move(listed))
  # The kept list is allocated while ``ids`` still holds its own, so it is
  # charged first; the ids' list is given back once the strings have moved
  # out, as it dies with this call.
  if not budget.take(seqOctets(ids.len, sizeof(Id))):
    return err(memoryError(limits, at, -1))
  var kept: seq[Id] = newSeqOfCap[Id](ids.len)
  for id in ids.mitems:
    if id notin found:
      kept.add move(id)
  budget.giveBack(seqOctets(ids.len, sizeof(Id)))
  ok(kept)

# =============================================================================
# decodeMethod
# =============================================================================

func root*(): JsonPath =
  ## The result itself.
  JsonPath(rawValue: @[])

func decodeMethod*[T](
    target: typedesc[GetResponse[T]], body: string, span: Span, limits: Limits
): Result[GetResponse[T], DecodeError] =
  ## A ``/get`` result (RFC 8620 §5.1), its ``list`` record by record.
  discard $target
  var head = ?decodeSlice[GetHead](body, span, limits)
  var budget = limits.maxMemoryBytes - head.charged
  var failures: seq[ItemFailure] = @[]
  var list = ?decodeEntityList[T](
    body, head.value.list, root() / "list", limits, budget, failures
  )
  var notFound =
    ?unlisted(body, head.value.list, move(head.value.notFound), limits, budget)
  let response = GetResponse[T](
    accountId: move(head.value.accountId),
    state: move(head.value.state),
    list: move(list),
    notFound: move(notFound),
    failures: move(failures),
  )
  ok(response)

func decodeMethod*[T, U](
    target: typedesc[SetResponse[T, U]], body: string, span: Span, limits: Limits
): Result[SetResponse[T, U], DecodeError] =
  ## A ``/set`` result (RFC 8620 §5.3), its ``created`` and ``updated``
  ## echoes record by record.
  discard $target
  var head = ?decodeSlice[SetHead](body, span, limits)
  var budget = limits.maxMemoryBytes - head.charged
  var failures: seq[ItemFailure] = @[]
  var created = ?mergeCreated[CreationId, T](
    body,
    head.value.created,
    move(head.value.notCreated),
    parseCreationId,
    root() / "created",
    limits,
    budget,
    failures,
  )
  var updated = ?mergeUpdated[U](
    body,
    head.value.updated,
    move(head.value.notUpdated),
    root() / "updated",
    limits,
    budget,
    failures,
  )
  var destroyed = ?mergeDestroyed(
    move(head.value.destroyed),
    move(head.value.notDestroyed),
    root() / "destroyed",
    limits,
    budget,
  )
  let response = SetResponse[T, U](
    accountId: move(head.value.accountId),
    oldState: forgiven(move(head.value.oldState)),
    newState: forgiven(move(head.value.newState)),
    createResults: move(created),
    updateResults: move(updated),
    destroyResults: move(destroyed),
    failures: move(failures),
  )
  ok(response)

func decodeMethod*[T](
    target: typedesc[CopyResponse[T]], body: string, span: Span, limits: Limits
): Result[CopyResponse[T], DecodeError] =
  ## A ``/copy`` result (RFC 8620 §5.4), its ``created`` echoes record by
  ## record.
  discard $target
  var head = ?decodeSlice[CopyHead](body, span, limits)
  var budget = limits.maxMemoryBytes - head.charged
  var failures: seq[ItemFailure] = @[]
  var created = ?mergeCreated[CreationId, T](
    body,
    head.value.created,
    move(head.value.notCreated),
    parseCreationId,
    root() / "created",
    limits,
    budget,
    failures,
  )
  let response = CopyResponse[T](
    fromAccountId: move(head.value.fromAccountId),
    accountId: move(head.value.accountId),
    oldState: forgiven(move(head.value.oldState)),
    newState: forgiven(move(head.value.newState)),
    createResults: move(created),
    failures: move(failures),
  )
  ok(response)

func decodeMethod*[R](
    target: typedesc[R], body: string, span: Span, limits: Limits
): Result[R, DecodeError] =
  ## Every other result: one reader over the slice.
  var decoded = ?decodeSlice[target](body, span, limits)
  let value = move(decoded.value)
  ok(value)
