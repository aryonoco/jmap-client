# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Emitters for Email, ParsedEmail, EmailComparator, and
## EmailBodyFetchOptions (RFC 8621 sections 4.1-4.9). The receive side is
## the typed reader (``read_email``).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import std/json
import std/tables

import ../serialisation/serde_field_echo
import ../serialisation/serde_helpers
import ../serialisation/serde_primitives
import ../types
import ./addresses
import ./keyword
import ./headers
import ./body
import ./email
import ./serde_addresses
import ./serde_keyword
import ./serde_mailbox
import ./serde_headers
import ./serde_body

# Re-export the sibling serde modules and the L1 ``body`` module so that
# the ``toJson`` of ``PartialEmail`` resolves the emitters of its nested
# types at every callsite — the generic ``mixin``-driven chain through
# ``seq[T].toJson`` / ``Table[K, V].toJson`` resolves at the outermost
# instantiation site, so every dependency must be reachable there.
export serde_addresses
export serde_keyword
export serde_mailbox
export serde_headers
export serde_body
export body

# =============================================================================
# PartialEmail (A4 + A3.6)
# =============================================================================

func emitPartialEmailMetadata(node: JsonNode, p: PartialEmail) =
  ## Metadata-block emission for ``PartialEmail.toJson``. Extracted so
  ## the public ``toJson`` stays under the cyclomatic complexity ceiling.
  for v in p.id:
    node["id"] = v.toJson()
  for v in p.blobId:
    node["blobId"] = v.toJson()
  for v in p.threadId:
    node["threadId"] = v.toJson()
  for v in p.mailboxIds:
    node["mailboxIds"] = v.toJson()
  for v in p.keywords:
    node["keywords"] = v.toJson()
  for v in p.size:
    node["size"] = v.toJson()
  for v in p.receivedAt:
    node["receivedAt"] = v.toJson()

func emitPartialEmailConvenienceHeaders(node: JsonNode, p: PartialEmail) =
  ## Convenience-header block emission for ``PartialEmail.toJson``. The
  ## Nim field ``fromAddr`` maps to JSON key ``"from"`` (``from`` is a
  ## Nim keyword).
  emitPartialFieldEcho[seq[string]](node, "messageId", p.messageId)
  emitPartialFieldEcho[seq[string]](node, "inReplyTo", p.inReplyTo)
  emitPartialFieldEcho[seq[string]](node, "references", p.references)
  emitPartialFieldEcho[seq[EmailAddress]](node, "sender", p.sender)
  emitPartialFieldEcho[seq[EmailAddress]](node, "from", p.fromAddr)
  emitPartialFieldEcho[seq[EmailAddress]](node, "to", p.to)
  emitPartialFieldEcho[seq[EmailAddress]](node, "cc", p.cc)
  emitPartialFieldEcho[seq[EmailAddress]](node, "bcc", p.bcc)
  emitPartialFieldEcho[seq[EmailAddress]](node, "replyTo", p.replyTo)
  emitPartialFieldEcho[string](node, "subject", p.subject)
  emitPartialFieldEcho[Date](node, "sentAt", p.sentAt)

func emitPartialEmailRawHeaders(node: JsonNode, p: PartialEmail) =
  ## Raw headers and dynamic header projection for ``PartialEmail.toJson``.
  ## Dynamic ``header:`` keys expand inline as top-level keys when
  ## ``Opt.some``.
  for v in p.headers:
    node["headers"] = v.toJson()
  for tbl in p.requestedHeaders:
    for hpk, hval in tbl:
      node[hpk.toPropertyString()] = hval.toJson()
  for tbl in p.requestedHeadersAll:
    for hpk, hvals in tbl:
      var arr = newJArray()
      for v in hvals:
        arr.add(v.toJson())
      node[hpk.toPropertyString()] = arr

func emitPartialEmailBody(node: JsonNode, p: PartialEmail) =
  ## Body block emission for ``PartialEmail.toJson``.
  emitPartialFieldEcho[EmailBodyPart](node, "bodyStructure", p.bodyStructure)
  for v in p.bodyValues:
    node["bodyValues"] = v.toJson()
  for v in p.textBody:
    node["textBody"] = v.toJson()
  for v in p.htmlBody:
    node["htmlBody"] = v.toJson()
  for v in p.attachments:
    node["attachments"] = v.toJson()
  for v in p.hasAttachment:
    node["hasAttachment"] = v.toJson()
  for v in p.preview:
    node["preview"] = v.toJson()

func toJson*(p: PartialEmail): JsonNode =
  ## Emit a partial Email echo — D5/D3.7 unidirectional serde symmetry.
  ## ``fekAbsent`` and ``Opt.none`` omit the key entirely. Body is
  ## broken into four sub-emitters (metadata, convenience headers, raw +
  ## dynamic headers, body) to stay under the cyclomatic ceiling.
  result = newJObject()
  emitPartialEmailMetadata(result, p)
  emitPartialEmailConvenienceHeaders(result, p)
  emitPartialEmailRawHeaders(result, p)
  emitPartialEmailBody(result, p)

# =============================================================================
# Email-Specific toJson Emit Helpers
# =============================================================================

func emitOptStringSeqOrNull(node: var JsonNode, key: string, opt: Opt[seq[string]]) =
  ## Emits an optional string sequence as JSON array when present, null when absent.
  if opt.isSome:
    var arr = newJArray()
    for s in opt.get():
      arr.add(%s)
    node[key] = arr
  else:
    node[key] = newJNull()

func emitOptAddressesOrNull(
    node: var JsonNode, key: string, opt: Opt[seq[EmailAddress]]
) =
  ## Emits an optional address sequence as JSON array when present, null when absent.
  if opt.isSome:
    var arr = newJArray()
    for ea in opt.get():
      arr.add(ea.toJson())
    node[key] = arr
  else:
    node[key] = newJNull()

func emitRawHeaders(node: JsonNode, headers: Opt[seq[EmailHeader]]) =
  ## Emit the §4.1.3 ``headers`` array, shared by ``Email.toJson`` and
  ## ``ParsedEmail.toJson``. A non-default property (§4.2): ``Opt.none`` (not
  ## fetched) emits nothing, so an unfetched Email round-trips to wire absence
  ## rather than to a value the server never sent.
  for hdrs in headers:
    var arr = newJArray()
    for eh in hdrs:
      arr.add(eh.toJson())
    node["headers"] = arr

func emitDynamicHeaders(
    node: JsonNode,
    requestedHeaders: Opt[WireMap[HeaderPropertyKey, HeaderValue]],
    requestedHeadersAll: Opt[WireMap[HeaderPropertyKey, seq[HeaderValue]]],
) =
  ## Emit the §4.1.3 dynamic header properties as N top-level keys, shared by
  ## ``Email.toJson`` and ``ParsedEmail.toJson``. Non-default properties (§4.2):
  ## ``Opt.none`` (not requested) emits nothing.
  for tbl in requestedHeaders:
    for hpk, val in tbl:
      node[hpk.toPropertyString()] = val.toJson()
  for tbl in requestedHeadersAll:
    for hpk, vals in tbl:
      var arr = newJArray()
      for v in vals:
        arr.add(v.toJson())
      node[hpk.toPropertyString()] = arr

# =============================================================================
# Email.toJson
# =============================================================================

func toJsonForFixture*(e: Email): JsonNode =
  ## TEST-FIXTURE ONLY. Emits null for every Opt.none, which is NOT a
  ## conformant /get response (RFC 8620 §5.1 returns only the requested
  ## properties, absent not null). Production code never serialises a full
  ## Email/Mailbox — receive models are decoded by the Partial* readers and
  ## re-emitted via Partial*.toJson, which omit absent fields. The distinct
  ## name prevents accidental reuse as a response serialiser.
  ##
  ## Emits all domain fields always (D5): ``Opt.none`` emits null, empty seq
  ## emits ``[]``, empty Table emits ``{}``. The §4.1.3 raw-header fields
  ## (``headers``, ``requestedHeaders``, ``requestedHeadersAll``) are the
  ## exception — being non-default properties (§4.2), ``Opt.none`` omits the
  ## key entirely. Dynamic headers emitted as N top-level keys.
  ## ``fromAddr`` emits as ``"from"`` JSON key.
  var node = newJObject()

  # Metadata — every field is Opt; absent emits null.
  node["id"] = e.id.optToJsonOrNull()
  node["blobId"] = e.blobId.optToJsonOrNull()
  node["threadId"] = e.threadId.optToJsonOrNull()
  node["mailboxIds"] = e.mailboxIds.optToJsonOrNull()
  node["keywords"] = e.keywords.optToJsonOrNull()
  node["size"] = e.size.optToJsonOrNull()
  node["receivedAt"] = e.receivedAt.optToJsonOrNull()

  # Convenience headers: Opt.none emits null
  emitOptStringSeqOrNull(node, "messageId", e.messageId)
  emitOptStringSeqOrNull(node, "inReplyTo", e.inReplyTo)
  emitOptStringSeqOrNull(node, "references", e.references)
  emitOptAddressesOrNull(node, "sender", e.sender)
  emitOptAddressesOrNull(node, "from", e.fromAddr)
  emitOptAddressesOrNull(node, "to", e.to)
  emitOptAddressesOrNull(node, "cc", e.cc)
  emitOptAddressesOrNull(node, "bcc", e.bcc)
  emitOptAddressesOrNull(node, "replyTo", e.replyTo)
  node["subject"] = e.subject.optStringToJsonOrNull()
  node["sentAt"] = e.sentAt.optToJsonOrNull()

  # Raw headers — omitted entirely when not fetched (Opt.none); §4.1.3 is not
  # a default property (§4.2), so absence on the wire means "not fetched".
  emitRawHeaders(node, e.headers)

  # Body
  node["bodyStructure"] = e.bodyStructure.optToJsonOrNull()
  var bvNode = newJObject()
  for pid, bv in e.bodyValues:
    bvNode[$pid] = bv.toJson()
  node["bodyValues"] = bvNode
  var textBodyArr = newJArray()
  for part in e.textBody:
    textBodyArr.add(part.toJson())
  node["textBody"] = textBodyArr
  var htmlBodyArr = newJArray()
  for part in e.htmlBody:
    htmlBodyArr.add(part.toJson())
  node["htmlBody"] = htmlBodyArr
  var attachmentsArr = newJArray()
  for part in e.attachments:
    attachmentsArr.add(part.toJson())
  node["attachments"] = attachmentsArr
  node["hasAttachment"] = %e.hasAttachment
  node["preview"] = %e.preview

  # Dynamic headers: N top-level keys; Opt.none (not requested) emits nothing.
  emitDynamicHeaders(node, e.requestedHeaders, e.requestedHeadersAll)

  return node

# =============================================================================
# ParsedEmail.toJson
# =============================================================================

func toJson*(pe: ParsedEmail): JsonNode =
  ## Serialise ParsedEmail to JSON. Omits the 6 absent metadata fields.
  ## Emits threadId (as value or null). Otherwise identical to Email.toJson.
  var node = newJObject()

  # Metadata: only threadId
  node["threadId"] = pe.threadId.optToJsonOrNull()

  # Convenience headers: Opt.none emits null
  emitOptStringSeqOrNull(node, "messageId", pe.messageId)
  emitOptStringSeqOrNull(node, "inReplyTo", pe.inReplyTo)
  emitOptStringSeqOrNull(node, "references", pe.references)
  emitOptAddressesOrNull(node, "sender", pe.sender)
  emitOptAddressesOrNull(node, "from", pe.fromAddr)
  emitOptAddressesOrNull(node, "to", pe.to)
  emitOptAddressesOrNull(node, "cc", pe.cc)
  emitOptAddressesOrNull(node, "bcc", pe.bcc)
  emitOptAddressesOrNull(node, "replyTo", pe.replyTo)
  node["subject"] = pe.subject.optStringToJsonOrNull()
  node["sentAt"] = pe.sentAt.optToJsonOrNull()

  # Raw headers — omitted entirely when not fetched (Opt.none); §4.1.3 is not
  # a default property (§4.2), so absence on the wire means "not fetched".
  emitRawHeaders(node, pe.headers)

  # Body
  node["bodyStructure"] = pe.bodyStructure.optToJsonOrNull()
  var bvNode = newJObject()
  for pid, bv in pe.bodyValues:
    bvNode[$pid] = bv.toJson()
  node["bodyValues"] = bvNode
  var textBodyArr = newJArray()
  for part in pe.textBody:
    textBodyArr.add(part.toJson())
  node["textBody"] = textBodyArr
  var htmlBodyArr = newJArray()
  for part in pe.htmlBody:
    htmlBodyArr.add(part.toJson())
  node["htmlBody"] = htmlBodyArr
  var attachmentsArr = newJArray()
  for part in pe.attachments:
    attachmentsArr.add(part.toJson())
  node["attachments"] = attachmentsArr
  node["hasAttachment"] = %pe.hasAttachment
  node["preview"] = %pe.preview

  # Dynamic headers: N top-level keys; Opt.none (not requested) emits nothing.
  emitDynamicHeaders(node, pe.requestedHeaders, pe.requestedHeadersAll)

  return node

# =============================================================================
# EmailComparator
# =============================================================================

func toJson*(c: EmailComparator): JsonNode =
  ## Serialise EmailComparator to JSON. Dispatches on kind. ``isAscending`` is
  ## emitted per ``direction`` (omitted for ``sdServerDefault``); ``collation``
  ## omitted when ``Opt.none``.
  var node = newJObject()
  case c.kind
  of eckPlain:
    node["property"] = %($c.property)
  of eckKeyword:
    node["property"] = %($c.keywordProperty)
    node["keyword"] = %($c.keyword)
  emitSortDirection(node, c.direction)
  for v in c.collation:
    node["collation"] = %($v)
  return node

# =============================================================================
# EmailBodyFetchOptions
# =============================================================================

func emitBodyProperties(node: var JsonNode, opt: Opt[NonEmptySeq[EmailBodyProperty]]) =
  ## Emit ``bodyProperties`` as a JArray of typed wire names when present.
  ## ``Opt.none`` → omit. Mirrors the address-list / string-list emitters in
  ## ``serde_email_blueprint.nim``.
  for props in opt:
    var arr = newJArray()
    for p in props:
      arr.add(%wireName(p))
    node["bodyProperties"] = arr

func emitFetchScope(node: var JsonNode, scope: BodyValueScope) =
  ## Map ``BodyValueScope`` back to the RFC 8621 §4.2 booleans (D9).
  ## ``bvsNone`` omits all fetch keys; ``bvsTextAndHtml`` emits two
  ## keys atomically.
  case scope
  of bvsNone:
    discard
  of bvsText:
    node["fetchTextBodyValues"] = %true
  of bvsHtml:
    node["fetchHTMLBodyValues"] = %true
  of bvsTextAndHtml:
    node["fetchTextBodyValues"] = %true
    node["fetchHTMLBodyValues"] = %true
  of bvsAll:
    node["fetchAllBodyValues"] = %true

func emitMaxBodyValueBytes(node: var JsonNode, opt: Opt[UnsignedInt]) =
  ## Emit ``maxBodyValueBytes`` when present. ``Opt.none`` → omit.
  for v in opt:
    node["maxBodyValueBytes"] = v.toJson()

func emitBodyFetchOptions*(node: var JsonNode, opts: EmailBodyFetchOptions) =
  ## Emit body fetch option keys directly into ``node``. Consumed by
  ## the ``addEmailGet`` / ``addPartialEmailGet`` / ``addEmailParse``
  ## wrappers — mirrors the ``emitOptAddrSeq`` / ``emitOptStringSeq``
  ## helpers in ``serde_email_blueprint.nim``. Insertion order:
  ## ``bodyProperties``, ``fetchTextBodyValues?``,
  ## ``fetchHTMLBodyValues?``, ``fetchAllBodyValues?``,
  ## ``maxBodyValueBytes``.
  emitBodyProperties(node, opts.bodyProperties)
  emitFetchScope(node, opts.fetchBodyValues)
  emitMaxBodyValueBytes(node, opts.maxBodyValueBytes)

func toJson*(opts: EmailBodyFetchOptions): JsonNode =
  ## Serialise EmailBodyFetchOptions to request JSON arguments.
  ## ``bvsNone`` omits all fetch keys; ``default(EmailBodyFetchOptions).toJson``
  ## produces ``{}``.
  result = newJObject()
  emitBodyFetchOptions(result, opts)

# =============================================================================
# EmailCreatedItem
# =============================================================================

func toJson*(item: EmailCreatedItem): JsonNode =
  ## Serialise EmailCreatedItem to JSON (RFC 8621 §§4.6/4.7/4.8).
  ## All four fields required per the RFC — none Opt.
  var node = newJObject()
  node["id"] = item.id.toJson()
  node["blobId"] = item.blobId.toJson()
  node["threadId"] = item.threadId.toJson()
  node["size"] = item.size.toJson()
  return node

# =============================================================================
# EmailImportResponse-only helpers
# =============================================================================
# Email/set and Email/copy now route through the generic
# ``SetResponse[EmailCreatedItem, PartialEmail]`` /
# ``CopyResponse[EmailCreatedItem]`` serde in ``methods.nim``.
# ``EmailImportResponse`` stays bespoke (no generic ``ImportResponse[T]``
# exists), so the envelope-extraction and create-merge helpers below
# remain for its single caller.

# =============================================================================
# EmailCopyItem (toJson only — client → server)
# =============================================================================

func toJson*(item: EmailCopyItem): JsonNode =
  ## Serialise EmailCopyItem for Email/copy create entries (RFC 8621 §4.7).
  ## id always emitted; overrides omitted when Opt.none (preserve source).
  var node = newJObject()
  node["id"] = item.id.toJson()
  for mids in item.mailboxIds:
    node["mailboxIds"] = mids.toJson()
  for kws in item.keywords:
    node["keywords"] = kws.toJson()
  for ra in item.receivedAt:
    node["receivedAt"] = ra.toJson()
  return node

# =============================================================================
# EmailImportItem (toJson only — client → server)
# =============================================================================

func toJson*(item: EmailImportItem): JsonNode =
  ## Serialise EmailImportItem for Email/import entries (RFC 8621 §4.8).
  ## blobId and mailboxIds always emitted; keywords omitted both when
  ## Opt.none AND when Opt.some(empty) — an empty keyword set is the
  ## server default (Design §6.1, F16). receivedAt when Opt.some.
  var node = newJObject()
  node["blobId"] = item.blobId.toJson()
  node["mailboxIds"] = item.mailboxIds.toJson()
  for kws in item.keywords:
    if kws.len > 0:
      node["keywords"] = kws.toJson()
  for ra in item.receivedAt:
    node["receivedAt"] = ra.toJson()
  return node

# =============================================================================
# NonEmptyEmailImportMap (toJson only — client → server)
# =============================================================================

func toJson*(m: NonEmptyEmailImportMap): JsonNode =
  ## Serialise NonEmptyEmailImportMap. Smart constructor has already
  ## enforced non-empty and unique-CreationId invariants (Design §6.2, F13).
  let tbl = m.toTable
  var node = newJObject()
  for cid, item in tbl:
    node[$cid] = item.toJson()
  return node
