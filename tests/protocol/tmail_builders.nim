# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Custom Mailbox and Email builder and response tests (RFC 8621 §2, §4).
## Covers design doc scenarios 63-83: MailboxChangesResponse serde,
## addMailboxChanges, addMailboxQuery, addMailboxQueryChanges, addMailboxSet,
## addEmailGet, addEmailQuery, addEmailQueryChanges, plus adversarial serde
## tests and builder parameter combination tests.

{.push raises: [].}

import std/json
import std/tables

import jmap_client
import jmap_client/internal/protocol/methods
import jmap_client/internal/protocol/dispatch
import jmap_client/internal/protocol/builder
import jmap_client/internal/mail/mailbox
import jmap_client/internal/mail/email
import jmap_client/internal/mail/email_blueprint
import jmap_client/internal/mail/email_update
import jmap_client/internal/mail/email_submission
import jmap_client/internal/mail/mail_builders
import jmap_client/internal/mail/submission_builders
import jmap_client/internal/mail/serde_email
import jmap_client/internal/types/envelope

import ../massertions
import ../mfixtures
import ../mtestblock

# ===========================================================================
# A. MailboxChangesResponse fromJson (scenarios 63-67)
# ===========================================================================

testCase mailboxChangesResponseWithUpdatedProperties:
  ## Scenario 63: updatedProperties present with values.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
    "updatedProperties": ["name", "sortOrder"],
  }
  let res = MailboxChangesResponse.fromWire(node)
  doAssert res.isOk
  let resp = res.get()
  assertSome resp.updatedProperties
  let props = resp.updatedProperties.get()
  assertLen props, 2
  assertEq props[0], "name"
  assertEq props[1], "sortOrder"

testCase mailboxChangesResponseWithoutUpdatedProperties:
  ## Scenario 64: updatedProperties absent → Opt.none.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
  }
  let res = MailboxChangesResponse.fromWire(node)
  doAssert res.isOk
  assertNone res.get().updatedProperties

testCase mailboxChangesResponseWithNullUpdatedProperties:
  ## Scenario 65: updatedProperties: null → Opt.none.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
  }
  node["updatedProperties"] = newJNull()
  let res = MailboxChangesResponse.fromWire(node)
  doAssert res.isOk
  assertNone res.get().updatedProperties

testCase mailboxChangesResponseForwardingAccessors:
  ## Scenario 66: UFCS forwarding accessors return base field values.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": true,
    "created": ["id1"],
    "updated": ["id2"],
    "destroyed": ["id3"],
    "updatedProperties": ["name"],
  }
  let resp = MailboxChangesResponse.fromWire(node).get()
  assertEq $resp.base.accountId, "acct1"
  assertEq $resp.base.oldState, "s1"
  assertEq $resp.base.newState, "s2"
  doAssert resp.base.hasMoreChanges
  assertLen resp.base.created, 1
  assertLen resp.base.updated, 1
  assertLen resp.base.destroyed, 1

testCase mailboxChangesResponseMissingBaseField:
  ## Scenario 67: missing required base field → err.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
  }
  assertErr MailboxChangesResponse.fromWire(node)

# ===========================================================================
# B. Adversarial MailboxChangesResponse serde tests
# ===========================================================================

testCase mailboxChangesResponseUpdatedPropertiesWrongTypeReadsAsNone:
  ## updatedProperties: "name" (string, not array) may be omitted, so a value
  ## of the wrong kind reads as none.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
    "updatedProperties": "name",
  }
  let res = MailboxChangesResponse.fromWire(node)
  doAssert res.isOk
  assertNone res.get().updatedProperties

testCase mailboxChangesResponseUpdatedPropertiesNonStringElement:
  ## updatedProperties: ["name", 123] (non-string element) → err.
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
    "updatedProperties": ["name", 123],
  }
  assertErr MailboxChangesResponse.fromWire(node)

testCase mailboxChangesResponseEmptyUpdatedProperties:
  ## updatedProperties: [] (empty array) → Opt.some(@[]).
  let node = %*{
    "accountId": "acct1",
    "oldState": "s1",
    "newState": "s2",
    "hasMoreChanges": false,
    "created": [],
    "updated": [],
    "destroyed": [],
    "updatedProperties": [],
  }
  let res = MailboxChangesResponse.fromWire(node)
  doAssert res.isOk
  assertSome res.get().updatedProperties
  assertLen res.get().updatedProperties.get(), 0

# ===========================================================================
# C. addMailboxChanges builder tests (scenarios 70-71)
# ===========================================================================

testCase addMailboxChangesInvocationName:
  ## Scenario 70: produces "Mailbox/changes".
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxChanges(makeAccountId("a1"), makeState("s0"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnMailboxChanges

testCase addMailboxChangesCapability:
  ## Scenario 71: adds "urn:ietf:params:jmap:mail" to using.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxChanges(makeAccountId("a1"), makeState("s0"))
  let req = b1.freeze().request
  assertLen req.`using`, 2
  doAssert "urn:ietf:params:jmap:core" in req.`using`
  doAssert "urn:ietf:params:jmap:mail" in req.`using`

# ===========================================================================
# D. addMailboxQuery builder tests (scenarios 72-74)
# ===========================================================================

testCase addMailboxQueryInvocationName:
  ## Scenario 72: produces "Mailbox/query".
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxQuery(makeAccountId("a1"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnMailboxQuery

testCase addMailboxQuerySortAsTree:
  ## Scenario 73: sortAsTree = true → args{"sortAsTree"} == true.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxQuery(makeAccountId("a1"), sortAsTree = true)
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"sortAsTree"}.getBool(false) == true

testCase addMailboxQueryFilterAsTree:
  ## Scenario 74: filterAsTree = true → args{"filterAsTree"} == true.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxQuery(makeAccountId("a1"), filterAsTree = true)
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"filterAsTree"}.getBool(false) == true

testCase addMailboxQueryBothTreeParams:
  ## Both sortAsTree and filterAsTree set independently.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) =
    b0.addMailboxQuery(makeAccountId("a1"), sortAsTree = true, filterAsTree = true)
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"sortAsTree"}.getBool(false) == true
  doAssert args{"filterAsTree"}.getBool(false) == true

# ===========================================================================
# E. addMailboxQueryChanges builder tests (scenarios 75-76)
# ===========================================================================

testCase addMailboxQueryChangesInvocationName:
  ## Scenario 75: produces "Mailbox/queryChanges".
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxQueryChanges(makeAccountId("a1"), makeState("qs0"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnMailboxQueryChanges

testCase addMailboxQueryChangesNoTreeParams:
  ## Scenario 76: no sortAsTree/filterAsTree in args (Decision B12).
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxQueryChanges(makeAccountId("a1"), makeState("qs0"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"sortAsTree"}.isNil
  doAssert args{"filterAsTree"}.isNil

# ===========================================================================
# F. addMailboxSet builder tests (scenarios 77-79)
# ===========================================================================

testCase addMailboxSetInvocationName:
  ## Scenario 77: produces "Mailbox/set".
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxSet(makeAccountId("a1"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnMailboxSet

testCase addMailboxSetOnDestroyRemoveEmails:
  ## Scenario 78: onDestroyRemoveEmails = true in args.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxSet(makeAccountId("a1"), onDestroyRemoveEmails = true)
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"onDestroyRemoveEmails"}.getBool(false) == true

testCase addMailboxSetTypedCreate:
  ## Scenario 79: typed MailboxCreate serialised correctly.
  let mc = parseMailboxCreate("Inbox", role = Opt.some(roleInbox)).get()
  var tbl = initTable[CreationId, MailboxCreate]()
  tbl[makeCreationId("k0")] = mc
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxSet(makeAccountId("a1"), create = Opt.some(tbl))
  let req = b1.freeze().request
  let createObj = req.methodCalls[0].arguments{"create"}
  doAssert createObj.kind == JObject
  let k0 = createObj{"k0"}
  doAssert k0.kind == JObject
  assertEq k0{"name"}.getStr(""), "Inbox"
  assertEq k0{"role"}.getStr(""), "inbox"

testCase addMailboxSetDefaultOnDestroy:
  ## onDestroyRemoveEmails at default (false) → always emitted.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxSet(makeAccountId("a1"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"onDestroyRemoveEmails"}.getBool(true) == false

# ===========================================================================
# G. addEmailGet builder tests (scenarios 75-76)
# ===========================================================================

testCase addEmailGetInvocationName:
  ## Scenario 75: produces "Email/get" with mail capability.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailGet(makeAccountId("a1"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailGet
  doAssert "urn:ietf:params:jmap:mail" in req.`using`

testCase addEmailGetDefaultBodyFetch:
  ## Scenario 75: default EmailBodyFetchOptions produces no body-fetch keys.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailGet(makeAccountId("a1"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"fetchTextBodyValues"}.isNil
  doAssert args{"fetchHTMLBodyValues"}.isNil
  doAssert args{"fetchAllBodyValues"}.isNil
  doAssert args{"bodyProperties"}.isNil
  doAssert args{"maxBodyValueBytes"}.isNil

testCase addEmailGetWithBodyFetchOptions:
  ## Scenario 76: bvsText emits fetchTextBodyValues: true.
  let opts = EmailBodyFetchOptions(
    bodyProperties: Opt.none(NonEmptySeq[EmailBodyProperty]),
    fetchBodyValues: bvsText,
    maxBodyValueBytes: Opt.none(UnsignedInt),
  )
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailGet(makeAccountId("a1"), bodyFetchOptions = opts)
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"fetchTextBodyValues"}.getBool(false) == true
  doAssert args{"fetchHTMLBodyValues"}.isNil
  doAssert args{"fetchAllBodyValues"}.isNil

# ===========================================================================
# H. addEmailQuery builder tests (scenarios 78-81)
# ===========================================================================

testCase addEmailQueryInvocationName:
  ## Scenario 78: produces "Email/query" with mail capability.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQuery(makeAccountId("a1"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailQuery
  doAssert "urn:ietf:params:jmap:mail" in req.`using`

testCase addEmailQueryCollapseThreadsTrue:
  ## Scenario 79: collapseThreads = true in args.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQuery(makeAccountId("a1"), collapseThreads = true)
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"collapseThreads"}.getBool(false) == true

testCase addEmailQueryCollapseThreadsDefault:
  ## Scenario 80: default collapseThreads = false always emitted.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQuery(makeAccountId("a1"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"collapseThreads"}.getBool(true) == false

testCase addEmailQueryWithSort:
  ## Scenario 81: EmailComparator sort serialised correctly.
  let comp = plainComparator(pspReceivedAt, direction = sdDescending)
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQuery(makeAccountId("a1"), sort = Opt.some(@[comp]))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  let sortArr = args{"sort"}
  doAssert not sortArr.isNil
  doAssert sortArr.kind == JArray
  assertLen sortArr.getElems(@[]), 1
  let sortObj = sortArr[0]
  assertEq sortObj{"property"}.getStr(""), "receivedAt"
  doAssert sortObj{"isAscending"}.getBool(true) == false

testCase addEmailQueryNoSort:
  ## sort: Opt.none → no sort key in args.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQuery(makeAccountId("a1"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"sort"}.isNil

# ===========================================================================
# I. addEmailQueryChanges builder tests (scenarios 82-83)
# ===========================================================================

testCase addEmailQueryChangesInvocationName:
  ## Scenario 82: produces "Email/queryChanges" with mail capability.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQueryChanges(makeAccountId("a1"), makeState("qs0"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailQueryChanges
  doAssert "urn:ietf:params:jmap:mail" in req.`using`

testCase addEmailQueryChangesCollapseAndSort:
  ## Scenario 83: both collapseThreads and sort in args.
  let comp = plainComparator(pspSize)
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQueryChanges(
    makeAccountId("a1"),
    makeState("qs0"),
    sort = Opt.some(@[comp]),
    collapseThreads = true,
  )
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  doAssert args{"collapseThreads"}.getBool(false) == true
  let sortArr = args{"sort"}
  doAssert not sortArr.isNil
  assertLen sortArr.getElems(@[]), 1
  assertEq sortArr[0]{"property"}.getStr(""), "size"

testCase addEmailQueryChangesSinceState:
  ## sinceQueryState appears in args.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailQueryChanges(makeAccountId("a1"), makeState("qs0"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  assertEq args{"sinceQueryState"}.getStr(""), "qs0"

# ===========================================================================
# J. addEmailSet builder (Design §4.1)
# ===========================================================================

testCase addEmailSetFullInvocation:
  ## J.1: all four of ``create``, ``update``, ``destroy``, ``ifInState``
  ## populated — every operation key lands under the correct name, and
  ## the returned handle is phantom-typed to ``EmailSetResponse``.
  var createTbl = initTable[CreationId, EmailBlueprint]()
  createTbl[makeCreationId("k1")] = makeEmailBlueprint()
  let updateWrapped = parseNonEmptyEmailUpdates(
      @[(makeId("e1"), initEmailUpdateSet(@[markRead()]).get())]
    )
    .get()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSet(
    makeAccountId("a1"),
    ifInState = Opt.some(makeState("s0")),
    create = Opt.some(createTbl),
    update = Opt.some(updateWrapped),
    destroy = Opt.some(direct(@[makeId("e9")])),
  )
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSet
  assertLen req.`using`, 2
  doAssert "urn:ietf:params:jmap:core" in req.`using`
  doAssert "urn:ietf:params:jmap:mail" in req.`using`
  let args = req.methodCalls[0].arguments
  doAssert args{"create"}.kind == JObject
  doAssert args{"update"}.kind == JObject
  doAssert args{"destroy"}.kind == JArray
  assertEq args{"ifInState"}.getStr(""), "s0"

testCase addEmailSetMinimalAccountIdOnly:
  ## J.2: none of ``create`` / ``update`` / ``destroy`` / ``ifInState``
  ## populated → none of those keys appear on the wire (``isNil`` on
  ## safe access). ``accountId`` is the only invariant. Pins F1 §4.1.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSet(makeAccountId("a1"))
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  assertEq args{"accountId"}.getStr(""), "a1"
  doAssert args{"create"}.isNil
  doAssert args{"update"}.isNil
  doAssert args{"destroy"}.isNil
  doAssert args{"ifInState"}.isNil

testCase addEmailSetIfInStateEmitted:
  ## J.3: ``ifInState: Opt.some`` → key present with exact state string.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) =
    b0.addEmailSet(makeAccountId("a1"), ifInState = Opt.some(makeState("s0")))
  let req = b1.freeze().request
  assertEq req.methodCalls[0].arguments{"ifInState"}.getStr(""), "s0"

testCase addEmailSetIfInStateOmittedWhenNone:
  ## J.4: ``ifInState: Opt.none`` (default) → omit the key entirely,
  ## never emit JSON ``null``. Negative counterpart to J.3.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSet(makeAccountId("a1"))
  let req = b1.freeze().request
  doAssert req.methodCalls[0].arguments{"ifInState"}.isNil

testCase addEmailSetTypedUpdate:
  ## J.5: typed ``EmailUpdateSet`` with ``markRead()`` flattens to the
  ## RFC 8620 §5.3 wire patch ``{"keywords/$seen": true}`` via
  ## ``toJson(EmailUpdateSet)`` at the builder boundary. End-to-end pin
  ## that the typed update algebra reaches the wire through the builder
  ## (Design §4.1, Part F2).
  let updateSet = initEmailUpdateSet(@[markRead()]).get()
  let updateWrapped = parseNonEmptyEmailUpdates(@[(makeId("e1"), updateSet)]).get()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSet(makeAccountId("a1"), update = Opt.some(updateWrapped))
  let req = b1.freeze().request
  let patch = req.methodCalls[0].arguments{"update"}{"e1"}
  doAssert patch.kind == JObject
  doAssert patch{"keywords/$seen"}.getBool(false) == true

# ===========================================================================
# K. addEmailCopy simple overload (Design §5.3)
# ===========================================================================

testCase addEmailCopyPhantomType:
  ## K.1: ``addEmailCopy`` (simple overload) returns a handle typed to
  ## ``EmailCopyResponse`` and never emits ``onSuccessDestroyOriginal``
  ## (that key belongs to the compound ``addEmailCopyAndDestroy``).
  var createTbl = initTable[CreationId, EmailCopyItem]()
  createTbl[makeCreationId("k1")] = makeEmailCopyItem()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, handle) =
    b0.addEmailCopy(makeAccountId("src"), makeAccountId("dst"), createTbl)
  let req = b1.freeze().request
  assertEq req.methodCalls[0].name, mnEmailCopy
  doAssert req.methodCalls[0].arguments{"onSuccessDestroyOriginal"}.isNil
  # Phantom-type pin: binding to a mismatched ``ResponseHandle`` parameter
  # must not compile. Scoped narrowly to a single assignment so unrelated
  # compile errors can't be laundered through this gate.
  assertNotCompiles:
    let badHandle: ResponseHandle[EmailSetResponse] = handle

testCase addEmailCopyIfInStateEmittedWithCopySemantics:
  ## K.2: ``ifInState`` (destination state) emitted with exact value;
  ## the simple overload has no ``destroyFromIfInState`` parameter, so
  ## that key is never present on the wire.
  var createTbl = initTable[CreationId, EmailCopyItem]()
  createTbl[makeCreationId("k1")] = makeEmailCopyItem()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailCopy(
    makeAccountId("src"),
    makeAccountId("dst"),
    createTbl,
    ifInState = Opt.some(makeState("dst0")),
  )
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  assertEq args{"ifInState"}.getStr(""), "dst0"
  doAssert args{"destroyFromIfInState"}.isNil

# ===========================================================================
# L. addEmailCopyAndDestroy compound overload (Design §5.3, §5.4)
# ===========================================================================

testCase addEmailCopyAndDestroyEmitsTrue:
  ## L.1: compound overload emits ``onSuccessDestroyOriginal: true`` and
  ## returns an ``EmailCopyHandles`` where the implicit handle carries
  ## ``methodName == mnEmailSet`` and primary/implicit share a single
  ## ``MethodCallId`` per RFC 8620 §5.4 (mandatory pins from F2 §8.12).
  var createTbl = initTable[CreationId, EmailCopyItem]()
  createTbl[makeCreationId("k1")] = makeEmailCopyItem()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, handles) =
    b0.addEmailCopyAndDestroy(makeAccountId("src"), makeAccountId("dst"), createTbl)
  let req = b1.freeze().request
  doAssert req.methodCalls[0].arguments{"onSuccessDestroyOriginal"}.getBool(false) ==
    true
  # addEmailCopyAndDestroy always requests the implicit destroy (RFC 8620
  # §5.4), so the implicit handle is unconditionally present.
  let implicitHandle = handles.implicit.valueOr:
    doAssert false, "addEmailCopyAndDestroy must request the implicit Email/set"
    return
  assertEq implicitHandle.methodName, mnEmailSet
  assertEq implicitHandle.callId, handles.primary.callId()

testCase addEmailCopyAndDestroyDestroyFromIfInStateSome:
  ## L.2: ``destroyFromIfInState: Opt.some`` → key emitted with value.
  var createTbl = initTable[CreationId, EmailCopyItem]()
  createTbl[makeCreationId("k1")] = makeEmailCopyItem()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailCopyAndDestroy(
    makeAccountId("src"),
    makeAccountId("dst"),
    createTbl,
    destroyFromIfInState = Opt.some(makeState("src0")),
  )
  let req = b1.freeze().request
  assertEq req.methodCalls[0].arguments{"destroyFromIfInState"}.getStr(""), "src0"

testCase addEmailCopyAndDestroyDestroyFromIfInStateNone:
  ## L.3: ``destroyFromIfInState: Opt.none`` (default) → omit the key,
  ## never emit JSON ``null``.
  var createTbl = initTable[CreationId, EmailCopyItem]()
  createTbl[makeCreationId("k1")] = makeEmailCopyItem()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) =
    b0.addEmailCopyAndDestroy(makeAccountId("src"), makeAccountId("dst"), createTbl)
  let req = b1.freeze().request
  doAssert req.methodCalls[0].arguments{"destroyFromIfInState"}.isNil

testCase addEmailCopyAndDestroyAllStateParamsSome:
  ## L.4: all three state parameters (``ifFromInState``, ``ifInState``,
  ## ``destroyFromIfInState``) populated with distinct values → each
  ## appears under its own key; no aliasing, no silent drop.
  var createTbl = initTable[CreationId, EmailCopyItem]()
  createTbl[makeCreationId("k1")] = makeEmailCopyItem()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailCopyAndDestroy(
    makeAccountId("src"),
    makeAccountId("dst"),
    createTbl,
    ifFromInState = Opt.some(makeState("ff0")),
    ifInState = Opt.some(makeState("fi0")),
    destroyFromIfInState = Opt.some(makeState("df0")),
  )
  let req = b1.freeze().request
  let args = req.methodCalls[0].arguments
  assertEq args{"ifFromInState"}.getStr(""), "ff0"
  assertEq args{"ifInState"}.getStr(""), "fi0"
  assertEq args{"destroyFromIfInState"}.getStr(""), "df0"

# ===========================================================================
# M. getBoth dispatch (Design §5.4)
# ===========================================================================

testCase getBothCopyAndDestroyHappyPath:
  ## M.1: well-formed copy + well-formed destroy invocations at the
  ## shared call-id decode via ``makeDispatchedResponse(resp).getBoth(handles)`` to the paired
  ## ``EmailCopyResults``. Mirrors the ``tconvenience.nim:134`` precedent.
  let cid = makeMcid("c0")
  let handles = makeEmailCopyHandles(cid)
  let copyResp = makeEmailCopyResponse(
    fromAccountId = makeAccountId("src"),
    accountId = makeAccountId("dst"),
    newState = Opt.some(makeState("ns1")),
  )
  let setResp = makeEmailSetResponse(
    accountId = makeAccountId("dst"), newState = Opt.some(makeState("ns2"))
  )
  let resp = responseFrom(
    @[
      initInvocation(mnEmailCopy, copyResp.toJson(), cid),
      initInvocation(mnEmailSet, setResp.toJson(), cid),
    ],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  assertOk results
  let r = results.get()
  doAssert r.primary.kind == mokValue
  let implicitOutcome = r.implicit.valueOr:
    doAssert false, "compound implicit must be present when the primary succeeds"
    return
  doAssert implicitOutcome.kind == mokValue
  assertEq r.primary.value.accountId, makeAccountId("dst")
  assertEq implicitOutcome.value.accountId, makeAccountId("dst")

testCase getBothCopyMethodErrorRidesData:
  ## M.2: a copy-side ``MethodError`` is DATA now — it rides the primary
  ## ``MethodOutcome.mokMethodError`` (the typed variant survives round-trip
  ## for every ``MethodErrorKind`` applicable to Email/copy per RFC 8621 §4.7)
  ## rather than short-circuiting ``getBoth`` onto the rail. Because the
  ## primary method-errored, RFC 8620 §5.4 emits no implicit call, so
  ## ``getBoth`` leaves the implicit ``none``.
  const applicable = {
    metStateMismatch, metFromAccountNotFound, metFromAccountNotSupportedByMethod,
    metServerFail, metForbidden, metAccountNotFound, metAccountReadOnly,
  }
  for variant in MethodErrorKind:
    if variant notin applicable:
      continue
    let cid = makeMcid("c0")
    let handles = makeEmailCopyHandles(cid)
    let errInv = makeErrorInvocation(cid, $variant)
    let setInv = initInvocation(mnEmailSet, makeEmailSetResponse().toJson(), cid)
    let resp = responseFrom(
      @[errInv, setInv], Opt.none(WireMap[CreationId, Id]), makeState("rs1")
    )
    let results = makeDispatchedResponse(resp).getBoth(handles)
    assertOk results
    let r = results.get()
    doAssert r.primary.kind == mokMethodError, "variant " & $variant & " must be data"
    assertEq r.primary.error.kind, variant
    doAssert r.implicit.isNone

testCase getBothDestroyMissingRidesProtocolRail:
  ## M.3: well-formed copy + NO Email/set invocation at the shared cid. The
  ## implicit ``NameBoundHandle`` finds no matching invocation, which is a
  ## dispatch fault — ``jeProtocol`` / ``pfMissingCall`` localised to the cid
  ## — and rides the rail (the only thing that does, now).
  let cid = makeMcid("c0")
  let handles = makeEmailCopyHandles(cid)
  let copyResp = makeEmailCopyResponse()
  let resp = responseFrom(
    @[initInvocation(mnEmailCopy, copyResp.toJson(), cid)],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  doAssert results.isErr
  doAssert results.error.kind == jeProtocol
  doAssert results.error.protocol.kind == pfMissingCall
  doAssert results.error.protocol.callId == cid

testCase getBothDestroyErrorTagRidesProtocolRail:
  ## M.4: well-formed copy + an "error" invocation at the shared cid (wire
  ## name ``"error"``, not ``"Email/set"``). The implicit ``NameBoundHandle``
  ## filters on the method name, so the "error" tag does not match Email/set;
  ## the implicit slot is therefore a missing call — ``jeProtocol`` /
  ## ``pfMissingCall`` on the rail. A destroy failure is invisible at the
  ## destroy slot because the server's error wire tag is always ``"error"``.
  let cid = makeMcid("c0")
  let handles = makeEmailCopyHandles(cid)
  let copyResp = makeEmailCopyResponse()
  let errInv = makeErrorInvocation(cid, "serverFail")
  let resp = responseFrom(
    @[initInvocation(mnEmailCopy, copyResp.toJson(), cid), errInv],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  doAssert results.isErr
  doAssert results.error.kind == jeProtocol
  doAssert results.error.protocol.kind == pfMissingCall
  doAssert results.error.protocol.callId == cid

# ===========================================================================
# N. addMailboxSet typed-update migration (Design §3.3)
# ===========================================================================

testCase addMailboxSetTypedUpdate:
  ## N.1: typed ``MailboxUpdateSet`` with a single ``setName("Renamed")``
  ## flattens to ``{"name": "Renamed"}`` via ``toJson(MailboxUpdateSet)``
  ## at the builder boundary. Pins the migrated ``addMailboxSet`` signature
  ## routing through the typed algebra (Design §3.3).
  let updateSet = initMailboxUpdateSet(@[mailbox.setName("Renamed")]).get()
  let updateWrapped = parseNonEmptyMailboxUpdates(@[(makeId("mb1"), updateSet)]).get()
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addMailboxSet(makeAccountId("a1"), update = Opt.some(updateWrapped))
  let req = b1.freeze().request
  let patch = req.methodCalls[0].arguments{"update"}{"mb1"}
  doAssert patch.kind == JObject
  assertEq patch{"name"}.getStr(""), "Renamed"

testCase addMailboxSetEmptyUpdateSetRejectedAtConstruction:
  ## N.2: ``initMailboxUpdateSet(@[])`` returns ``Err`` — the builder is
  ## never reached. Pins the construction-level empty rejection at the
  ## protocol layer; the wire boundary cannot be crossed with an empty
  ## update-set (F22 invariant).
  let res = initMailboxUpdateSet(newSeq[MailboxUpdate]())
  assertErr res

# ===========================================================================
# O. addEmailSubmissionSet compound wire anchor (RFC 8621 §7.5 ¶3)
# ===========================================================================

testCase addEmailSubmissionSetWireAnchor:
  ## Pins the wire shape of the compound EmailSubmission/set + implicit
  ## Email/set (RFC 8621 §7.5 ¶3). ``onSuccessUpdateEmail`` serialises
  ## into a JObject keyed by ``idOrCreationRefWireKey``, with each entry
  ## carrying the flat ``EmailUpdateSet.toJson()`` patch; the
  ## ``onSuccessDestroyEmail`` extension is a JArray of wire-key strings.
  let identityId = makeId("idt1")
  let emailId = makeId("m-abc")
  let bp = parseEmailSubmissionBlueprint(identityId, directRef(emailId)).get()
  let updKey = directRef(emailId)
  let us = initEmailUpdateSet(@[markRead()]).get()
  let onUpd = parseNonEmptyOnSuccessUpdateEmail(@[(updKey, us)]).get()
  let onDst = parseNonEmptyOnSuccessDestroyEmail(@[directRef(emailId)]).get()
  var createTbl = initTable[CreationId, EmailSubmissionBlueprint]()
  createTbl[makeCreationId("s1")] = bp
  let b0 = initRequestBuilder(makeBuilderId())
  let spec = parseEmailSubmissionSet(
      create = Opt.some(createTbl),
      onSuccessUpdateEmail = Opt.some(onUpd),
      onSuccessDestroyEmail = Opt.some(onDst),
    )
    .get()
  let (b1, _) = b0.addEmailSubmissionSet(makeAccountId("a1"), spec)
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSubmissionSet
  let args = req.methodCalls[0].arguments
  let updObj = args{"onSuccessUpdateEmail"}
  doAssert updObj != nil and updObj.kind == JObject
  assertLen updObj, 1
  assertEq updObj{"m-abc"}{"keywords/$seen"}, newJBool(true)
  let destroyArr = args{"onSuccessDestroyEmail"}
  doAssert destroyArr != nil and destroyArr.kind == JArray
  assertLen destroyArr, 1
  assertEq destroyArr[0].getStr(""), "m-abc"

# ===========================================================================
# O.2-O.7. getBoth(EmailSubmissionHandles) dispatch scenarios (G2 §8.6)
# ===========================================================================

testCase getBothBothSucceed:
  ## O.2 — G2 §8.6 row 1: well-formed ``EmailSubmission/set`` + well-formed
  ## ``Email/set`` at the shared call-id round-trip through ``getBoth`` to
  ## the paired ``EmailSubmissionResults``. The submission-side wire JSON
  ## is hand-built because ``EmailSubmissionCreatedItem`` is ``fromJson``-
  ## only (RFC 8621 §7.5 ¶2 server-authoritative read-only payload); the
  ## ``Email/set`` side reuses ``makeEmailSetResponse().toJson()``.
  let cid = makeMcid("c0")
  let handles = makeEmailSubmissionHandles(cid, cid)
  let subJson = %*{
    "accountId": "a1",
    "newState": "sub1",
    "created":
      {"s1": {"id": "es1", "threadId": "thr1", "sendAt": "2026-01-15T09:00:00Z"}},
  }
  let setResp = makeEmailSetResponse(
    accountId = makeAccountId("a1"), newState = Opt.some(makeState("em1"))
  )
  let resp = responseFrom(
    @[
      initInvocation(mnEmailSubmissionSet, subJson, cid),
      initInvocation(mnEmailSet, setResp.toJson(), cid),
    ],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  assertOk results
  let r = results.get()
  doAssert r.primary.kind == mokValue
  let implicitOutcome = r.implicit.valueOr:
    doAssert false, "compound implicit must be present when the primary succeeds"
    return
  doAssert implicitOutcome.kind == mokValue
  assertLen r.primary.value.createResults, 1
  doAssert r.primary.value.createResults[makeCreationId("s1")].isOk
  assertSomeEq implicitOutcome.value.newState, makeState("em1")

testCase getBothInnerErrorTagRidesProtocolRail:
  ## O.3 — G2 §8.6 row 2: well-formed submission + an ``"error"``-tagged
  ## invocation at the shared call-id. The ``NameBoundHandle.methodName``
  ## filter on ``handles.implicit`` rejects the error invocation (wire tag
  ## ``"error"`` != ``"Email/set"``), so the inner slot is a missing call —
  ## ``jeProtocol`` / ``pfMissingCall`` on the rail (the only thing that
  ## rails now). An arbitrary inner method error never leaks a valid-looking
  ## inner payload to the caller.
  let cid = makeMcid("c0")
  let handles = makeEmailSubmissionHandles(cid, cid)
  let subJson = %*{"accountId": "a1", "newState": "sub1"}
  let errInv = makeErrorInvocation(cid, "accountNotFound")
  let resp = responseFrom(
    @[initInvocation(mnEmailSubmissionSet, subJson, cid), errInv],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  doAssert results.isErr
  doAssert results.error.kind == jeProtocol
  doAssert results.error.protocol.kind == pfMissingCall
  doAssert results.error.protocol.callId == cid

testCase getBothInnerAbsentRidesProtocolRail:
  ## O.4 — G2 §8.6 row 3: well-formed submission, NO ``Email/set``
  ## invocation in ``methodResponses`` at all → the implicit handle finds
  ## no matching invocation, a dispatch fault: ``jeProtocol`` /
  ## ``pfMissingCall`` localised to the call id.
  let cid = makeMcid("c0")
  let handles = makeEmailSubmissionHandles(cid, cid)
  let subJson = %*{"accountId": "a1", "newState": "sub1"}
  let resp = responseFrom(
    @[initInvocation(mnEmailSubmissionSet, subJson, cid)],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  doAssert results.isErr
  doAssert results.error.kind == jeProtocol
  doAssert results.error.protocol.kind == pfMissingCall
  doAssert results.error.protocol.callId == cid

testCase getBothInnerMcIdMismatch:
  ## O.5 — G2 §8.6 row 4: outer submission at ``c0`` well-formed + a
  ## well-formed ``Email/set`` at ``c1`` (the wrong call-id). The
  ## ``NameBoundHandle.callId`` filter rejects the ``c1`` invocation
  ## because it doesn't match ``handles.implicit.callId == c0``, so the inner
  ## slot is a missing call — the identical ``jeProtocol`` / ``pfMissingCall``
  ## (localised to ``c0``) shape as O.3 and O.4. Pins that client-side
  ## dispatch never conflates a sibling-id invocation with the expected
  ## inner: a routing glitch cannot leak a valid-looking inner payload to the
  ## caller.
  let outerCid = makeMcid("c0")
  let innerCid = makeMcid("c1")
  let handles = makeEmailSubmissionHandles(outerCid, outerCid)
  let subJson = %*{"accountId": "a1", "newState": "sub1"}
  let setResp = makeEmailSetResponse(
    accountId = makeAccountId("a1"), newState = Opt.some(makeState("em1"))
  )
  let resp = responseFrom(
    @[
      initInvocation(mnEmailSubmissionSet, subJson, outerCid),
      initInvocation(mnEmailSet, setResp.toJson(), innerCid),
    ],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  doAssert results.isErr
  doAssert results.error.kind == jeProtocol
  doAssert results.error.protocol.kind == pfMissingCall
  doAssert results.error.protocol.callId == outerCid

testCase getBothOuterNotCreatedSole:
  ## O.6 — G2 §8.6 row 5: outer submission with one ``notCreated``
  ## ``SetError`` + an empty ``Email/set`` response at the shared
  ## call-id → ``getBoth`` returns ``Ok`` with ``submission.createResults``
  ## carrying an ``Err`` entry and ``emailSet.createResults`` empty.
  ##
  ## Design-doc divergence note. G2 §8.6 row 5 describes the server-
  ## omits-inner path ("no invocation per RFC §7.5 when no creation
  ## succeeded and no update/destroy targets existed") and says
  ## ``getBoth`` returns ``Ok`` with an empty implicit. The shipped
  ## generic ``getBoth[A, B]`` chains ``?`` on the requested implicit
  ## handle and cannot synthesise an empty
  ## inner when the invocation is absent — absence surfaces as
  ## ``serverFail`` (see O.4). To satisfy both the design-doc's ``Ok``
  ## outcome and the shipped dispatch semantics, this block constructs
  ## a server response that emits an empty inner ``Email/set``
  ## invocation (server-compliant under RFC 8621 §7.5 ¶3's "if any
  ## implicit actions attempted" wording). The absent-inner adversarial
  ## shape is pinned by O.4 here and by Step 20's
  ## ``tadversarial_mail_g.nim``. See G2 §8.13 for the living coverage
  ## matrix.
  let cid = makeMcid("c0")
  let handles = makeEmailSubmissionHandles(cid, cid)
  let subJson = %*{
    "accountId": "a1",
    "newState": "sub1",
    "notCreated": {"s1": {"type": "invalidProperties"}},
  }
  let setResp = makeEmailSetResponse(
    accountId = makeAccountId("a1"), newState = Opt.some(makeState("em1"))
  )
  let resp = responseFrom(
    @[
      initInvocation(mnEmailSubmissionSet, subJson, cid),
      initInvocation(mnEmailSet, setResp.toJson(), cid),
    ],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  assertOk results
  let r = results.get()
  doAssert r.primary.kind == mokValue
  let implicitOutcome = r.implicit.valueOr:
    doAssert false, "compound implicit must be present when the primary succeeds"
    return
  doAssert implicitOutcome.kind == mokValue
  assertLen r.primary.value.createResults, 1
  doAssert r.primary.value.createResults[makeCreationId("s1")].isErr
  assertLen implicitOutcome.value.createResults, 0

testCase getBothOuterMethodErrorRidesData:
  ## O.7 — G2 §8.6 row 6: the outer ``EmailSubmission/set`` invocation is an
  ## ``"error"``-tagged invocation with ``"stateMismatch"`` at the shared
  ## call-id (the ``ifInState`` check failed). A method error is DATA now: the
  ## primary ``ResponseHandle`` matches the error invocation at the cid and
  ## yields ``mokMethodError(metStateMismatch)`` on the ok branch. Because the
  ## primary method-errored, RFC 8620 §5.4 emits no implicit call, so
  ## ``getBoth`` leaves the implicit ``none``.
  let cid = makeMcid("c0")
  let handles = makeEmailSubmissionHandles(cid, cid)
  let errInv = makeErrorInvocation(cid, "stateMismatch")
  let setInv = initInvocation(mnEmailSet, makeEmailSetResponse().toJson(), cid)
  let resp =
    responseFrom(@[errInv, setInv], Opt.none(WireMap[CreationId, Id]), makeState("rs1"))
  let results = makeDispatchedResponse(resp).getBoth(handles)
  assertOk results
  let r = results.get()
  doAssert r.primary.kind == mokMethodError
  assertEq r.primary.error.kind, metStateMismatch
  doAssert r.implicit.isNone

testCase getBothSimpleSetNoImplicitRequested:
  ## O.8: a SIMPLE submission (no onSuccess*) requested no implicit, so the
  ## handle's implicit is ``Opt.none``. A successful ``EmailSubmission/set``
  ## with NO ``Email/set`` invocation round-trips through ``getBoth`` to ``Ok``
  ## with a ``mokValue`` primary and ``r.implicit.isNone`` — no §5.4 fault,
  ## because none was expected (RFC 8620 §5.4). This is the case-3 leg that
  ## makes ``getBoth`` total: contrast O.4, where an implicit WAS requested
  ## (``implicitRequested = true``) and its absence rails ``pfMissingCall``.
  let cid = makeMcid("c0")
  let handles = makeEmailSubmissionHandles(cid, cid, implicitRequested = false)
  doAssert handles.implicit.isNone
  let subJson = %*{"accountId": "a1", "newState": "sub1"}
  let resp = responseFrom(
    @[initInvocation(mnEmailSubmissionSet, subJson, cid)],
    Opt.none(WireMap[CreationId, Id]),
    makeState("rs1"),
  )
  let results = makeDispatchedResponse(resp).getBoth(handles)
  assertOk results
  let r = results.get()
  doAssert r.primary.kind == mokValue
  doAssert r.implicit.isNone

# ===========================================================================
# P. addEmailSubmissionGet wire shape (RFC 8621 §7.1)
# ===========================================================================

testCase addEmailSubmissionGetInvocation:
  ## P: addEmailSubmissionGet thin-wraps the generic ``addGet[
  ## AnyEmailSubmission]`` and produces a full-record ``EmailSubmission/get``
  ## invocation (RFC 8621 §7.1) with accountId and ids projected into
  ## arguments — no ``properties`` (full record).
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSubmissionGet(
    makeAccountId("a1"), ids = Opt.some(direct(@[makeId("s1")]))
  )
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSubmissionGet
  let args = req.methodCalls[0].arguments
  assertEq args{"accountId"}.getStr(""), "a1"
  doAssert args{"ids"}.kind == JArray
  doAssert args{"properties"}.isNil

testCase addPartialEmailSubmissionGetInvocation:
  ## P: addPartialEmailSubmissionGet emits a typed ``properties`` projection
  ## of wire names and returns ``PartialEmailSubmission`` (A3.6).
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addPartialEmailSubmissionGet(
    makeAccountId("a1"),
    ids = Opt.some(direct(@[makeId("s1")])),
    properties = parseNonEmptySeq(@[esgpUndoStatus, esgpSendAt]).get(),
  )
  let req = b1.freeze().request
  assertEq req.methodCalls[0].name, mnEmailSubmissionGet
  let args = req.methodCalls[0].arguments
  doAssert args{"ids"}.kind == JArray
  assertLen args{"properties"}, 2
  assertEq args{"properties"}.getElems(@[])[0].getStr(""), "undoStatus"
  assertEq args{"properties"}.getElems(@[])[1].getStr(""), "sendAt"

# ===========================================================================
# Q. addEmailSubmissionChanges wire shape (RFC 8621 §7.2)
# ===========================================================================

testCase addEmailSubmissionChangesInvocation:
  ## Q: addEmailSubmissionChanges produces ``EmailSubmission/changes``
  ## (RFC 8621 §7.2) with ``sinceState`` and ``maxChanges`` projected
  ## into arguments.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSubmissionChanges(
    makeAccountId("a1"), makeState("s0"), maxChanges = Opt.some(makeMaxChanges(100))
  )
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSubmissionChanges
  let args = req.methodCalls[0].arguments
  assertEq args{"sinceState"}.getStr(""), "s0"
  assertEq args{"maxChanges"}.getInt(), 100

# ===========================================================================
# R. addEmailSubmissionQuery wire shape (RFC 8621 §7.3)
# ===========================================================================

testCase addEmailSubmissionQueryInvocation:
  ## R: minimal addEmailSubmissionQuery (no filter, no sort) produces
  ## ``EmailSubmission/query`` (RFC 8621 §7.3). Pins that when ``filter``
  ## and ``sort`` default to ``Opt.none``, the G1 serde contract omits
  ## both keys from arguments entirely (sparse emission).
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSubmissionQuery(makeAccountId("a1"))
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSubmissionQuery
  let args = req.methodCalls[0].arguments
  assertEq args{"accountId"}.getStr(""), "a1"
  doAssert args{"filter"}.isNil
  doAssert args{"sort"}.isNil

# ===========================================================================
# S. addEmailSubmissionQueryChanges wire shape (RFC 8621 §7.4)
# ===========================================================================

testCase addEmailSubmissionQueryChangesInvocation:
  ## S: addEmailSubmissionQueryChanges produces
  ## ``EmailSubmission/queryChanges`` (RFC 8621 §7.4) with
  ## ``sinceQueryState`` and ``calculateTotal`` projected into arguments.
  let b0 = initRequestBuilder(makeBuilderId())
  let (b1, _) = b0.addEmailSubmissionQueryChanges(
    makeAccountId("a1"), makeState("q0"), calculateTotal = true
  )
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSubmissionQueryChanges
  let args = req.methodCalls[0].arguments
  assertEq args{"sinceQueryState"}.getStr(""), "q0"
  assertEq args{"calculateTotal"}.getBool(false), true

# ===========================================================================
# T. addEmailSubmissionSet simple-overload wire shape (RFC 8621 §7.5)
# ===========================================================================

testCase addEmailSubmissionSetSimpleInvocation:
  ## T: addEmailSubmissionSet (simple overload) with only ``ifInState``
  ## set produces ``EmailSubmission/set`` (RFC 8621 §7.5) with just
  ## that key plus ``accountId``. Pins that the simple overload's
  ## argument key set is a strict subset of the compound overload's
  ## (compare O.1 ``addEmailSubmissionSetWireAnchor``): the
  ## ``onSuccessUpdateEmail`` / ``onSuccessDestroyEmail`` keys the
  ## compound builder emits MUST NOT appear in the simple overload's
  ## output, and ``create`` / ``update`` / ``destroy`` are omitted
  ## when their ``Opt`` parameters default to ``none``.
  let b0 = initRequestBuilder(makeBuilderId())
  let spec = parseEmailSubmissionSet(ifInState = Opt.some(makeState("s0"))).get()
  let (b1, handles) = b0.addEmailSubmissionSet(makeAccountId("a1"), spec)
  # No onSuccess* extension was requested, so the builder leaves the implicit
  # handle absent (RFC 8620 §5.4) — ``getBoth`` stays total over this simple set.
  doAssert handles.implicit.isNone
  let req = b1.freeze().request
  assertLen req.methodCalls, 1
  assertEq req.methodCalls[0].name, mnEmailSubmissionSet
  let args = req.methodCalls[0].arguments
  assertEq args{"ifInState"}.getStr(""), "s0"
  doAssert args{"create"}.isNil
  doAssert args{"update"}.isNil
  doAssert args{"destroy"}.isNil
  doAssert args{"onSuccessUpdateEmail"}.isNil
  doAssert args{"onSuccessDestroyEmail"}.isNil
