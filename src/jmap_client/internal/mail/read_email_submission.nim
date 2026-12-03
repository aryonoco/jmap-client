# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of the EmailSubmission entity (RFC 8621 §7): the full record, the
## sparse projection and the payload of a created submission.
##
## A full submission's type is indexed on its ``undoStatus``, so the record
## is read whole, wherever that member stands, and then built as the
## submission of that status. Every other member's reading is the same for
## all three.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/identifiers
import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_field_echo
import ../serialisation/read_primitives
import ./email_submission
import ./read_submission_envelope
import ./read_submission_status
import ./submission_envelope
import ./submission_status

# The generic optional and list readers find the envelope's and the status
# readers by mixin where they are instantiated; an instance made earlier
# elsewhere is reused, so the imports alone may count as unused.
# Re-exported, they always count.
export read_submission_envelope, read_submission_status

{.pragma: rd, raises: [IOError, JmapReadError].}

type SubmissionWire = object
  ## A full submission's members as sent. The two blob lists may be omitted
  ## or ``null``, and then are empty.
  id*: Id
  identityId*: Id
  emailId*: Id
  threadId*: Id
  envelope*: Opt[Envelope]
  sendAt*: UTCDate
  undoStatus*: UndoStatus
  deliveryStatus*: Opt[DeliveryStatusMap]
  dsnBlobIds*: Opt[seq[BlobId]]
  mdnBlobIds*: Opt[seq[BlobId]]

func orEmpty(o: sink Opt[seq[BlobId]]): seq[BlobId] =
  ## The list held, moved out, or the empty default.
  var held = o
  case held.isOk
  of true:
    move(held.unsafeValue)
  of false:
    @[]

func toSubmission[S: static UndoStatus](wire: var SubmissionWire): EmailSubmission[S] =
  ## The members read, moved into the submission of status ``S``.
  EmailSubmission[S](
    id: move(wire.id),
    identityId: move(wire.identityId),
    emailId: move(wire.emailId),
    threadId: move(wire.threadId),
    envelope: move(wire.envelope),
    sendAt: move(wire.sendAt),
    deliveryStatus: move(wire.deliveryStatus),
    dsnBlobIds: orEmpty(move(wire.dsnBlobIds)),
    mdnBlobIds: orEmpty(move(wire.mdnBlobIds)),
  )

proc readValue*(r: var JmapReader, v: var AnyEmailSubmission) {.rd.} =
  ## A full submission, of the status its ``undoStatus`` names.
  var wire = default(SubmissionWire)
  r.readRecord(wire)
  case wire.undoStatus
  of usPending:
    v = toAnyFromOwned(toSubmission[usPending](wire))
  of usFinal:
    v = toAnyFromOwned(toSubmission[usFinal](wire))
  of usCanceled:
    v = toAnyFromOwned(toSubmission[usCanceled](wire))

template expectedKind*(T: type AnyEmailSubmission): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var PartialEmailSubmission) {.rd.} =
  ## A sparse projection: every member may be omitted, and ``envelope`` and
  ## ``deliveryStatus`` keep ``null`` apart from absent.
  r.readRecord(v)

template expectedKind*(T: type PartialEmailSubmission): JsonKind =
  ## An object.
  discard $T
  jkObject

proc readValue*(r: var JmapReader, v: var EmailSubmissionCreatedItem) {.rd.} =
  ## What EmailSubmission/set sends back for a created submission: its id,
  ## and whichever of ``threadId``, ``sendAt`` and ``undoStatus`` the server
  ## includes (Stalwart 0.15.5 sends the id alone; Cyrus 3.12.2 adds the
  ## live status).
  r.readRecord(v)

template expectedKind*(T: type EmailSubmissionCreatedItem): JsonKind =
  ## An object.
  discard $T
  jkObject
