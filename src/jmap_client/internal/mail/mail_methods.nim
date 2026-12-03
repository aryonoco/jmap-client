# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Custom builder functions and response types for methods that need
## special handling beyond the generic ``addGet``/``addSet``/etc. builders.
## Covers VacationResponse (RFC 8621 §8), Email/parse (§4.9), and
## SearchSnippet/get (§5.1).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../types
import ../types/envelope
import ../serialisation/serde
import ../serialisation/serde_diagnostics
import ../serialisation/serde_envelope
import ../serialisation/serde_field_echo
import ../serialisation/serde_framework
import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../protocol/methods
import ../protocol/dispatch
import ../protocol/builder
import ../protocol/call_meta
import ../protocol/jmap_error
import ./vacation
import ./snippet
import ./email
import ./mail_filters
import ./mail_builders
import ./serde_email
import ./serde_snippet
import ./serde_vacation

const VacationResponseCapUri =
  # literal IETF URN, always parses Ok
  parseCapabilityUri("urn:ietf:params:jmap:vacationresponse").get()
const MailCapUri =
  # literal IETF URN, always parses Ok
  parseCapabilityUri("urn:ietf:params:jmap:mail").get()

# =============================================================================
# VacationResponse/get
# =============================================================================

func addVacationResponseGet*(
    b: sink RequestBuilder, accountId: AccountId
): (RequestBuilder, ResponseHandle[GetResponse[VacationResponse]]) =
  ## Adds a full-record VacationResponse/get invocation (RFC 8621 section 8).
  ## Always fetches the singleton — no ``ids`` parameter. For a typed property
  ## projection, use ``addPartialVacationResponseGet`` (A3.6).
  let req = GetRequest[VacationResponse](
    accountId: accountId, ids: Opt.none(Referencable[seq[Id]])
  )
  let args = req.toJson()
  let (newBuilder, callId) = b.addInvocation(
    mnVacationResponseGet,
    args,
    VacationResponseCapUri,
    CallLimitMeta(kind: clmGet, idCount: Opt.some(1)),
  )
  let brand = newBuilder.builderId
  return (newBuilder, initResponseHandle[GetResponse[VacationResponse]](callId, brand))

func addPartialVacationResponseGet*(
    b: sink RequestBuilder,
    accountId: AccountId,
    properties: NonEmptySeq[VacationResponseGetProperty],
): (RequestBuilder, ResponseHandle[GetResponse[PartialVacationResponse]]) =
  ## Sparse VacationResponse/get returning typed ``PartialVacationResponse``
  ## (RFC 8621 §8 + A3.6). Always fetches the singleton — no ``ids``. Hand-
  ## rolled rather than routed through ``addGetSelected`` because the
  ## singleton needs ``idCount: Opt.some(1)`` (``getMeta(none)`` would yield
  ## ``idCount: Opt.none``).
  let req = GetRequest[PartialVacationResponse](
    accountId: accountId, ids: Opt.none(Referencable[seq[Id]])
  )
  var args = req.toJson()
  var arr = newJArray()
  for p in properties:
    arr.add(%wireName(p))
  args["properties"] = arr
  let (newBuilder, callId) = b.addInvocation(
    mnVacationResponseGet,
    args,
    VacationResponseCapUri,
    CallLimitMeta(kind: clmGet, idCount: Opt.some(1)),
  )
  let brand = newBuilder.builderId
  return (
    newBuilder, initResponseHandle[GetResponse[PartialVacationResponse]](callId, brand)
  )

# =============================================================================
# VacationResponse/set
# =============================================================================

func addVacationResponseSet*(
    b: sink RequestBuilder,
    accountId: AccountId,
    update: VacationResponseUpdateSet,
    ifInState: Opt[JmapState] = Opt.none(JmapState),
): (RequestBuilder, ResponseHandle[SetResponse[NoCreate, PartialVacationResponse]]) =
  ## Adds a VacationResponse/set invocation (RFC 8621 section 8). Typed
  ## ``VacationResponseUpdateSet`` per Design §4.1 (Part F migration).
  ## Singleton id remains hardcoded from ``VacationResponseSingletonId``.
  ##
  ## VacationResponse/set is singleton-only per RFC 8621 §8 — no create
  ## rail. ``T`` is ``NoCreate`` per A4 D6: a server emitting a
  ## ``created[cid]`` entry on this method is tolerated leniently (the
  ## entry parses to ``NoCreate()`` and carries no payload). ``U`` is
  ## ``PartialVacationResponse`` (A4 D2 typed three-state echo).
  var args = newJObject()
  args["accountId"] = accountId.toJson()
  for state in ifInState:
    args["ifInState"] = state.toJson()
  var updateMap = newJObject()
  updateMap[VacationResponseSingletonId] = update.toJson()
  args["update"] = updateMap
  let (newBuilder, callId) = b.addInvocation(
    mnVacationResponseSet,
    args,
    VacationResponseCapUri,
    CallLimitMeta(kind: clmSet, objectCount: Opt.some(1)),
  )
  let brand = newBuilder.builderId
  return (
    newBuilder,
    initResponseHandle[SetResponse[NoCreate, PartialVacationResponse]](callId, brand),
  )

# =============================================================================
# EmailParseResponse (RFC 8621 §4.9)
# =============================================================================

{.push ruleOff: "objects".}

type
  EmailParseResponse* = object
    ## Response to Email/parse (RFC 8621 §4.9). Maps blob IDs to parsed
    ## email representations. ``notParseable`` uses Nim spelling; the wire
    ## key is ``"notParsable"`` (RFC spelling).
    accountId*: AccountId
    parsed*: WireMap[BlobId, ParsedEmail]
    notParseable*: seq[BlobId]
    notFound*: seq[BlobId]
    failures*: seq[ItemFailure]
      ## The ``parsed`` entries that did not decode, by blob id; a failed
      ## entry appears nowhere in ``parsed``.

  SearchSnippetGetResponse* = object
    ## Response to SearchSnippet/get (RFC 8621 §5.1). Returns search
    ## context snippets for a set of email IDs against a filter.
    accountId*: AccountId
    list*: seq[SearchSnippet]
    notFound*: seq[Id]
    failures*: seq[ItemFailure]
      ## The ``list`` entries that did not decode, by position; a failed
      ## entry appears nowhere in ``list``.

{.pop.}

# =============================================================================
# EmailParseResponse fromJson
# =============================================================================

func emailParseResponseFromJson(
    node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[EmailParseResponse, SerdeViolation] =
  ## Deserialise server JSON to ``EmailParseResponse``.
  ## Wire key ``"notParsable"`` maps to Nim field ``notParseable``.
  ?expectKind(node, JObject, path)
  let accountIdNode = ?fieldJString(node, "accountId", path)
  let accountId = ?AccountId.fromJson(accountIdNode, path / "accountId")
  let parsed = ?parseKeyedTable[BlobId, ParsedEmail](
    node{"parsed"}, parseBlobId, parsedEmailFromJson, path / "parsed"
  )
  let notParseable = ?collapseNullToEmptySeq(node, "notParsable", parseBlobId, path)
  let notFound = ?collapseNullToEmptySeq(node, "notFound", parseBlobId, path)
  ok(
    EmailParseResponse(
      accountId: accountId,
      parsed: parsed,
      notParseable: notParseable,
      notFound: notFound,
      failures: @[],
    )
  )

func fromJson(
    T: typedesc[EmailParseResponse], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[EmailParseResponse, SerdeViolation] =
  ## Module-private typedesc-overload wrapper. The same-module
  ## ``addEmailParse`` builder's ``initResponseHandle[EmailParseResponse]``
  ## resolves ``mixin fromJson`` to this overload and captures it into the
  ## handle's parser closure at builder-definition scope (RFC 8621 §4.9).
  ## ``emailParseResponseFromJson`` is the implementation; this wrapper
  ## exposes it through the ``T.fromJson(node)`` mixin-discovery path.
  discard $T # consumed for nimalyzer params rule
  emailParseResponseFromJson(node, path)

# =============================================================================
# SearchSnippetGetResponse fromJson
# =============================================================================

func searchSnippetGetResponseFromJson(
    node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[SearchSnippetGetResponse, SerdeViolation] =
  ## Deserialise server JSON to ``SearchSnippetGetResponse``.
  ?expectKind(node, JObject, path)
  let accountIdNode = ?fieldJString(node, "accountId", path)
  let accountId = ?AccountId.fromJson(accountIdNode, path / "accountId")
  let listNode = node{"list"}
  let list =
    if listNode.isNil or listNode.kind != JArray:
      newSeq[SearchSnippet]()
    else:
      var snippets: seq[SearchSnippet] = @[]
      for i, elem in listNode.getElems(@[]):
        snippets.add(?searchSnippetFromJson(elem, path / "list" / i))
      snippets
  let notFound = ?collapseNullToEmptySeq(node, "notFound", parseIdFromServer, path)
  ok(
    SearchSnippetGetResponse(
      accountId: accountId, list: list, notFound: notFound, failures: @[]
    )
  )

func fromJson(
    T: typedesc[SearchSnippetGetResponse],
    node: JsonNode,
    path: JsonPath = emptyJsonPath(),
): Result[SearchSnippetGetResponse, SerdeViolation] =
  ## Module-private typedesc-overload wrapper. The same-module
  ## ``addSearchSnippetGet`` / ``addSearchSnippetGetByRef`` builders'
  ## ``initResponseHandle[SearchSnippetGetResponse]`` resolves ``mixin
  ## fromJson`` to this overload and captures it into the handle's parser
  ## closure at builder-definition scope (RFC 8621 §5.1).
  ## ``searchSnippetGetResponseFromJson`` is the implementation; this
  ## wrapper exposes it through the ``T.fromJson(node)`` mixin-discovery path.
  discard $T # consumed for nimalyzer params rule
  searchSnippetGetResponseFromJson(node, path)

# =============================================================================
# addEmailParse — Email/parse (RFC 8621 §4.9)
# =============================================================================

func addEmailParse*(
    b: sink RequestBuilder,
    accountId: AccountId,
    blobIds: seq[BlobId],
    properties: Opt[NonEmptySeq[EmailGetProperty]] =
      Opt.none(NonEmptySeq[EmailGetProperty]),
    bodyFetchOptions: EmailBodyFetchOptions = default(EmailBodyFetchOptions),
): (RequestBuilder, ResponseHandle[EmailParseResponse]) =
  ## Adds an Email/parse invocation. ``blobIds`` is a plain seq (no result
  ## references — Email/parse doesn't support them). ``properties`` stays
  ## **optional** (unlike the required selector on ``/get``): RFC 8621 §4.9
  ## defines a default property set for Email/parse, so ``Opt.none`` is a
  ## meaningful "server default" choice. It reuses ``EmailGetProperty`` — the
  ## RFC gives Email/parse the Email/get property set (A3.6).
  ## ``bodyFetchOptions.toJson`` supplies the RFC 8621 §4.9 body-fetch keys,
  ## merged into the args after the standard frame (insertion order
  ## preserved).
  var args = newJObject()
  args["accountId"] = accountId.toJson()
  var arr = newJArray()
  for id in blobIds:
    arr.add(id.toJson())
  args["blobIds"] = arr
  for props in properties:
    var propsArr = newJArray()
    for p in props:
      propsArr.add(%wireName(p))
    args["properties"] = propsArr
  emitBodyFetchOptions(args, bodyFetchOptions)
  let (newBuilder, callId) = b.addInvocation(mnEmailParse, args, MailCapUri)
  let brand = newBuilder.builderId
  (newBuilder, initResponseHandle[EmailParseResponse](callId, brand))

# =============================================================================
# addSearchSnippetGet — SearchSnippet/get (RFC 8621 §5.1)
# =============================================================================

func addSearchSnippetGet*(
    b: sink RequestBuilder,
    accountId: AccountId,
    filter: Filter[EmailFilterCondition],
    firstEmailId: Id,
    restEmailIds: seq[Id] = @[],
): (RequestBuilder, ResponseHandle[SearchSnippetGetResponse]) =
  ## Adds a SearchSnippet/get invocation (RFC 8621 §5.1). ``filter`` is
  ## required (search snippets are meaningless without a query context).
  ## Cons-cell pattern (``firstEmailId`` + ``restEmailIds``) enforces at
  ## least one email ID at compile time (Decision D12).
  var args = newJObject()
  args["accountId"] = accountId.toJson()
  args["filter"] = serializeFilter(filter).toJsonNode()
  var emailIds = newJArray()
  emailIds.add(firstEmailId.toJson())
  for id in restEmailIds:
    emailIds.add(id.toJson())
  args["emailIds"] = emailIds
  let (newBuilder, callId) = b.addInvocation(mnSearchSnippetGet, args, MailCapUri)
  let brand = newBuilder.builderId
  (newBuilder, initResponseHandle[SearchSnippetGetResponse](callId, brand))

# =============================================================================
# addSearchSnippetGetByRef + addEmailQueryWithSnippets
# RFC 8620 §3.7 back-reference chain for RFC 8621 §4.10 + §5.1
# =============================================================================

func addSearchSnippetGetByRef*(
    b: sink RequestBuilder,
    accountId: AccountId,
    filter: Filter[EmailFilterCondition],
    emailIds: Referencable[seq[Id]],
): (RequestBuilder, ResponseHandle[SearchSnippetGetResponse]) =
  ## Sibling of ``addSearchSnippetGet`` for RFC 8620 §3.7 back-reference
  ## chains — ``emailIds`` is a ``Referencable`` (typically built with
  ## ``reference[seq[Id]](handle, ...)``) sourced from a previous
  ## invocation's response rather than supplied as literal IDs. ``filter``
  ## remains mandatory (H6; RFC 8621 §5.1 ¶2); see design §3.4 on why the
  ## cons-cell non-emptiness discipline of the literal-ids overload does
  ## NOT propagate into the back-reference case (H8). The base
  ## ``addSearchSnippetGet`` takes a literal cons-cell and has no
  ## ``Referencable`` path, so this stays a distinct entry point.
  var args = newJObject()
  args["accountId"] = accountId.toJson()
  args["filter"] = serializeFilter(filter).toJsonNode()
  for ids in emailIds.asDirect:
    var arr = newJArray()
    for id in ids:
      arr.add(id.toJson())
    args["emailIds"] = arr
  for rr in emailIds.asReference:
    args["#emailIds"] = rr.toJson()
  let (newBuilder, callId) = b.addInvocation(mnSearchSnippetGet, args, MailCapUri)
  let brand = newBuilder.builderId
  (newBuilder, initResponseHandle[SearchSnippetGetResponse](callId, brand))

type EmailQuerySnippetChain* {.ruleOff: "objects".} = object
  ## Paired handles for the RFC 8621 §4.10 query-with-snippets workflow
  ## (Email/query + SearchSnippet/get via an RFC 8620 §3.7 back-reference
  ## chain). A bespoke record co-located with its builder rather than a
  ## generic ``ChainedHandles`` (B9): the two invocations carry distinct
  ## call-ids, so extraction is two independent ``dr.get`` calls and there is
  ## no parametric shape worth sharing with the dispatch layer — mirrors
  ## ``EmailQueryThreadChain`` (``mail_builders``).
  queryH*: ResponseHandle[QueryResponse[Email]]
  snippetsH*: ResponseHandle[SearchSnippetGetResponse]

type EmailQuerySnippetResults* {.ruleOff: "objects".} = object
  ## Paired extraction target of ``getBoth(EmailQuerySnippetChain)``. The
  ## enclosing type name already conveys "responses", so the fields take plain
  ## domain names. Each is a ``MethodOutcome`` so one method erroring does not
  ## discard the sibling that succeeded (RFC 8620 §3.6.2).
  query*: MethodOutcome[QueryResponse[Email]]
  snippets*: MethodOutcome[SearchSnippetGetResponse]

func getBoth*(
    dr: DispatchedResponse, handles: EmailQuerySnippetChain
): Result[EmailQuerySnippetResults, JmapError] =
  ## Extract both responses from the query-with-snippets chain. Both handles
  ## dispatch through the default ``dr.get`` (distinct call-ids, no method-name
  ## filter), resolving via the handles' stored parser closures.
  let query = ?dr.get(handles.queryH)
  let snippets = ?dr.get(handles.snippetsH)
  ok(EmailQuerySnippetResults(query: query, snippets: snippets))

func addEmailQueryWithSnippets*(
    b: sink RequestBuilder,
    accountId: AccountId,
    filter: Filter[EmailFilterCondition],
    sort: Opt[seq[EmailComparator]] = Opt.none(seq[EmailComparator]),
    queryParams: QueryParams = QueryParams(),
    collapseThreads: bool = false,
): (RequestBuilder, EmailQuerySnippetChain) =
  ## Compound Email/query + SearchSnippet/get (RFC 8621 §4.10 + §5.1).
  ## Emits two invocations with a RFC 8620 §3.7 back-reference from
  ## the snippet request's ``emailIds`` to the query's ``/ids``.
  ## ``filter`` is mandatory — snippets are meaningless without a
  ## query context (H6; RFC 8621 §5.1 ¶2). The filter is duplicated
  ## literally on the wire to both invocations rather than shared via
  ## a second back-reference (H7; simplicity over wire-clever).
  let (b1, queryHandle) =
    addEmailQuery(b, accountId, Opt.some(filter), sort, queryParams, collapseThreads)
  let (b2, snippetHandle) = addSearchSnippetGetByRef(
    b1,
    accountId,
    filter,
    emailIds = reference[seq[Id]](queryHandle, mnEmailQuery, rpIds),
  )
  (b2, EmailQuerySnippetChain(queryH: queryHandle, snippetsH: snippetHandle))

# =============================================================================
# addEmailImport — Email/import (RFC 8621 §4.8)
# =============================================================================

func addEmailImport*(
    b: sink RequestBuilder,
    accountId: AccountId,
    emails: NonEmptyEmailImportMap,
    ifInState: Opt[JmapState] = Opt.none(JmapState),
): (RequestBuilder, ResponseHandle[EmailImportResponse]) =
  ## Adds an Email/import invocation (RFC 8621 §4.8). ``emails`` is non-Opt
  ## — ``initNonEmptyEmailImportMap`` guarantees non-empty; an empty
  ## /import is semantically void (Design §6.2, F13).
  var args = newJObject()
  args["accountId"] = accountId.toJson()
  args["emails"] = emails.toJson()
  for state in ifInState:
    args["ifInState"] = state.toJson()
  let (newBuilder, callId) = b.addInvocation(mnEmailImport, args, MailCapUri)
  let brand = newBuilder.builderId
  (newBuilder, initResponseHandle[EmailImportResponse](callId, brand))
