# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Tests for JMAP Request/Response envelope types.

import std/json
import std/tables

import jmap_client/internal/types/identifiers
import jmap_client/internal/types/primitives
import jmap_client/internal/types/envelope
import jmap_client/internal/types/methods_enum
import jmap_client/internal/types/validation
import ../mtestblock
import ../mwire_shims

# --- Invocation ---

testCase invocationConstruction:
  let mcid = parseMethodCallId("c1").get()
  let inv = initInvocation(mnMailboxGet, %*{"accountId": "A1"}, mcid)
  doAssert inv.name == mnMailboxGet
  doAssert inv.rawName == "Mailbox/get"
  doAssert inv.arguments == %*{"accountId": "A1"}
  doAssert inv.methodCallId == mcid

# --- Request ---

testCase requestRfcExample:
  let c1 = parseMethodCallId("c1").get()
  let c2 = parseMethodCallId("c2").get()
  let c3 = parseMethodCallId("c3").get()
  let req = initRequest(
    @["urn:ietf:params:jmap:core", "urn:ietf:params:jmap:mail"],
    @[
      parseInvocation("method1", %*{"arg1": "arg1data", "arg2": "arg2data"}, c1).get(),
      parseInvocation("method2", %*{"arg1": "arg1data"}, c2).get(),
      parseInvocation("method3", %*{}, c3).get(),
    ],
    Opt.none(Table[CreationId, Id]),
  )
  doAssert req.`using`.len == 2
  doAssert req.`using`[0] == "urn:ietf:params:jmap:core"
  doAssert req.`using`[1] == "urn:ietf:params:jmap:mail"
  doAssert req.methodCalls.len == 3
  doAssert req.methodCalls[0].rawName == "method1"
  doAssert req.methodCalls[0].methodCallId == c1
  doAssert req.methodCalls[1].rawName == "method2"
  doAssert req.methodCalls[2].rawName == "method3"
  doAssert req.methodCalls[2].methodCallId == c3
  doAssert req.createdIds.isNone

testCase requestWithCreatedIds:
  let cid = parseCreationId("k1").get()
  let id = parseIdFromServer("abc").get()
  var tbl = initTable[CreationId, Id]()
  tbl[cid] = id
  let req = initRequest(@[], @[], Opt.some(tbl))
  doAssert req.createdIds.isSome
  let extracted = req.createdIds.get()
  doAssert extracted.len == 1
  doAssert extracted[cid] == id

testCase requestEmptyMethodCalls:
  let req = initRequest(@[], @[], Opt.none(Table[CreationId, Id]))
  doAssert req.`using`.len == 0
  doAssert req.methodCalls.len == 0
  doAssert req.createdIds.isNone

# --- Response ---

testCase responseConstruction:
  let mcid = parseMethodCallId("c1").get()
  let state = parseJmapState("state1").get()
  let resp = initResponse(
    @[initInvocation(mnMailboxGet, %*{"list": []}, mcid)],
    Opt.none(WireMap[CreationId, Id]),
    state,
  )
  doAssert resp.methodResponses.len == 1
  doAssert resp.methodResponses[0].name == mnMailboxGet
  doAssert resp.methodResponses[0].methodCallId == mcid
  doAssert resp.sessionState == state
  doAssert resp.createdIds.isNone

testCase responseRfcExample:
  let c1 = parseMethodCallId("c1").get()
  let c2 = parseMethodCallId("c2").get()
  let c3 = parseMethodCallId("c3").get()
  let state = parseJmapState("75128aab4b1b").get()
  let resp = initResponse(
    @[
      parseInvocation("method1", %*{"arg1": 3, "arg2": "foo"}, c1).get(),
      parseInvocation("method2", %*{"isBlah": true}, c2).get(),
      parseInvocation(
        "anotherResponseFromMethod2", %*{"data": 10, "yetmoredata": "Hello"}, c2
      )
        .get(),
      parseInvocation("error", %*{"type": "unknownMethod"}, c3).get(),
    ],
    Opt.none(WireMap[CreationId, Id]),
    state,
  )
  doAssert resp.methodResponses.len == 4
  doAssert resp.methodResponses[0].methodCallId == c1
  doAssert resp.methodResponses[1].methodCallId == c2
  doAssert resp.methodResponses[2].methodCallId == c2
  doAssert resp.methodResponses[3].rawName == "error"
  doAssert resp.methodResponses[3].methodCallId == c3
  doAssert resp.sessionState == state
  doAssert resp.createdIds.isNone

testCase responseWithCreatedIds:
  let cid = parseCreationId("k1").get()
  let id = parseIdFromServer("abc").get()
  let state = parseJmapState("state2").get()
  var tbl = initTable[CreationId, Id]()
  tbl[cid] = id
  let resp = initResponse(@[], Opt.some(toWireMap(tbl)), state)
  doAssert resp.createdIds.isSome
  let extracted = resp.createdIds.get()
  doAssert extracted.len == 1
  doAssert extracted[cid] == id

# --- ResultReference ---

testCase resultReferenceConstruction:
  let mcid = parseMethodCallId("c1").get()
  let rref = initResultReference(resultOf = mcid, name = mnMailboxQuery, path = rpIds)
  doAssert rref.resultOf == mcid
  doAssert rref.name == mnMailboxQuery
  doAssert rref.rawName == "Mailbox/query"
  doAssert rref.path == rpIds
  doAssert rref.rawPath == "/ids"

# --- Path Constants ---

testCase pathConstantValues:
  doAssert $rpIds == "/ids"
  doAssert $rpListIds == "/list/*/id"
  doAssert $rpAddedIds == "/added/*/id"
  doAssert $rpCreated == "/created"
  doAssert $rpUpdated == "/updated"
  doAssert $rpUpdatedProperties == "/updatedProperties"

# --- Referencable[T] ---

testCase directReferencableInt:
  let r = direct(42)
  doAssert r.kind == rkDirect
  doAssert r.asDirect.get() == 42
  doAssert r.asReference.isNone

testCase referenceReferencableSeqId:
  let mcid = parseMethodCallId("c1").get()
  let rref = initResultReference(resultOf = mcid, name = mnMailboxQuery, path = rpIds)
  let r = referenceTo[seq[Id]](rref)
  doAssert r.kind == rkReference
  doAssert r.asDirect.isNone
  let rr = r.asReference.get()
  doAssert rr.resultOf == mcid
  doAssert rr.name == mnMailboxQuery
  doAssert rr.path == rpIds

testCase referencableConcreteTypes:
  let strRef = direct("hello")
  doAssert strRef.kind == rkDirect
  doAssert strRef.asDirect.get() == "hello"

  let idSeq = direct(@[parseIdFromServer("abc").get()])
  doAssert idSeq.kind == rkDirect
  doAssert idSeq.asDirect.get().len == 1

  let optRef = direct(Opt.some("x"))
  doAssert optRef.kind == rkDirect
  doAssert optRef.asDirect.get().isSome
  doAssert optRef.asDirect.get().get() == "x"

# --- Referencable compile-time safety ---

testCase referencableVariantDiscrimination:
  # Direct and reference variants are distinguished by kind discriminator
  let id = parseIdFromServer("test").get()
  let mcid = parseMethodCallId("c0").get()
  let d = direct[Id](id)
  let rr = initResultReference(resultOf = mcid, name = mnEmailGet, path = rpIds)
  let r = referenceTo[Id](rr)
  doAssert d.kind == rkDirect
  doAssert r.kind == rkReference
  doAssert d.asDirect.get() == id
  let rrOut = r.asReference.get()
  doAssert rrOut.resultOf == mcid
  doAssert rrOut.name == mnEmailGet
  doAssert rrOut.path == rpIds

# --- Request.using duplicate entries ---

testCase requestDuplicateUsing:
  ## Duplicate entries in Request.using are preserved (seq, not set).
  let req = initRequest(
    @["urn:ietf:params:jmap:core", "urn:ietf:params:jmap:core"],
    @[],
    Opt.none(Table[CreationId, Id]),
  )
  doAssert req.`using`.len == 2
