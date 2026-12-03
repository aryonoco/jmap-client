# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Request builder for constructing JMAP method call batches (RFC 8620
## section 3.3). Accumulates typed method invocations and capability URIs,
## producing a sealed ``BuiltRequest`` via ``freeze()``. Each ``add*``
## function returns a phantom-typed ``ResponseHandle[T]`` for type-safe
## response extraction via ``dispatch.get[T]``.
##
## **Lifecycle.** ``RequestBuilder`` (mutable accumulator) → ``BuiltRequest``
## (frozen, branded carrier) → ``DispatchedResponse`` (received, branded
## artifact) → ``T`` (typed value). Each phase is a distinct type; the
## brand carried on every handle and every dispatched response makes
## cross-builder and cross-client misuse a programming error caught at
## extraction time (``gekHandleMismatch``).
##
## **Pure functional core.** Each ``add*`` returns a new
## ``(RequestBuilder, ResponseHandle[T])`` tuple.
##
## **Capability auto-collection.** Each ``add*`` registers its entity's
## capability URI. The ``using`` array in the built Request is automatically
## deduplicated.
##
## **Call ID generation.** Auto-incrementing "c0", "c1", "c2"... (Decision
## 3.2A). Call IDs are scoped to a single builder instance; the
## ``BuilderId`` brand distinguishes builder instances.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/sequtils
import std/tables

import ../types
import ../types/envelope
import ../types/validation
import ../serialisation/serde_envelope
import ../serialisation/serde_field_echo
import ../serialisation/serde_framework
import ../serialisation/serde_primitives
import ../serialisation/serde_session
import ./methods
import ./decode_methods
import ./dispatch
import ./call_meta

# =============================================================================
# RequestBuilder type
# =============================================================================

{.push ruleOff: "objects".}

type RequestBuilder* = object
  ## Single-use accumulator for constructing a JMAP Request (RFC 8620
  ## section 3.3). Each builder carries a ``BuilderId`` brand minted at
  ## construction; that brand travels into every handle the builder
  ## issues and into the ``BuiltRequest`` produced by ``freeze``, so
  ## extraction can detect cross-builder / cross-client misuse. Uncopyable
  ## (A7d) — ownership transfers via ``sink`` at every ``add*`` / ``freeze``.
  ##
  ## Async dispatch (post-1.0) returns ``DispatchedRequest`` from ``sendAsync``;
  ## see ``docs/policy/03-rfc-extension-policy.md``.
  ##
  ## **Threading.** Movable, never shared. ``=copy`` and ``=dup`` are
  ## ``{.error.}``, so a second alias is a compile error rather than a
  ## race — exactly one owner exists at any instant, and each ``add*``
  ## / ``freeze`` moves that ownership on. The owner may be any thread;
  ## the builder crosses a thread boundary by move, never by sharing.
  ## The escape hatches (``addEcho``, ``addCapabilityInvocation``) store
  ## the caller's ``JsonNode`` as given, so that argument stays aliased
  ## by whoever supplied it — treat it as handed over, because any use
  ## of the alias once the builder has crossed threads races on the
  ## non-atomic ``--mm:arc`` reference counts.
  id: BuilderId ## per-builder dispatch brand
  nextCallId: int ## monotonic counter for "c0", "c1", ...
  invocations: seq[Invocation] ## accumulated method calls
  callLimits: seq[CallLimitMeta]
    ## per-call object-count metadata, parallel to invocations
  capabilityUris: seq[CapabilityUri] ## deduplicated capability URIs

type BuiltRequest* = object
  ## Frozen, dispatch-ready request. Produced by ``RequestBuilder.freeze``;
  ## consumed by ``JmapClient.send``. Carries the builder's brand so the
  ## ``DispatchedResponse`` returned from ``send`` carries the same
  ## brand, allowing handles issued by the same builder to match at
  ## extraction.
  ##
  ## Async dispatch (post-1.0) consumes a ``BuiltRequest`` via ``sendAsync``,
  ## yielding ``DispatchedRequest``; see
  ## ``docs/policy/03-rfc-extension-policy.md``.
  ##
  ## **Threading.** Movable, never shared — the same uncopyable contract
  ## as ``RequestBuilder``. ``send`` consumes the value, so two threads
  ## cannot hold, let alone dispatch, the same request: the second
  ## dispatch does not compile.
  rawRequest: Request
  rawBuilderId: BuilderId
  rawCallLimits: seq[CallLimitMeta]

{.pop.}

# Uncopyable lifecycle contract (P16/P21). Both ``RequestBuilder`` and
# ``BuiltRequest`` have exactly one owner; ownership transfers via ``sink`` at
# every phase boundary — each ``add*`` consumes the builder and returns the
# next, ``freeze`` consumes the builder and yields the ``BuiltRequest``, and
# ``send`` consumes the ``BuiltRequest``. Combining ``=copy`` and ``=dup`` with
# the ``{.error.}`` pragma turns a non-last-read into a compile error of the
# form *"requires a copy because it's not the last read of '<name>'"*, so
# freezing or ``add*``-ing the same builder twice — and dispatching the same
# ``BuiltRequest`` twice — cannot compile (the brand-alias hazard is closed at
# the type level, not merely advised by ``sink``). A retry replays the chain
# from a fresh ``newBuilder``. A fallible builder returns the next builder
# inside a ``Result`` tuple; because the builder is uncopyable, application code
# moves it out (``var r = …; doAssert r.isOk; let (b, h) = move(r.value)``)
# rather than copying it via ``.get`` / ``.expect``.

func `=copy`*(
  dst: var BuiltRequest, src: BuiltRequest
) {.error: "BuiltRequest is uncopyable; transfer ownership via `sink`".}
func `=dup`*(
  src: BuiltRequest
): BuiltRequest {.error: "BuiltRequest is uncopyable; transfer ownership via `sink`".}

func `=copy`*(
  dst: var RequestBuilder, src: RequestBuilder
) {.error: "RequestBuilder is uncopyable; transfer ownership via `sink`".}
func `=dup`*(
  src: RequestBuilder
): RequestBuilder {.
  error: "RequestBuilder is uncopyable; transfer ownership via `sink`"
.}

func initRequestBuilder*(id: BuilderId): RequestBuilder =
  ## Module-private surface — exported with ``*`` so ``client.nim`` and
  ## tests under ``tests/`` can construct, filtered from the protocol
  ## hub. Creates a fresh builder branded with ``id``, counter at zero,
  ## no invocations, and ``urn:ietf:params:jmap:core`` pre-declared in
  ## ``using``. RFC 8620 §3.2 obliges clients to declare every
  ## capability they need to use; ``core`` is the foundational namespace
  ## that every JMAP method implicitly relies on (Result-Reference,
  ## sessionState, etc.). Lenient servers (Stalwart 0.15.5) accept
  ## requests with ``core`` omitted; strict servers (Apache James 3.9)
  ## reject them with ``unknownMethod (Missing capability(ies):
  ## urn:ietf:params:jmap:core)``. Pre-declaring it makes the client
  ## portable across both.
  return RequestBuilder(
    id: id,
    nextCallId: 0,
    invocations: @[],
    callLimits: @[],
    # literal IETF URN, always parses Ok
    capabilityUris: @[parseCapabilityUri("urn:ietf:params:jmap:core").get()],
  )

func builderId*(b: RequestBuilder): BuilderId =
  ## Hub-private accessor — the builder's brand. Reachable via direct
  ## ``import jmap_client/internal/protocol/builder``; filtered from
  ## the protocol hub so application developers never see brands.
  b.id

# =============================================================================
# Read-only accessors (immutability by default)
# =============================================================================

func methodCallCount*(b: RequestBuilder): int =
  ## Number of method calls accumulated so far.
  return b.invocations.len

func isEmpty*(b: RequestBuilder): bool =
  ## True if no method calls have been added.
  return b.invocations.len == 0

func capabilities*(b: RequestBuilder): seq[string] =
  ## Snapshot of the deduplicated capability URIs registered so far.
  ## Returned as ``seq[string]`` for API parity with ``Request.using``
  ## (RFC 8620 §3.3 wire format).
  return b.capabilityUris.mapIt($it)

# =============================================================================
# Freeze — sealed snapshot into a branded BuiltRequest
# =============================================================================

func freeze*(b: sink RequestBuilder): BuiltRequest =
  ## Snapshots the builder's accumulated state into a sealed, branded
  ## carrier.
  ##
  ## **Consumes ``b`` structurally.** ``freeze`` takes ``sink
  ## RequestBuilder`` and ``RequestBuilder`` is uncopyable (``=copy`` /
  ## ``=dup`` are ``{.error.}``), so the lifecycle is one builder, one freeze
  ## (P16/P21): freezing the same builder twice — or calling any ``add*`` on it
  ## after ``freeze`` — fails to compile (*"requires a copy because it's not the
  ## last read"*). For an independent frozen view, replay the chain from a fresh
  ## ``newBuilder`` / ``initRequestBuilder``.
  ##
  ## ``createdIds`` is always ``none`` — proxy splitting is a Layer 4
  ## concern.
  BuiltRequest(
    rawRequest: initRequest(
      b.capabilityUris.mapIt($it), b.invocations, Opt.none(Table[CreationId, Id])
    ),
    rawBuilderId: b.id,
    rawCallLimits: b.callLimits,
  )

func request*(br: BuiltRequest): Request =
  ## Hub-private accessor (filtered from the protocol hub). Reachable
  ## via direct ``import jmap_client/internal/protocol/builder``.
  br.rawRequest

func builderId*(br: BuiltRequest): BuilderId =
  ## Hub-private accessor — the brand of the issuing builder.
  br.rawBuilderId

func callLimits*(br: BuiltRequest): lent seq[CallLimitMeta] =
  ## Hub-private accessor — per-call object-count metadata, parallel to
  ## ``br.request.methodCalls``. Used by internal validation in
  ## ``client.send`` to enforce server-declared ``maxObjectsInGet`` and
  ## ``maxObjectsInSet`` from typed counts rather than raw JSON
  ## traversal of ``inv.arguments``.
  ## Borrowed view (`lent`, P12) — read-only, no per-call deep copy of the
  ## sealed container.
  br.rawCallLimits

func toJson*(br: BuiltRequest): JsonNode =
  ## Canonical-form rendering of the JMAP batch this BuiltRequest will
  ## dispatch (RFC 8620 §3.3). Top-level key order is fixed: ``using``,
  ## ``methodCalls``, then ``createdIds`` (when present).
  ##
  ## Application-facing diagnostic seam, analogous to SQLite's
  ## ``sqlite3_expanded_sql(stmt)``: render what is about to be sent
  ## without performing I/O. For the bytes that actually crossed the
  ## wire (after TLS, content-length headers, retries, etc.), set a
  ## debug callback on the ``JmapClient`` via ``setDebugCallback``.
  ##
  ## Byte order locked by A28b
  ## (``tests/property/twire_determinism.nim``).
  br.rawRequest.toJson()

func builtRequestFromParts*(
    request: Request, builderId: BuilderId, callLimits: seq[CallLimitMeta] = @[]
): BuiltRequest =
  ## Constructs a ``BuiltRequest`` from already-computed parts, bypassing
  ## ``RequestBuilder.freeze()``. Hub-private (filtered out of
  ## ``protocol.nim``'s re-export). Reachable only via whitebox internal
  ## imports under ``tests/`` (H10-permitted) and by ``RequestBuilder``
  ## itself. Production code uses ``RequestBuilder.freeze()``.
  BuiltRequest(rawRequest: request, rawBuilderId: builderId, rawCallLimits: callLimits)

# =============================================================================
# Internal helpers (not exported)
# =============================================================================

func nextId(b: RequestBuilder): MethodCallId =
  ## Computes the next call ID from the current counter without mutation.
  ## The ``"c<N>"`` shape is provably non-empty (D3.9) so the smart
  ## constructor cannot Err here.
  parseMethodCallId("c" & $b.nextCallId).get()

func withCapability(caps: seq[CapabilityUri], cap: CapabilityUri): seq[CapabilityUri] =
  ## Returns a new capability list with ``cap`` added if not already present.
  if cap in caps:
    caps
  else:
    caps & @[cap]

func addInvocation*(
    b: sink RequestBuilder,
    name: MethodName,
    args: JsonNode,
    capability: CapabilityUri,
    meta: CallLimitMeta = CallLimitMeta(kind: clmOther),
): (RequestBuilder, MethodCallId) =
  ## Constructs an Invocation and returns a new builder with it accumulated.
  ## ``name`` is typed — illegal (empty) names are structurally impossible.
  ## ``meta`` records the per-call object-count signature for the
  ## internal validation in ``client.send``; defaults to ``clmOther``
  ## (no per-call
  ## object-count limit applies). The accumulated builder preserves the
  ## brand of ``b`` (``b.id``), so every handle minted from this point
  ## carries the same ``BuilderId``.
  let callId = b.nextId()
  let inv = initInvocation(name, args, callId)
  return (
    RequestBuilder(
      id: b.id,
      nextCallId: b.nextCallId + 1,
      invocations: b.invocations & @[inv],
      callLimits: b.callLimits & @[meta],
      capabilityUris: withCapability(b.capabilityUris, capability),
    ),
    callId,
  )

# =============================================================================
# Template for non-query add* methods
# =============================================================================

template addMethodImpl(
    b: RequestBuilder,
    T: typedesc,
    methodNameResolver: untyped,
    req: typed,
    RespType: typedesc,
): untyped =
  ## Shared boilerplate for non-query add* functions: mixin resolution,
  ## toJson serialisation, invocation accumulation, handle wrapping.
  ## ``methodNameResolver`` is the per-verb resolver (e.g. ``getMethodName``),
  ## resolved via ``mixin`` at the caller's scope. Passing the wrong verb
  ## for an entity (e.g. ``setMethodName`` on Thread) is a compile error.
  mixin methodNameResolver, capabilityUri
  let args = req.toJson()
  let (newBuilder, callId) =
    addInvocation(b, methodNameResolver(T), args, capabilityUri(T))
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[RespType](callId, brand))

# =============================================================================
# addEcho — Core/echo (RFC 8620 section 4)
# =============================================================================

func addEcho*(
    b: sink RequestBuilder, args: JsonNode
): (RequestBuilder, ResponseHandle[RawJson]) =
  ## Adds a Core/echo invocation (RFC 8620 section 4). The server echoes
  ## the arguments back unchanged. Useful for connectivity testing. The
  ## echo comes back as ``RawJson`` text: what is received never reaches a
  ## ``JsonNode``.
  ##
  ## ``args`` is ``JsonNode``: P19 exception (A22b): RFC 8620 §4 Core/echo
  ## returns input verbatim, so no typed schema can constrain the payload.
  let (newBuilder, callId) = b.addInvocation(
    mnCoreEcho,
    args,
    # literal IETF URN, always parses Ok
    parseCapabilityUri("urn:ietf:params:jmap:core").get(),
  )
  let brand = newBuilder.id
  return (newBuilder, initResponseHandle[RawJson](callId, brand))

# =============================================================================
# addCapabilityInvocation — RFC 8620 §2.5 vendor capability escape
# =============================================================================

func addRawInvocation(
    b: sink RequestBuilder,
    rawName: string,
    args: JsonNode,
    capability: CapabilityUri,
    meta: CallLimitMeta = CallLimitMeta(kind: clmOther),
): Result[(RequestBuilder, MethodCallId), ValidationError] =
  ## Module-private helper. Constructs an ``Invocation`` via
  ## ``parseInvocation`` so the verbatim wire name is preserved (the
  ## typed-enum ``addInvocation`` writes ``$name``, which is symbol-
  ## valued for ``mnUnknown`` and therefore lossy for vendor methods).
  ## Returns Result because ``parseInvocation`` validates non-empty
  ## rawName; the sole caller ``addCapabilityInvocation`` pre-validates
  ## via the ``MethodNameLiteral`` smart constructor, so the err arm is
  ## unreachable in practice.
  let callId = b.nextId()
  let inv = ?parseInvocation(rawName, args, callId)
  ok(
    (
      RequestBuilder(
        id: b.id,
        nextCallId: b.nextCallId + 1,
        invocations: b.invocations & @[inv],
        callLimits: b.callLimits & @[meta],
        capabilityUris: withCapability(b.capabilityUris, capability),
      ),
      callId,
    )
  )

func addCapabilityInvocation*(
    b: sink RequestBuilder,
    capability: CapabilityUri,
    methodName: MethodNameLiteral,
    args: JsonNode,
): Result[(RequestBuilder, ResponseHandle[RawJson]), ValidationError] =
  ## RFC 8620 §2.5 vendor-capability escape — 2nd documented send-side
  ## P19 exception (alongside ``addEcho``).
  ##
  ## ``args`` is ``JsonNode``: P19 exception (A22b): RFC 8620 §2.5 vendor
  ## URN namespaces carry payloads the library cannot enumerate.
  ##
  ## **Vendor capabilities only.** Vendor URN namespaces
  ## (``urn:com:vendor:*``, ``urn:io:vendor:*``, …) are reserved per
  ## RFC 8620 §2.5 for capabilities the library cannot enumerate.
  ##
  ## **Standard IETF capabilities** (``urn:ietf:params:jmap:*``) MUST
  ## use the typed ``add<Entity><Method>`` family. That family is fully
  ## ``JsonNode``-free; this proc is the only public send-side
  ## ``JsonNode`` escape (other than ``addEcho``). H11 lint
  ## mechanically blocks the typed family from re-acquiring
  ## ``JsonNode`` parameters.
  ##
  ## ``capability`` auto-threads into ``Request.using[]`` via the
  ## linear-scan dedup shared with the typed family. ``methodName``
  ## arrives as a typed ``MethodNameLiteral`` — the wire-shape check
  ## (1..255 octets, no control chars, contains ``/``) lives in
  ## ``parseMethodNameLiteral`` (P15). ``args`` must be a non-nil
  ## JObject (RFC 8620 §3.2); a nil or non-JObject node fails on the
  ## Result rail before reaching ``parseInvocation`` (which does not
  ## validate ``arguments``). Returns ``ResponseHandle[RawJson]``
  ## because the response shape is vendor-defined.
  if args.isNil:
    return err(validationError("VendorInvocation", "args must be a JSON object", "nil"))
  if args.kind != JObject:
    return
      err(validationError("VendorInvocation", "args must be a JSON object", $args.kind))
  let (b1, callId) = ?addRawInvocation(b, $methodName, args, capability)
  let brand = b1.id
  ok((b1, initResponseHandle[RawJson](callId, brand)))

# =============================================================================
# addGet — Foo/get (RFC 8620 section 5.1)
# =============================================================================

func addGet*[T](
    b: sink RequestBuilder,
    accountId: AccountId,
    ids: Opt[Referencable[seq[Id]]] = Opt.none(Referencable[seq[Id]]),
): (RequestBuilder, ResponseHandle[GetResponse[T]]) =
  ## Adds a full-record Foo/get invocation — every property is returned.
  ## Hub-private — exposed via per-entity wrappers in ``mail_builders.nim``.
  ## Typed property projection flows through ``addGetSelected`` and the
  ## ``addPartial<E>Get`` wrappers instead (A3.6).
  mixin getMethodName, capabilityUri
  let req = GetRequest[T](accountId: accountId, ids: ids)
  let args = req.toJson()
  let meta = getMeta(ids)
  let (newBuilder, callId) =
    addInvocation(b, getMethodName(T), args, capabilityUri(T), meta)
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[GetResponse[T]](callId, brand))

func addGetSelected*[T, P](
    b: sink RequestBuilder,
    accountId: AccountId,
    ids: Opt[Referencable[seq[Id]]],
    properties: NonEmptySeq[P],
): (RequestBuilder, ResponseHandle[GetResponse[T]]) =
  ## Foo/get with a typed property projection. Returns ``GetResponse[T]``
  ## where ``T`` is a filter-tolerant ``PartialT``. Hub-private — exposed
  ## via the ``addPartial<E>Get`` wrappers in the mail layer (A3.6).
  mixin getMethodName, capabilityUri, wireName
  let req = GetRequest[T](accountId: accountId, ids: ids)
  var args = req.toJson()
  var arr = newJArray()
  for p in properties:
    arr.add(%wireName(p))
  args["properties"] = arr
  let meta = getMeta(ids)
  let (newBuilder, callId) =
    addInvocation(b, getMethodName(T), args, capabilityUri(T), meta)
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[GetResponse[T]](callId, brand))

# =============================================================================
# addChanges — Foo/changes (RFC 8620 section 5.2)
# =============================================================================

func addChanges*[T, RespT](
    b: sink RequestBuilder,
    accountId: AccountId,
    sinceState: JmapState,
    maxChanges: Opt[MaxChanges] = Opt.none(MaxChanges),
): (RequestBuilder, ResponseHandle[RespT]) =
  ## Adds a Foo/changes invocation. Retrieves identifiers for records that
  ## have changed since a given state. ``RespT`` is the concrete response
  ## type the caller expects — ``ChangesResponse[T]`` for standard entities,
  ## or an extended composition type (e.g. ``MailboxChangesResponse`` with
  ## its RFC 8621 §2.2 ``updatedProperties`` field). Request wire shape is
  ## unchanged; only the typed response varies.
  let req = ChangesRequest[T](
    accountId: accountId, sinceState: sinceState, maxChanges: maxChanges
  )
  addMethodImpl(b, T, changesMethodName, req, RespT)

template addChanges*[T](
    b: RequestBuilder,
    accountId: AccountId,
    sinceState: JmapState,
    maxChanges: Opt[MaxChanges] = Opt.none(MaxChanges),
): untyped =
  ## Single-type-parameter Foo/changes alias. Resolves
  ## ``changesResponseType(T)`` at the call site via template expansion;
  ## delegates to the two-parameter ``addChanges[T, RespT]`` with that
  ## resolved response type. Every registered entity module supplies its
  ## own ``changesResponseType(T)`` template (see
  ## ``mail/mail_entities.nim`` for the five mail entities).
  addChanges[T, changesResponseType(T)](b, accountId, sinceState, maxChanges)

# =============================================================================
# addSet — Foo/set (RFC 8620 section 5.3)
# =============================================================================

func addSet*[T, C, U, R](
    b: sink RequestBuilder,
    accountId: AccountId,
    ifInState: Opt[JmapState] = Opt.none(JmapState),
    create: Opt[Table[CreationId, C]] = Opt.none(Table[CreationId, C]),
    update: Opt[U] = Opt.none(U),
    destroy: Opt[Referencable[seq[Id]]] = Opt.none(Referencable[seq[Id]]),
): (RequestBuilder, ResponseHandle[R]) =
  ## Foo/set (RFC 8620 section 5.3). ``T`` = entity, ``C`` = typed create
  ## value, ``U`` = whole-container update algebra, ``R`` = response type.
  ## Hub-private — exposed via per-entity wrappers in ``mail_builders.nim``.
  ## ``setMethodName``, ``capabilityUri``, ``C.toJson``, and ``U.toJson``
  ## all resolve at instantiation via ``mixin``.
  mixin setMethodName, capabilityUri, toJson
  let req = SetRequest[T, C, U](
    accountId: accountId,
    ifInState: ifInState,
    create: create,
    update: update,
    destroy: destroy,
  )
  let args = req.toJson()
  let meta = setMeta(create, update, destroy)
  let (newBuilder, callId) =
    addInvocation(b, setMethodName(T), args, capabilityUri(T), meta)
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[R](callId, brand))

# =============================================================================
# addCopy — Foo/copy (RFC 8620 section 5.4)
# =============================================================================

func addCopy*[T, CopyItem, R](
    b: sink RequestBuilder,
    fromAccountId: AccountId,
    accountId: AccountId,
    create: Table[CreationId, CopyItem],
    ifFromInState: Opt[JmapState] = Opt.none(JmapState),
    ifInState: Opt[JmapState] = Opt.none(JmapState),
    destroyMode: CopyDestroyMode = keepOriginals(),
): (RequestBuilder, ResponseHandle[R]) =
  ## Foo/copy (RFC 8620 section 5.4). ``T`` = entity, ``CopyItem`` = typed
  ## per-entry create-value, ``R`` = response type. ``destroyMode`` defaults
  ## to ``keepOriginals()``. Hub-private — exposed via per-entity wrappers
  ## in ``mail_builders.nim``. ``copyMethodName``, ``capabilityUri``, and
  ## ``CopyItem.toJson`` resolve at instantiation via ``mixin``. Per RFC
  ## 8620 §5.4, /copy is a /set-class operation; the meta carries
  ## ``objectCount = Opt.some(create.len)``.
  mixin copyMethodName, capabilityUri, toJson
  let req = CopyRequest[T, CopyItem](
    fromAccountId: fromAccountId,
    ifFromInState: ifFromInState,
    accountId: accountId,
    ifInState: ifInState,
    create: create,
    destroyMode: destroyMode,
  )
  let args = req.toJson()
  let meta = CallLimitMeta(kind: clmSet, objectCount: Opt.some(create.len))
  let (newBuilder, callId) =
    addInvocation(b, copyMethodName(T), args, capabilityUri(T), meta)
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[R](callId, brand))

# =============================================================================
# addQuery — Foo/query (RFC 8620 section 5.5)
# =============================================================================

func addQuery*[T, C, SortT](
    b: sink RequestBuilder,
    accountId: AccountId,
    filter: Opt[Filter[C]] = default(Opt[Filter[C]]),
    sort: Opt[seq[SortT]] = default(Opt[seq[SortT]]),
    queryParams: QueryParams = QueryParams(),
): (RequestBuilder, ResponseHandle[QueryResponse[T]]) =
  ## Foo/query. ``T`` = entity, ``C`` = filter-condition type, ``SortT`` =
  ## sort-element type. Hub-private — exposed via per-entity wrappers in
  ## ``mail_builders.nim``. ``C.toJson`` resolves via ``mixin`` at the
  ## caller's instantiation scope through the ``serializeOptFilter`` →
  ## ``Filter[C].toJson`` cascade.
  mixin queryMethodName, capabilityUri, toJson
  let args = assembleQueryArgs(
    accountId, serializeOptFilter(filter), serializeOptSort(sort), queryParams
  )
  let (newBuilder, callId) =
    addInvocation(b, queryMethodName(T), args, capabilityUri(T))
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[QueryResponse[T]](callId, brand))

# =============================================================================
# addQueryChanges — Foo/queryChanges (RFC 8620 section 5.6)
# =============================================================================

func addQueryChanges*[T, C, SortT](
    b: sink RequestBuilder,
    accountId: AccountId,
    sinceQueryState: JmapState,
    filter: Opt[Filter[C]] = default(Opt[Filter[C]]),
    sort: Opt[seq[SortT]] = default(Opt[seq[SortT]]),
    maxChanges: Opt[MaxChanges] = Opt.none(MaxChanges),
    upToId: Opt[Id] = Opt.none(Id),
    calculateTotal: bool = false,
): (RequestBuilder, ResponseHandle[QueryChangesResponse[T]]) =
  ## Foo/queryChanges. Takes ``calculateTotal`` directly — RFC 8620
  ## section 5.6 defines no window fields for /queryChanges. Hub-private
  ## — exposed via per-entity wrappers in ``mail_builders.nim``.
  ## ``C.toJson`` resolves via ``mixin`` at the caller's instantiation
  ## scope.
  mixin queryChangesMethodName, capabilityUri, toJson
  let args = assembleQueryChangesArgs(
    accountId,
    sinceQueryState,
    serializeOptFilter(filter),
    serializeOptSort(sort),
    maxChanges,
    upToId,
    calculateTotal,
  )
  let (newBuilder, callId) =
    addInvocation(b, queryChangesMethodName(T), args, capabilityUri(T))
  let brand = newBuilder.id
  (newBuilder, initResponseHandle[QueryChangesResponse[T]](callId, brand))

# =============================================================================
# Single-type-parameter query overloads (resolve filter via template expansion)
# =============================================================================
#
# Templates because filterType(T) must appear in type positions that are
# resolved at the call site. For entity-typed sort, use the three-parameter
# addQuery[T, C, S] / addQueryChanges[T, C, S] forms directly.

template addQuery*[T](
    b: RequestBuilder, accountId: AccountId
): (RequestBuilder, ResponseHandle[QueryResponse[T]]) =
  ## Single-type-parameter Foo/query. Resolves the filter condition type
  ## from ``filterType(T)`` at the call site; uses the protocol-level
  ## ``Comparator`` for sort. For entity-typed sort, use the three-parameter
  ## ``addQuery[T, C, S]`` directly.
  addQuery[T, filterType(T), Comparator](b, accountId)

template addQueryChanges*[T](
    b: RequestBuilder, accountId: AccountId, sinceQueryState: JmapState
): (RequestBuilder, ResponseHandle[QueryChangesResponse[T]]) =
  ## Single-type-parameter Foo/queryChanges. Same resolution as ``addQuery[T]``.
  addQueryChanges[T, filterType(T), Comparator](b, accountId, sinceQueryState)

template addSet*[T](b: RequestBuilder, accountId: AccountId): untyped =
  ## Single-type-parameter Foo/set alias. Resolves ``createType(T)``,
  ## ``updateType(T)``, and ``setResponseType(T)`` at the call site via
  ## template expansion; delegates to the four-parameter
  ## ``addSet[T, C, U, R]``. For calls that supply ``create`` / ``update``
  ## / ``destroy`` (the common case), invoke the four-parameter form
  ## directly — the template deliberately takes only ``b`` and
  ## ``accountId`` to avoid referencing template-returning-typedesc calls
  ## inside a template's own parameter-list default expressions (Nim limitation).
  addSet[T, createType(T), updateType(T), setResponseType(T)](b, accountId)

template addCopy*[T](
    b: RequestBuilder, fromAccountId: AccountId, accountId: AccountId, create: untyped
): untyped =
  ## Single-type-parameter Foo/copy alias. Resolves ``copyItemType(T)``
  ## and ``copyResponseType(T)`` at the call site via template expansion;
  ## delegates to the three-parameter ``addCopy[T, CopyItem, R]``.
  ## For calls that override ``ifFromInState`` / ``ifInState`` /
  ## ``destroyMode``, invoke the three-parameter form directly.
  addCopy[T, copyItemType(T), copyResponseType(T)](b, fromAccountId, accountId, create)

# =============================================================================
# Argument-construction helpers (reduce Opt.some/direct nesting at call sites)
# =============================================================================

func directIds*(ids: openArray[Id]): Opt[Referencable[seq[Id]]] =
  ## Wraps a sequence of IDs into ``Opt[Referencable[seq[Id]]]`` for direct
  ## (non-reference) use. Eliminates the ``Opt.some(direct(@[...]))`` nesting
  ## at call sites.
  return Opt.some(direct(@ids))
