# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Emitters for JMAP Session resource types: CoreCapabilities, the mail
## and submission account capabilities, and UriTemplate (RFC 8620
## section 2). The Session is received only and is read by
## ``read_session``.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json

import ../types
import ../types/capabilities
import ../types/account_capability_schemas
import ../types/session as types_session

# =============================================================================
# CoreCapabilities
# =============================================================================

func toJson*(caps: CoreCapabilities): JsonNode =
  ## Serialise CoreCapabilities to JSON (RFC 8620 §2). Reads the public
  ## record fields directly.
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
  return node

# =============================================================================
# AccountCapabilityEntry
# =============================================================================

func toJson*(m: MailAccountCapabilities): JsonNode =
  ## Serialise MailAccountCapabilities to JSON (RFC 8621 §1.3.1
  ## declaration order). Optional fields are omitted when ``Opt.none``;
  ## emit order matches the RFC's section ordering.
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
  return node

func toJson*(s: SubmissionAccountCapabilities): JsonNode =
  ## Serialise SubmissionAccountCapabilities to JSON (RFC 8621 §1.3.2
  ## declaration order).
  var node = newJObject()
  node["maxDelayedSend"] = %s.maxDelayedSend.toInt64
  var ext = newJObject()
  for k, v in s.submissionExtensions.toWireMap():
    var arr = newJArray()
    for s in v:
      arr.add(%s)
    ext[$k] = arr
  node["submissionExtensions"] = ext
  return node

# =============================================================================
# UriTemplate
# =============================================================================

func toJson*(x: UriTemplate): JsonNode =
  ## Serialise a parsed URI template to its lossless source string.
  return %($x)
