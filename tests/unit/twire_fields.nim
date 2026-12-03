# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Every map and set the decoder fills is a ``WireMap`` or ``WireSet``, so the
## decoder can size it exactly and charge its budget before it allocates; and
## what the decoder fills keeps the order of the wire.

{.push raises: [].}

import std/json

import jmap_client
import jmap_client/internal/types/envelope
import jmap_client/internal/protocol/dispatch
import jmap_client/internal/protocol/methods

import ../mfixtures
import ../mtestblock

testCase fieldTypes:
  doAssert default(Session).accounts is WireMap[AccountId, Account]
  doAssert default(Session).primaryAccounts is WireMap[string, AccountId]
  doAssert default(UriTemplate).variables is WireSet[string]
  doAssert default(CoreCapabilities).collationAlgorithms is WireSet[CollationAlgorithm]
  doAssert default(MailAccountCapabilities).emailQuerySortOptions is WireSet[string]
  doAssert default(Response).createdIds is Opt[WireMap[CreationId, Id]]
  doAssert default(SubmissionExtensionMap).toOrderedTable is
    WireMap[RFC5321Keyword, seq[string]]
  doAssert default(SetResponse[MailboxCreatedItem, PartialMailbox]).createResults is
    WireMap[CreationId, Result[MailboxCreatedItem, SetError]]
  doAssert default(SetResponse[MailboxCreatedItem, PartialMailbox]).updateResults is
    WireMap[Id, Result[Opt[PartialMailbox], SetError]]
  doAssert default(SetResponse[MailboxCreatedItem, PartialMailbox]).destroyResults is
    WireMap[Id, Result[void, SetError]]
  doAssert default(CopyResponse[EmailCreatedItem]).createResults is
    WireMap[CreationId, Result[EmailCreatedItem, SetError]]
  doAssert typeof(createdIds(default(DispatchedResponse))) is
    Opt[WireMap[CreationId, Id]]
  doAssert default(Email).bodyValues is WireMap[PartId, EmailBodyValue]
  doAssert default(Email).requestedHeaders is
    Opt[WireMap[HeaderPropertyKey, HeaderValue]]
  doAssert default(Email).requestedHeadersAll is
    Opt[WireMap[HeaderPropertyKey, seq[HeaderValue]]]
  doAssert default(PartialEmail).bodyValues is Opt[WireMap[PartId, EmailBodyValue]]
  doAssert default(PartialEmail).requestedHeaders is
    Opt[WireMap[HeaderPropertyKey, HeaderValue]]
  doAssert default(PartialEmail).requestedHeadersAll is
    Opt[WireMap[HeaderPropertyKey, seq[HeaderValue]]]
  doAssert default(ParsedEmail).bodyValues is WireMap[PartId, EmailBodyValue]
  doAssert default(ParsedEmail).requestedHeaders is
    Opt[WireMap[HeaderPropertyKey, HeaderValue]]
  doAssert default(ParsedEmail).requestedHeadersAll is
    Opt[WireMap[HeaderPropertyKey, seq[HeaderValue]]]
  doAssert default(EmailImportResponse).createResults is
    WireMap[CreationId, Result[EmailCreatedItem, SetError]]
  doAssert default(EmailParseResponse).parsed is WireMap[BlobId, ParsedEmail]
  doAssert default(KeywordSet).toHashSet is WireSet[Keyword]
  doAssert default(MailboxIdSet).toHashSet is WireSet[Id]
  doAssert default(NonEmptyMailboxIdSet).toHashSet is WireSet[Id]
  doAssert default(DeliveryStatusMap).toTable is WireMap[RFC5321Mailbox, DeliveryStatus]
  doAssert default(SubmissionParams).toOrderedTable is
    WireMap[SubmissionParamKey, SubmissionParam]

testCase createdKeepsWireOrder:
  var j = makeSetResponseJson()
  j["created"] = %*{"k3": {"id": "m3"}, "k1": {"id": "m1"}, "k2": {"id": "m2"}}
  let sr = SetResponse[MailboxCreatedItem, PartialMailbox].fromJson(j).get()
  var order: seq[string] = @[]
  for cid, _ in sr.createResults.pairs:
    order.add $cid
  doAssert order == @["k3", "k1", "k2"]
