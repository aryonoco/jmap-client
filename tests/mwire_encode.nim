# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Test support: encoders of the types the library only ever receives. The
## library never sends a ``Session``, its capabilities, an error, a ``/set``
## response, a ``Thread`` or a ``SearchSnippet``, so their encoders live here,
## where tests build wire text for them. Raw text a value holds (``extras``, a raw capability arm) is embedded by parsing it;
## text that does not parse fails the test.

{.push raises: [].}

import std/json

import jmap_client/internal/types
import jmap_client/internal/types/errors
import jmap_client/internal/types/raw_json
import jmap_client/internal/types/capabilities
import jmap_client/internal/types/account_capability_schemas
import jmap_client/internal/types/session
import jmap_client/internal/serialisation/serde_helpers
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/protocol/methods
import jmap_client/internal/mail/email
import jmap_client/internal/mail/serde_email
import jmap_client/internal/mail/snippet
import jmap_client/internal/mail/thread

export raw_json

{.push ruleOff: "hasDoc".}

func embedRaw(r: RawJson): JsonNode =
  ## The tree of a raw value, to place inside an encoded one.
  {.cast(noSideEffect).}:
    try:
      parseJson(r.text)
    except CatchableError as e:
      raiseAssert "raw text a test embeds must parse: " & e.msg

func toRaw*(node: JsonNode): RawJson =
  ## A tree a test built, as the raw text the decoder would have kept.
  let parsed = parseRawJson($node)
  doAssert parsed.isOk, "rendered JSON is valid UTF-8"
  parsed.get()

func addExtras(node: JsonNode, extras: Opt[RawJson], knownKeys: openArray[string]) =
  ## Members of ``extras`` whose keys collide with a standard field are
  ## skipped, so a hand-built error cannot corrupt the wire shape.
  for raw in extras:
    for key, val in embedRaw(raw).pairs:
      if key notin knownKeys:
        node[key] = val

# =============================================================================
# Errors
# =============================================================================

const RequestErrorKnownKeys = ["type", "status", "title", "detail", "limit"]
const MethodErrorKnownKeys = ["type", "description"]

func setErrorKnownKeys(kind: SetErrorKind): seq[string] =
  ## The library decoder's known keys per variant, so the round trip agrees.
  case kind
  of setInvalidProperties, setInvalidEmail:
    @["type", "description", "properties"]
  of setAlreadyExists:
    @["type", "description", "existingId"]
  of setBlobNotFound:
    @["type", "description", "notFound"]
  of setTooManyRecipients:
    @["type", "description", "maxRecipients"]
  of setInvalidRecipients:
    @["type", "description", "invalidRecipients"]
  of setTooLarge:
    @["type", "description", "maxSize"]
  else:
    @["type", "description"]

func toJson*(re: RequestError): JsonNode =
  ## RFC 7807 problem details.
  var node = newJObject()
  node["type"] = %re.rawType
  for v in re.status:
    node["status"] = %v
  for v in re.title:
    node["title"] = %v
  for v in re.detail:
    node["detail"] = %v
  for v in re.limit:
    node["limit"] = %v
  node.addExtras(re.extras, RequestErrorKnownKeys)
  node

func toJson*(me: MethodError): JsonNode =
  ## RFC 8620 §3.6.2.
  var node = newJObject()
  node["type"] = %me.rawType
  for v in me.description:
    node["description"] = %v
  node.addExtras(me.extras, MethodErrorKnownKeys)
  node

func toJson*(se: SetError): JsonNode =
  ## RFC 8620 §5.3 / §5.4, RFC 8621 §4.6 / §7.5. ``setTooLarge`` omits
  ## ``maxSize`` when none.
  var node = newJObject()
  node["type"] = %se.rawType
  for v in se.description:
    node["description"] = %v
  case se.kind
  of setInvalidProperties:
    node["properties"] = %se.properties
  of setAlreadyExists:
    node["existingId"] = %($se.existingId)
  of setBlobNotFound:
    var arr = newJArray()
    for id in se.notFound:
      arr.add(%($id))
    node["notFound"] = arr
  of setInvalidEmail:
    node["properties"] = %se.invalidEmailPropertyNames
  of setTooManyRecipients:
    node["maxRecipients"] = %se.maxRecipientCount.toInt64
  of setInvalidRecipients:
    node["invalidRecipients"] = %se.invalidRecipients
  of setTooLarge:
    for v in se.maxSizeOctets:
      node["maxSize"] = %v.toInt64
  else:
    discard
  node.addExtras(se.extras, setErrorKnownKeys(se.kind))
  node

# =============================================================================
# /set and /copy responses
# =============================================================================

func emitSplitCreateResults[T](
    createResults: WireMap[CreationId, Result[T, SetError]], node: JsonNode
) =
  ## The merged map split back into ``created`` and ``notCreated``; an empty
  ## bucket omits its key.
  mixin toJson
  var created = newJObject()
  var notCreated = newJObject()
  for cid, r in createResults:
    if r.isOk:
      created[$cid] = r.get().toJson()
    else:
      notCreated[$cid] = r.error().toJson()
  if created.len > 0:
    node["created"] = created
  if notCreated.len > 0:
    node["notCreated"] = notCreated

func emitSplitUpdateResults[U](
    updateResults: WireMap[Id, Result[Opt[U], SetError]], node: JsonNode
) =
  ## ``updated`` and ``notUpdated``; ``Opt.none(U)`` is JSON null (RFC 8620
  ## §5.3).
  mixin toJson
  var updated = newJObject()
  var notUpdated = newJObject()
  for id, r in updateResults:
    if r.isOk:
      let inner = r.get()
      updated[$id] =
        if inner.isSome:
          inner.get().toJson()
        else:
          newJNull()
    else:
      notUpdated[$id] = r.error().toJson()
  if updated.len > 0:
    node["updated"] = updated
  if notUpdated.len > 0:
    node["notUpdated"] = notUpdated

func emitSplitDestroyResults(
    destroyResults: WireMap[Id, Result[void, SetError]], node: JsonNode
) =
  ## ``destroyed`` (an array) and ``notDestroyed``.
  var destroyed = newJArray()
  var notDestroyed = newJObject()
  for id, r in destroyResults:
    if r.isOk:
      destroyed.add(id.toJson())
    else:
      notDestroyed[$id] = r.error().toJson()
  if destroyed.len > 0:
    node["destroyed"] = destroyed
  if notDestroyed.len > 0:
    node["notDestroyed"] = notDestroyed

func toJson*[T, U](resp: SetResponse[T, U]): JsonNode =
  ## RFC 8620 §5.3.
  mixin toJson
  var node = newJObject()
  node["accountId"] = resp.accountId.toJson()
  for s in resp.oldState:
    node["oldState"] = s.toJson()
  for s in resp.newState:
    node["newState"] = s.toJson()
  emitSplitCreateResults(resp.createResults, node)
  emitSplitUpdateResults[U](resp.updateResults, node)
  emitSplitDestroyResults(resp.destroyResults, node)
  node

func toJson*[T](resp: CopyResponse[T]): JsonNode =
  ## RFC 8620 §5.4.
  mixin toJson
  var node = newJObject()
  node["fromAccountId"] = resp.fromAccountId.toJson()
  node["accountId"] = resp.accountId.toJson()
  for s in resp.oldState:
    node["oldState"] = s.toJson()
  for s in resp.newState:
    node["newState"] = s.toJson()
  emitSplitCreateResults(resp.createResults, node)
  node

func toJson*(resp: EmailImportResponse): JsonNode =
  ## RFC 8621 §4.8.
  var node = newJObject()
  node["accountId"] = resp.accountId.toJson()
  for s in resp.oldState:
    node["oldState"] = s.toJson()
  for s in resp.newState:
    node["newState"] = s.toJson()
  emitSplitCreateResults(resp.createResults, node)
  node

# =============================================================================
# Session
# =============================================================================

func toJson*(caps: CoreCapabilities): JsonNode =
  ## RFC 8620 §2.
  var node = %*{
    "maxSizeUpload": caps.maxSizeUpload.toInt64,
    "maxConcurrentUpload": caps.maxConcurrentUpload.toInt64,
    "maxSizeRequest": caps.maxSizeRequest.toInt64,
    "maxConcurrentRequests": caps.maxConcurrentRequests.toInt64,
    "maxCallsInRequest": caps.maxCallsInRequest.toInt64,
    "maxObjectsInGet": caps.maxObjectsInGet.toInt64,
    "maxObjectsInSet": caps.maxObjectsInSet.toInt64,
  }
  var algArr = newJArray()
  for alg in caps.collationAlgorithms:
    algArr.add(%($alg))
  node["collationAlgorithms"] = algArr
  node

func toJson*(m: MailAccountCapabilities): JsonNode =
  ## RFC 8621 §1.3.1; an ``Opt.none`` limit is omitted.
  var node = newJObject()
  for v in m.maxMailboxesPerEmail:
    node["maxMailboxesPerEmail"] = %v.toInt64
  for v in m.maxMailboxDepth:
    node["maxMailboxDepth"] = %v.toInt64
  for v in m.maxSizeMailboxName:
    node["maxSizeMailboxName"] = %v.toInt64
  node["maxSizeAttachmentsPerEmail"] = %m.maxSizeAttachmentsPerEmail.toInt64
  var sortArr = newJArray()
  for opt in m.emailQuerySortOptions:
    sortArr.add(%opt)
  node["emailQuerySortOptions"] = sortArr
  node["mayCreateTopLevelMailbox"] = %m.mayCreateTopLevelMailbox
  node

func toJson*(s: SubmissionAccountCapabilities): JsonNode =
  ## RFC 8621 §1.3.2.
  var node = newJObject()
  node["maxDelayedSend"] = %s.maxDelayedSend.toInt64
  var ext = newJObject()
  for k, v in s.submissionExtensions.toWireMap():
    var arr = newJArray()
    for item in v:
      arr.add(%item)
    ext[$k] = arr
  node["submissionExtensions"] = ext
  node

func toJson*(x: UriTemplate): JsonNode =
  ## The lossless source string of a parsed URI template.
  %($x)

func toJson*(cap: ServerCapability): JsonNode =
  ## The capability's data, not its URI key. The three presence-only arms
  ## are the empty object (RFC 8621 §1.3).
  case cap.kind
  of ckCore:
    cap.core.toJson()
  of ckMail, ckSubmission, ckVacationResponse:
    newJObject()
  of ckWebsocket, ckMdn, ckSmimeVerify, ckBlob, ckQuota, ckContacts, ckCalendars,
      ckSieve, ckUnknown:
    let dataOpt = cap.asRawData()
    case dataOpt.isOk
    of true:
      embedRaw(dataOpt.unsafeValue)
    of false:
      newJObject()

func toJson*(entry: AccountCapabilityEntry): JsonNode =
  ## The entry's data, not its URI key.
  case entry.kind
  of ckMail:
    entry.mail.toJson()
  of ckSubmission:
    entry.submission.toJson()
  of ckVacationResponse:
    newJObject()
  of ckCore, ckWebsocket, ckMdn, ckSmimeVerify, ckBlob, ckQuota, ckContacts,
      ckCalendars, ckSieve, ckUnknown:
    let dataOpt = entry.asRawData()
    case dataOpt.isOk
    of true:
      embedRaw(dataOpt.unsafeValue)
    of false:
      newJObject()

func toJson*(acct: Account): JsonNode =
  ## RFC 8620 §2.
  var node = %*{
    "name": $acct.name, "isPersonal": acct.isPersonal(), "isReadOnly": acct.isReadOnly()
  }
  var acctCaps = newJObject()
  for entry in acct.accountCapabilities:
    acctCaps[entry.uri] = entry.toJson()
  node["accountCapabilities"] = acctCaps
  node

func toJson*(s: Session): JsonNode =
  ## RFC 8620 §2.
  var node = %*{
    "username": s.username,
    "apiUrl": $s.apiUrl,
    "downloadUrl": $s.downloadUrl,
    "uploadUrl": $s.uploadUrl,
    "eventSourceUrl": $s.eventSourceUrl,
    "state": $s.state,
  }
  var caps = newJObject()
  for cap in s.capabilities():
    caps[cap.uri] = cap.toJson()
  node["capabilities"] = caps
  var accts = newJObject()
  for id, acct in s.accounts:
    accts[$id] = acct.toJson()
  node["accounts"] = accts
  var primary = newJObject()
  for uri, id in s.primaryAccounts:
    primary[uri] = %($id)
  node["primaryAccounts"] = primary
  node

# =============================================================================
# Mail entities that are never sent
# =============================================================================

func toJson*(t: thread.Thread): JsonNode =
  ## RFC 8621 §3: ``id`` and the ``emailIds`` array.
  var node = newJObject()
  node["id"] = t.id.toJson()
  var arr = newJArray()
  for eid in t.emailIds:
    arr.add(eid.toJson())
  node["emailIds"] = arr
  node

func toJson*(p: PartialThread): JsonNode =
  ## A sparse Thread echo; ``Opt.none`` omits the key entirely.
  var node = newJObject()
  for v in p.id:
    node["id"] = v.toJson()
  for v in p.emailIds:
    node["emailIds"] = v.toJson()
  node

func toJson*(ss: SearchSnippet): JsonNode =
  ## RFC 8621 §5.1: every field always, ``Opt.none`` as ``null``.
  var node = newJObject()
  node["emailId"] = ss.emailId.toJson()
  node["subject"] = ss.subject.optStringToJsonOrNull()
  node["preview"] = ss.preview.optStringToJsonOrNull()
  node

{.pop.}
