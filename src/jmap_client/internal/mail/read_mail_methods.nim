# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the RFC 8621 method-result shapes. Email/import, Email/parse
## and SearchSnippet/get carry entity records, so they are read first as
## their heads: the plain members, and for each record only where it sits.
## ``decode_mail`` decodes each record from its own slice. The Mailbox
## ``/changes`` result carries none and is read whole.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/errors
import ../types/identifiers
import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_primitives
import ../protocol/methods
import ../protocol/read_methods
import ./mailbox
import ./mailbox_changes_response

export read_methods

{.pragma: rd, raises: [IOError, JmapReadError].}

type
  ImportHead* = object
    ## An Email/import result before its echoes are decoded: the plain
    ## members, the set errors, and where each echo sits.
    accountId*: AccountId
    oldState*: Opt[JmapState]
    newState*: Opt[JmapState]
    created*: Opt[WireMap[string, Span]]
    notCreated*: Opt[KeyedEntries[CreationId, SetError]]

  ParseHead* = object
    ## An Email/parse result before its messages are decoded: the blob id
    ## lists, and where each parsed message sits.
    accountId*: AccountId
    parsed*: Opt[WireMap[string, Span]]
    notParsable*: Opt[seq[BlobId]]
    notFound*: Opt[seq[BlobId]]

  SnippetHead* = object
    ## A SearchSnippet/get result before its snippets are decoded: the
    ## plain members, and where each snippet sits.
    accountId*: AccountId
    list*: Opt[seq[Span]]
    notFound*: Opt[seq[Id]]

  MailboxChangesHead = object ## A Mailbox/changes result as sent.
    accountId*: AccountId
    oldState*: JmapState
    newState*: JmapState
    hasMoreChanges*: bool
    created*: seq[Id]
    updated*: seq[Id]
    destroyed*: seq[Id]
    updatedProperties*: Opt[seq[string]]

proc readValue*(r: var JmapReader, v: var ImportHead) {.rd.} =
  ## Both rails may be omitted, and one of the wrong kind reads as empty.
  r.readRecord(v)

proc readValue*(r: var JmapReader, v: var ParseHead) {.rd.} =
  ## The wire spells ``notParsable`` as RFC 8621 §4.9 does.
  r.readRecord(v)

proc readValue*(r: var JmapReader, v: var SnippetHead) {.rd.} =
  ## ``list`` that is not a list reads as empty, as the std/json decoder read it.
  r.readRecord(v)

proc readValue*(r: var JmapReader, v: var MailboxChangesResponse) {.rd.} =
  ## The standard ``/changes`` members and ``updatedProperties``
  ## (RFC 8621 §2.2).
  var head = default(MailboxChangesHead)
  r.readRecord(head)
  v = MailboxChangesResponse(
    base: ChangesResponse[Mailbox](
      accountId: move(head.accountId),
      oldState: move(head.oldState),
      newState: move(head.newState),
      hasMoreChanges: head.hasMoreChanges,
      created: move(head.created),
      updated: move(head.updated),
      destroyed: move(head.destroyed),
    ),
    updatedProperties: move(head.updatedProperties),
  )

template expectedKind*(T: type MailboxChangesResponse): JsonKind =
  ## An object.
  discard $T
  jkObject
