# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Standard method request and response types for the six JMAP methods
## (RFC 8620 sections 5.1-5.6): get, changes, set, copy, query, queryChanges.
##
## Request types receive ``toJson`` (Pattern L3-A); response types are
## decoded by the typed reader (``read_methods``, through the
## ``decode_methods`` door). Serialisation is unidirectional (Decision D3.7).
## ``SetResponse`` and ``CopyResponse`` merging follows Pattern L3-C (section 8).
##
## ``GetResponse[T].list`` and ``SetResponse[T, U].updateResults`` are typed
## by the entity's reader, resolved where the door is instantiated. Sparse
## ``/get`` responses are typed via the ``Partial*`` family registered as
## getter-only JMAP entities (Decision D3.6 post-A3.6).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../types
import ../types/envelope
import ../types/raw_json
import ../serialisation/serde
import ../serialisation/serde_envelope
import ../serialisation/serde_primitives

# =============================================================================
# Request type definitions (section 6)
# =============================================================================

type GetRequest*[T] = object
  ## Request arguments for Foo/get (RFC 8620 section 5.1).
  ## Fetches objects of type T by their identifiers. Property projection
  ## is not a field here: a full-record fetch returns every property, and
  ## a typed property subset flows through the ``addPartial<E>Get`` wrappers
  ## (A3.6), which emit the ``properties`` wire key directly and return a
  ## filter-tolerant ``PartialT``.
  accountId*: AccountId ## The identifier of the account to use.
  ids*: Opt[Referencable[seq[Id]]]
    ## The identifiers of the Foo objects to return. If none, all records
    ## of the data type are returned. Referencable: may be a direct seq or
    ## a result reference to a previous call's output.

type ChangesRequest*[T] = object
  ## Request arguments for Foo/changes (RFC 8620 section 5.2).
  ## Retrieves identifiers for records that have changed since a given state.
  accountId*: AccountId ## The identifier of the account to use.
  sinceState*: JmapState
    ## The current state of the client, as returned in a previous Foo/get
    ## response. The server returns changes since this state.
  maxChanges*: Opt[MaxChanges]
    ## The maximum number of identifiers to return. Must be > 0 per RFC
    ## (enforced by the MaxChanges smart constructor).

type SetRequest*[T, C, U] = object
  ## Request arguments for Foo/set (RFC 8620 section 5.3).
  ## Creates, updates, and/or destroys records of type T in a single method
  ## call. Each operation is atomic; the method as a whole is NOT atomic.
  ##
  ## ``C`` is the typed create-entry value (e.g. ``MailboxCreate``,
  ## ``EmailBlueprint``). ``U`` is the whole-container update algebra
  ## (e.g. ``NonEmptyMailboxUpdates``, ``NonEmptyEmailUpdates``). Both
  ## ``C.toJson`` and ``U.toJson`` resolve at instantiation via ``mixin``.
  accountId*: AccountId ## The identifier of the account to use.
  ifInState*: Opt[JmapState]
    ## If supplied, must match the current state; otherwise the method is
    ## aborted with a "stateMismatch" error.
  create*: Opt[Table[CreationId, C]]
    ## A map of creation identifiers to typed creation-model values.
    ## ``C.toJson`` is resolved via ``mixin`` by the serialiser.
  update*: Opt[U]
    ## Typed whole-container update algebra. ``Opt.none`` omits the
    ## ``update`` key from the wire; ``Opt.some(u)`` emits ``u.toJson()``
    ## verbatim as the wire ``"update"`` value.
  destroy*: Opt[Referencable[seq[Id]]]
    ## A list of identifiers for records to permanently delete. Referencable:
    ## may be a direct seq or a result reference.

type CopyDestroyModeKind* = enum
  ## Discriminator for ``CopyDestroyMode``. Names the two RFC 8620 §5.4
  ## post-copy dispositions: ``cdmKeep`` leaves the originals in place;
  ## ``cdmDestroyAfterSuccess`` triggers an implicit Foo/set destroy of
  ## the originals in the from-account after a successful copy.
  cdmKeep
  cdmDestroyAfterSuccess

type CopyDestroyMode* {.ruleOff: "objects".} = object
  ## Typed post-copy disposition for ``CopyRequest`` (RFC 8620 §5.4).
  ##
  ## Closes the illegal-state hole left by the prior flat representation
  ## (``onSuccessDestroyOriginal: bool`` + ``destroyFromIfInState:
  ## Opt[JmapState]``), where a non-empty ``destroyFromIfInState`` alongside
  ## ``onSuccessDestroyOriginal: false`` was structurally expressible but
  ## semantically meaningless -- the server would silently ignore the
  ## ``ifInState`` because no implicit destroy was issued. The case object
  ## makes the two legitimate combinations the only representable ones.
  ##
  ## Construction via the smart constructors ``keepOriginals`` and
  ## ``destroyAfterSuccess``; direct case-object construction is acceptable
  ## because the discriminator is module-public (the illegal state is gone).
  case kind*: CopyDestroyModeKind
  of cdmKeep:
    discard
  of cdmDestroyAfterSuccess:
    destroyIfInState*: Opt[JmapState]
      ## Passed as ``ifInState`` to the implicit Foo/set call. ``Opt.none``
      ## disables the state guard on the implicit destroy.

func keepOriginals*(): CopyDestroyMode =
  ## Constructs the ``cdmKeep`` variant — the server leaves originals in
  ## place after a successful copy. ``CopyRequest.toJson`` omits
  ## ``onSuccessDestroyOriginal`` entirely (spec default ``false`` per
  ## RFC 8620 §5.4), matching the RFC default-omission convention.
  return CopyDestroyMode(kind: cdmKeep)

func destroyAfterSuccess*(
    ifInState: Opt[JmapState] = Opt.none(JmapState)
): CopyDestroyMode =
  ## Constructs the ``cdmDestroyAfterSuccess`` variant -- the server issues
  ## an implicit Foo/set destroy of the originals after a successful copy.
  ## ``ifInState`` is the optional state guard passed through to that
  ## implicit destroy call.
  return CopyDestroyMode(kind: cdmDestroyAfterSuccess, destroyIfInState: ifInState)

type CopyRequest*[T, CopyItem] = object
  ## Request arguments for Foo/copy (RFC 8620 section 5.4).
  ## Copies records from one account to another.
  ##
  ## ``CopyItem`` is the typed create-entry value (e.g. ``EmailCopyItem``
  ## for Email/copy). ``CopyItem.toJson`` resolves at instantiation via
  ## ``mixin``.
  fromAccountId*: AccountId ## The identifier of the account to copy records from.
  ifFromInState*: Opt[JmapState]
    ## If supplied, must match the current state of the from-account.
  accountId*: AccountId ## The identifier of the account to copy records to.
  ifInState*: Opt[JmapState]
    ## If supplied, must match the current state of the destination account.
  create*: Table[CreationId, CopyItem]
    ## A map of creation identifiers to typed copy-item values. Required
    ## (not optional). Each copy item must carry an "id" property referencing
    ## the record in the from-account.
  destroyMode*: CopyDestroyMode
    ## Post-copy disposition of the originals. Case object — the illegal
    ## combination "state-guard supplied with no implicit destroy" is
    ## structurally unrepresentable.

# =============================================================================
# Response type definitions (section 7)
# =============================================================================

type GetResponse*[T] = object
  ## Response arguments for Foo/get (RFC 8620 section 5.1). Contains the
  ## requested objects and any identifiers not found.
  ##
  ## ``T`` is the entity payload type. Its reader runs once per wire
  ## ``list`` entry, so every ``T`` parameterising ``GetResponse[T]`` needs a
  ## ``readValue`` reachable through the door that decodes the response.
  ##
  ## The typed ``list`` assumes every wire entry matches the ``T``
  ## record shape. For full-record fetches use ``T = Email`` /
  ## ``Mailbox`` / etc.; for sparse projections use ``T = PartialEmail``
  ## / ``PartialMailbox`` / etc. (A3.6 D7 — every ``PartialT`` is
  ## registered as a getter-only JMAP entity). The full record's
  ## reader is strict on required fields; the partial reader is
  ## lenient on missing fields and strict on wrong-kind present fields.
  accountId*: AccountId ## Identifier of the account used for the call.
  state*: JmapState
    ## A string representing the state on the server for ALL data of this
    ## type in the account. If the data changes, this string must change.
  list*: seq[T] ## The Foo objects requested, each decoded on its own by ``T``'s reader.
  notFound*: seq[Id]
    ## Identifiers passed for records that do not exist. Disjoint from
    ## ``list`` by the inferred RFC 8620 §5.1 invariant (an id is either a
    ## found object or a missing id, never both); the decoder
    ## drops any server-emitted overlap from this rail and keeps the
    ## ``list`` entry.
  failures*: seq[ItemFailure]
    ## The ``list`` entries that did not decode, each with its position, its
    ## id when one could be recovered, and why. One bad record costs that
    ## record, not the whole call; a failed entry appears nowhere else.

type ChangesResponse*[T] = object
  ## Response arguments for Foo/changes (RFC 8620 section 5.2).
  ## Lists identifiers for records that have been created, updated, or
  ## destroyed since the given state.
  accountId*: AccountId ## The identifier of the account used for the call.
  oldState*: JmapState ## The "sinceState" argument echoed back.
  newState*: JmapState ## The state the client will be in after applying the changes.
  hasMoreChanges*: bool
    ## If true, the client may call Foo/changes again with newState to get
    ## further updates.
  created*: seq[Id] ## Identifiers for records created since the old state.
  updated*: seq[Id] ## Identifiers for records updated since the old state.
  destroyed*: seq[Id] ## Identifiers for records destroyed since the old state.

type SetResponse*[T, U] = object
  ## Response arguments for Foo/set (RFC 8620 section 5.3).
  ## Wire format uses parallel maps (created/notCreated, etc.); the
  ## internal representation merges these into unified Result maps
  ## (Decision 3.9B). Each identifier has exactly one outcome.
  ##
  ## ``T`` is the typed ``created[cid]`` payload; ``U`` is the typed
  ## ``updated[id]`` payload (per-entity ``PartialT``). Both resolve at
  ## instantiation via ``mixin`` — every ``T``/``U`` ending up here needs a
  ## reader reachable through the door that decodes the response.
  ##
  ## ``updateResults[id]`` discriminates between server-confirmed-
  ## without-echo (``ok(Opt.none(U))`` — wire ``updated[id] = null``)
  ## and server-echoed-partial-state (``ok(Opt.some(partial))`` — wire
  ## ``updated[id] = {...}``); both are legitimate ``/set`` outcomes per
  ## RFC 8620 §5.3.
  accountId*: AccountId ## The identifier of the account used for the call.
  oldState*: Opt[JmapState]
    ## The state before making the requested changes, or none if the server
    ## does not know the previous state.
  newState*: Opt[JmapState]
    ## Server state after the call. ``Opt.none`` when the server omits the
    ## field — Stalwart 0.15.5 empirically omits ``newState`` for /set
    ## responses with only failure rails populated. RFC 8620 §5.3 mandates
    ## the field; the library is lenient on receive per Postel's law.
    ## Consumers needing the post-call state fall back to ``oldState`` or
    ## to a fresh ``Foo/get``.
  createResults*: WireMap[CreationId, Result[T, SetError]]
    ## Merged create outcomes. Wire ``created`` entries become
    ## ``Result.ok(entity)`` by ``T``'s reader; wire ``notCreated`` entries
    ## become ``Result.err(setError)``. Last-writer-wins on duplicate keys.
  updateResults*: WireMap[Id, Result[Opt[U], SetError]]
    ## Merged update outcomes (RFC 8620 §5.3). Wire ``updated[id] = null``
    ## becomes ``ok(Opt.none(U))``; wire ``updated[id] = {...}`` becomes
    ## ``ok(Opt.some(partial))``, read by ``U``'s reader. Wire ``notUpdated[id]``
    ## becomes ``Result.err(setError)``. ``U`` is the per-entity
    ## ``PartialT`` (typed three-state echo via ``FieldEcho`` per
    ## wire-nullable field).
  destroyResults*: WireMap[Id, Result[void, SetError]]
    ## Merged destroy outcomes. Wire ``destroyed`` entries become
    ## ``Result.ok()``; wire ``notDestroyed`` entries become
    ## ``Result.err(setError)``.
  failures*: seq[ItemFailure]
    ## The ``created`` and ``updated`` echoes that did not decode, by key. A
    ## failed echo appears in neither result map.

iterator created*[T, U](r: SetResponse[T, U]): tuple[id: CreationId, value: T] =
  ## Successful creates (CreationId -> created entity). The typed
  ## ``createResults`` table remains for callers needing the SetError rail.
  for cid, res in r.createResults.pairs:
    case res.isOk
    of true:
      yield (cid, res.unsafeValue)
    of false:
      discard

iterator createFailures*[T, U](
    r: SetResponse[T, U]
): tuple[id: CreationId, error: SetError] =
  ## Per-creation SetErrors (RFC 8620 §5.3 notCreated).
  for cid, res in r.createResults.pairs:
    case res.isOk
    of false:
      yield (cid, res.unsafeError)
    of true:
      discard

iterator updated*[T, U](r: SetResponse[T, U]): tuple[id: Id, serverEcho: Opt[U]] =
  ## Successful updates (Id -> the RFC 8620 §5.3 server-changed-property echo,
  ## ``Opt.none`` when the server echoed nothing). The common "isOk, ignore the
  ## echo" path is one ``for``; the typed table remains for echo-consuming callers.
  for id, res in r.updateResults.pairs:
    case res.isOk
    of true:
      yield (id, res.unsafeValue)
    of false:
      discard

iterator updateFailures*[T, U](r: SetResponse[T, U]): tuple[id: Id, error: SetError] =
  ## Per-update SetErrors (RFC 8620 §5.3 notUpdated).
  for id, res in r.updateResults.pairs:
    case res.isOk
    of false:
      yield (id, res.unsafeError)
    of true:
      discard

iterator destroyed*[T, U](r: SetResponse[T, U]): Id =
  ## Successfully destroyed ids (RFC 8620 §5.3 destroyed).
  for id, res in r.destroyResults.pairs:
    case res.isOk
    of true:
      yield id
    of false:
      discard

iterator destroyFailures*[T, U](r: SetResponse[T, U]): tuple[id: Id, error: SetError] =
  ## Per-destroy SetErrors (RFC 8620 §5.3 notDestroyed).
  for id, res in r.destroyResults.pairs:
    case res.isOk
    of false:
      yield (id, res.unsafeError)
    of true:
      discard

type CopyResponse*[T] = object
  ## Response arguments for Foo/copy (RFC 8620 section 5.4).
  ## Structurally similar to SetResponse but only has create results
  ## (RFC 8620 §5.4 has no update branch for /copy). Uses unified
  ## Result maps (Decision 3.9B). Shares the typed-``T`` semantics of
  ## ``SetResponse[T, U]``'s create rail, read by ``T``'s reader.
  fromAccountId*: AccountId ## The identifier of the account records were copied from.
  accountId*: AccountId ## The identifier of the account records were copied to.
  oldState*: Opt[JmapState] ## The state of the destination account before the copy.
  newState*: Opt[JmapState]
    ## Server state after the call. ``Opt.none`` when the server omits the
    ## field — Stalwart 0.15.5 empirically omits ``newState`` for /copy
    ## responses with only failure rails populated. RFC 8620 §5.4 mandates
    ## the field; the library is lenient on receive per Postel's law.
  createResults*: WireMap[CreationId, Result[T, SetError]]
    ## Merged copy outcomes. Same merging semantics as SetResponse
    ## create branch (Decision 3.9B).
  failures*: seq[ItemFailure]
    ## The ``created`` echoes that did not decode, by key; a failed echo
    ## appears nowhere in ``createResults``.

type QueryResponse*[T] = object
  ## Response arguments for Foo/query (RFC 8620 section 5.5).
  ## Returns a windowed list of identifiers matching the query criteria.
  accountId*: AccountId ## The identifier of the account used for the call.
  queryState*: JmapState
    ## A string encoding the current state of the query on the server.
  canCalculateChanges*: bool
    ## True if the server supports calling Foo/queryChanges with these
    ## filter/sort parameters.
  position*: UnsignedInt
    ## The zero-based index of the first result in the ids array within the
    ## complete list of query results.
  ids*: seq[Id] ## The list of identifiers for each Foo in the query results.
  total*: Opt[UnsignedInt]
    ## The total number of Foos matching the filter. Only present if
    ## calculateTotal was true in the request.
  limit*: Opt[UnsignedInt]
    ## The limit enforced by the server. Only returned if the server set a
    ## limit or used a different limit than requested.

type QueryChangesResponse*[T] = object
  ## Response arguments for Foo/queryChanges (RFC 8620 section 5.6).
  ## Allows a client to update a cached query to match the new server state
  ## via a splice algorithm.
  accountId*: AccountId ## The identifier of the account used for the call.
  oldQueryState*: JmapState ## The "sinceQueryState" argument echoed back.
  newQueryState*: JmapState ## The state the query will be in after applying the changes.
  total*: Opt[UnsignedInt]
    ## The total number of Foos matching the filter. Only present if
    ## calculateTotal was true in the request.
  removed*: seq[Id]
    ## Identifiers for every Foo that was in the query results in the old
    ## state but is not in the new state.
  added*: seq[AddedItem]
    ## The identifier and index in the new query results for every Foo that
    ## has been added since the old state AND every Foo in the current results
    ## that was included in removed (due to mutable property changes).

# =============================================================================
# Pre-serialised wrappers (serialise-then-assemble pattern)
# =============================================================================

type SerializedSort* {.ruleOff: "objects".} = object
  ## Pre-serialised sort array. Sealed Pattern-A object — ``rawValue``
  ## is module-private. Distinct from ``SerializedFilter`` — newtype
  ## prevents accidental swap.
  rawValue: JsonNode

type SerializedFilter* {.ruleOff: "objects".} = object
  ## Pre-serialised filter tree. Sealed Pattern-A object — ``rawValue``
  ## is module-private.
  rawValue: JsonNode

func toJsonNode*(s: SerializedSort): JsonNode =
  ## Unwrap a pre-serialised sort array to its underlying JsonNode.
  s.rawValue

func toJsonNode*(f: SerializedFilter): JsonNode =
  ## Unwrap a pre-serialised filter tree to its underlying JsonNode.
  f.rawValue

# =============================================================================
# Serialisers
# =============================================================================

func serializeOptSort*[S](sort: Opt[seq[S]]): Opt[SerializedSort] =
  ## Pre-serialise an optional sort array. Generic over sort element type.
  ## Resolves ``toJson`` via ``mixin`` at instantiation site — works for
  ## both ``Comparator`` and ``EmailComparator``.
  mixin toJson
  for sortSeq in sort:
    var arr = newJArray()
    for c in sortSeq:
      arr.add(c.toJson())
    return Opt.some(SerializedSort(rawValue: arr))
  Opt.none(SerializedSort)

func serializeOptFilter*[C](filter: Opt[Filter[C]]): Opt[SerializedFilter] =
  ## Pre-serialise an optional filter tree. ``Filter[C].toJson`` resolves
  ## the leaf condition's ``toJson`` via ``mixin`` at the builder's
  ## instantiation scope — the entity's filter condition type must have
  ## a visible ``toJson`` at that scope.
  mixin toJson
  for f in filter:
    return Opt.some(SerializedFilter(rawValue: f.toJson()))
  Opt.none(SerializedFilter)

func serializeFilter*[C](filter: Filter[C]): SerializedFilter =
  ## Pre-serialise a required filter tree. Non-Opt variant for builders
  ## where the filter is mandatory (e.g. SearchSnippet/get).
  ## ``Filter[C].toJson`` resolves the leaf condition's ``toJson`` via
  ## ``mixin`` at the caller's instantiation scope.
  mixin toJson
  SerializedFilter(rawValue: filter.toJson())

# =============================================================================
# Assembly functions
# =============================================================================

func assembleQueryArgs*(
    accountId: AccountId,
    filter: Opt[SerializedFilter],
    sort: Opt[SerializedSort],
    queryParams: QueryParams,
): JsonNode =
  ## Build standard Foo/query request arguments from pre-serialised parts.
  ## Single source of truth for the query protocol frame.
  var node = newJObject()
  node["accountId"] = accountId.toJson()
  for f in filter:
    node["filter"] = f.toJsonNode()
  for s in sort:
    node["sort"] = s.toJsonNode()
  node["position"] = queryParams.position.toJson()
  for a in queryParams.anchor:
    node["anchor"] = a.toJson()
    # ``anchorOffset`` is meaningful only when ``anchor`` is set (RFC 8620
    # §5.5: the offset is from the anchor's position). Emitting it
    # alongside an absent anchor is wasteful on lenient servers (Stalwart)
    # and a hard reject on strict ones (Apache James 3.9 returns
    # ``invalidArguments`` "anchorOffset is syntactically valid, but is
    # not supported by the server"). Tying emission to anchor presence
    # keeps the wire request RFC-conformant against both.
    node["anchorOffset"] = queryParams.anchorOffset.toJson()
  for lim in queryParams.limit:
    node["limit"] = lim.toJson()
  node["calculateTotal"] = %queryParams.calculateTotal
  return node

func assembleQueryChangesArgs*(
    accountId: AccountId,
    sinceQueryState: JmapState,
    filter: Opt[SerializedFilter],
    sort: Opt[SerializedSort],
    maxChanges: Opt[MaxChanges],
    upToId: Opt[Id],
    calculateTotal: bool,
): JsonNode =
  ## Build standard Foo/queryChanges request arguments from pre-serialised parts.
  var node = newJObject()
  node["accountId"] = accountId.toJson()
  for f in filter:
    node["filter"] = f.toJsonNode()
  for s in sort:
    node["sort"] = s.toJsonNode()
  node["sinceQueryState"] = sinceQueryState.toJson()
  for mc in maxChanges:
    node["maxChanges"] = mc.toJson()
  for uid in upToId:
    node["upToId"] = uid.toJson()
  node["calculateTotal"] = %calculateTotal
  return node

# =============================================================================
# Request toJson (Pattern L3-A)
# =============================================================================

func toJson*[T](req: GetRequest[T]): JsonNode =
  ## Serialise GetRequest to JSON arguments object (RFC 8620 section 5.1).
  ## Omits ``ids`` when none. The ``properties`` wire key, when present, is
  ## emitted by the typed ``addPartial<E>Get`` wrappers (A3.6), not here.
  ## Dispatches Referencable ids via referencableKey.
  var node = newJObject()
  node["accountId"] = req.accountId.toJson()
  for idsVal in req.ids:
    let idsKey = referencableKey("ids", idsVal)
    for ids in idsVal.asDirect:
      var arr = newJArray()
      for id in ids:
        arr.add(id.toJson())
      node[idsKey] = arr
    for rr in idsVal.asReference:
      node[idsKey] = rr.toJson()
  return node

func toJson*[T](req: ChangesRequest[T]): JsonNode =
  ## Serialise ChangesRequest to JSON arguments object (RFC 8620 section 5.2).
  ## Omits ``maxChanges`` when none.
  var node = newJObject()
  node["accountId"] = req.accountId.toJson()
  node["sinceState"] = req.sinceState.toJson()
  for mc in req.maxChanges:
    node["maxChanges"] = mc.toJson()
  return node

func toJson*[T, C, U](req: SetRequest[T, C, U]): JsonNode =
  ## Serialise SetRequest to JSON arguments object (RFC 8620 section 5.3).
  ## Wire key order: ``accountId, ifInState, create, destroy, update``.
  ## ``C.toJson`` serialises each create entry; ``U.toJson`` serialises
  ## the whole update container. Both resolve at instantiation via
  ## ``mixin``. Entity-specific extension keys (e.g. ``onDestroyRemoveEmails``)
  ## are appended by the builder after this function returns.
  mixin toJson
  var node = newJObject()
  node["accountId"] = req.accountId.toJson()
  for s in req.ifInState:
    node["ifInState"] = s.toJson()
  for createMap in req.create:
    var createObj = newJObject()
    for k, v in tables.pairs(createMap):
      createObj[$k] = v.toJson()
    node["create"] = createObj
  for destroyVal in req.destroy:
    let destroyKey = referencableKey("destroy", destroyVal)
    for ids in destroyVal.asDirect:
      var arr = newJArray()
      for id in ids:
        arr.add(id.toJson())
      node[destroyKey] = arr
    for rr in destroyVal.asReference:
      node[destroyKey] = rr.toJson()
  for updateContainer in req.update:
    node["update"] = updateContainer.toJson()
  return node

func toJson*[T, CopyItem](req: CopyRequest[T, CopyItem]): JsonNode =
  ## Serialise CopyRequest to JSON arguments object (RFC 8620 section 5.4).
  ## ``create`` is required (always emitted). ``onSuccessDestroyOriginal``
  ## is emitted only when non-default (``true``); ``cdmKeep`` omits the key
  ## per RFC 8620 §5.4's default-omission convention. ``CopyItem.toJson``
  ## resolves at instantiation via ``mixin``.
  mixin toJson
  var node = newJObject()
  node["fromAccountId"] = req.fromAccountId.toJson()
  for s in req.ifFromInState:
    node["ifFromInState"] = s.toJson()
  node["accountId"] = req.accountId.toJson()
  for s in req.ifInState:
    node["ifInState"] = s.toJson()
  var createObj = newJObject()
  for k, v in tables.pairs(req.create):
    createObj[$k] = v.toJson()
  node["create"] = createObj
  case req.destroyMode.kind
  of cdmKeep:
    discard
  of cdmDestroyAfterSuccess:
    node["onSuccessDestroyOriginal"] = %true
    for s in req.destroyMode.destroyIfInState:
      node["destroyFromIfInState"] = s.toJson()
  return node
