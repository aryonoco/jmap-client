# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Tests for transport, request, client, method, and set error constructors.

import std/json
import std/strutils

import jmap_client/internal/types/primitives
import jmap_client/internal/types/errors
import jmap_client/internal/types/validation
import jmap_client/internal/protocol/jmap_error

import ../massertions
import ../mtestblock

# --- parseRequestErrorKind ---

testCase parseRequestErrorKindAllKnown:
  ## Table-driven: every known request error URI maps to its expected variant.
  const cases = [
    ("urn:ietf:params:jmap:error:unknownCapability", retUnknownCapability),
    ("urn:ietf:params:jmap:error:notJSON", retNotJson),
    ("urn:ietf:params:jmap:error:notRequest", retNotRequest),
    ("urn:ietf:params:jmap:error:limit", retLimit),
  ]
  for (uri, expected) in cases:
    assertEq parseRequestErrorKind(uri), expected

testCase parseRequestErrorKindVendorUri:
  doAssert parseRequestErrorKind("urn:vendor:custom:error") == retUnknown

testCase parseRequestErrorKindEmpty:
  doAssert parseRequestErrorKind("") == retUnknown

# --- parseMethodErrorKind ---

testCase parseMethodErrorKindAllKnown:
  ## Table-driven: every known method error string maps to its expected variant.
  const cases = [
    ("serverUnavailable", metServerUnavailable),
    ("serverFail", metServerFail),
    ("serverPartialFail", metServerPartialFail),
    ("unknownMethod", metUnknownMethod),
    ("invalidArguments", metInvalidArguments),
    ("invalidResultReference", metInvalidResultReference),
    ("forbidden", metForbidden),
    ("accountNotFound", metAccountNotFound),
    ("accountNotSupportedByMethod", metAccountNotSupportedByMethod),
    ("accountReadOnly", metAccountReadOnly),
    ("anchorNotFound", metAnchorNotFound),
    ("unsupportedSort", metUnsupportedSort),
    ("unsupportedFilter", metUnsupportedFilter),
    ("cannotCalculateChanges", metCannotCalculateChanges),
    ("tooManyChanges", metTooManyChanges),
    ("requestTooLarge", metRequestTooLarge),
    ("stateMismatch", metStateMismatch),
    ("fromAccountNotFound", metFromAccountNotFound),
    ("fromAccountNotSupportedByMethod", metFromAccountNotSupportedByMethod),
  ]
  for (rawType, expected) in cases:
    assertEq parseMethodErrorKind(rawType), expected

testCase parseMethodErrorKindUnknown:
  doAssert parseMethodErrorKind("customError") == metUnknown

testCase parseMethodErrorKindEmpty:
  doAssert parseMethodErrorKind("") == metUnknown

# --- parseSetErrorKind ---

testCase parseSetErrorKindAllKnown:
  ## Table-driven: every known set error string maps to its expected variant.
  const cases = [
    ("forbidden", setForbidden),
    ("overQuota", setOverQuota),
    ("tooLarge", setTooLarge),
    ("rateLimit", setRateLimit),
    ("notFound", setNotFound),
    ("invalidPatch", setInvalidPatch),
    ("willDestroy", setWillDestroy),
    ("invalidProperties", setInvalidProperties),
    ("alreadyExists", setAlreadyExists),
    ("singleton", setSingleton),
  ]
  for (rawType, expected) in cases:
    assertEq parseSetErrorKind(rawType), expected

testCase parseSetErrorKindVendorSpecific:
  doAssert parseSetErrorKind("vendorSpecific") == setUnknown

testCase parseSetErrorKindEmpty:
  doAssert parseSetErrorKind("") == setUnknown

# --- TransportError constructors ---

testCase transportErrorTimeout:
  let e = transportError(tekTimeout, "timed out")
  doAssert e.kind == tekTimeout
  doAssert e.detail == "timed out"
  doAssert e.message == "timed out"

testCase transportErrorNetwork:
  let e = transportError(tekNetwork, "refused")
  doAssert e.kind == tekNetwork
  doAssert e.detail == "refused"
  doAssert e.message == "refused"

testCase transportErrorTls:
  let e = transportError(tekTls, "certificate verify failed")
  doAssert e.kind == tekTls
  doAssert e.detail == "certificate verify failed"
  doAssert e.message == "certificate verify failed"

testCase httpStatusError502:
  let e = httpStatusError(502, "Bad Gateway")
  doAssert e.kind == tekHttpStatus
  doAssert e.httpStatus == 502
  doAssert e.detail == "Bad Gateway"
  doAssert e.message == "HTTP 502: Bad Gateway"

# --- RequestError constructor ---

testCase requestErrorLimit:
  let e = requestError(
    "urn:ietf:params:jmap:error:limit", limit = Opt.some("maxCallsInRequest")
  )
  doAssert e.kind == retLimit
  doAssert e.rawType == "urn:ietf:params:jmap:error:limit"
  doAssert e.limit.isSome
  doAssert e.limit.get() == "maxCallsInRequest"
  doAssert e.status.isNone
  doAssert e.title.isNone
  doAssert e.detail.isNone
  doAssert e.extras.isNone

testCase requestErrorLimitWithExtras:
  let e = requestError(
    "urn:ietf:params:jmap:error:limit",
    limit = Opt.some("maxCallsInRequest"),
    extras = Opt.some(toRaw(%*{"requestId": "abc"})),
  )
  doAssert e.extras.isSome

testCase requestErrorUnknown:
  let e = requestError("urn:vendor:custom")
  doAssert e.kind == retUnknown
  doAssert e.rawType == "urn:vendor:custom"

testCase requestErrorKnownRawTypePreserved:
  let e = requestError("urn:ietf:params:jmap:error:notJSON")
  doAssert e.kind == retNotJson
  doAssert e.rawType == "urn:ietf:params:jmap:error:notJSON"

# --- JmapError transport/request arms + message accessor ---

testCase clientErrorTransport:
  let ce = jmapTransport(transportError(tekNetwork, "refused"))
  doAssert ce.kind == jeTransport

testCase clientErrorRequest:
  let ce = jmapRequest(requestError("urn:ietf:params:jmap:error:notJSON"))
  doAssert ce.kind == jeRequest

testCase messageTransport:
  let ce = jmapTransport(transportError(tekTimeout, "timed out"))
  doAssert message(ce) == "timed out"

testCase messageRequestWithDetail:
  let ce = jmapRequest(
    requestError(
      "urn:ietf:params:jmap:error:limit", detail = Opt.some("Too many calls")
    )
  )
  doAssert message(ce) == "Too many calls"

testCase messageRequestDetailPreferredOverTitle:
  let ce = jmapRequest(
    requestError(
      "urn:ietf:params:jmap:error:limit",
      title = Opt.some("Limit Exceeded"),
      detail = Opt.some("Too many calls"),
    )
  )
  doAssert message(ce) == "Too many calls"

testCase messageRequestWithTitleOnly:
  let ce = jmapRequest(
    requestError("urn:ietf:params:jmap:error:limit", title = Opt.some("Limit Exceeded"))
  )
  doAssert message(ce) == "Limit Exceeded"

testCase messageRequestFallbackToRawType:
  let ce = jmapRequest(requestError("urn:ietf:params:jmap:error:limit"))
  doAssert message(ce) == "urn:ietf:params:jmap:error:limit"

# --- MethodError constructor ---

testCase methodErrorKnown:
  let e = methodError("unknownMethod")
  doAssert e.kind == metUnknownMethod
  doAssert e.rawType == "unknownMethod"
  doAssert e.description.isNone
  doAssert e.extras.isNone

testCase methodErrorUnknownWithExtras:
  let e = methodError("custom", extras = Opt.some(toRaw(%*{"hint": "retry"})))
  doAssert e.kind == metUnknown
  doAssert e.rawType == "custom"
  doAssert e.extras.isSome

testCase methodErrorWithDescription:
  let e = methodError("serverFail", description = Opt.some("internal error"))
  doAssert e.kind == metServerFail
  doAssert e.description.isSome
  doAssert e.description.get() == "internal error"

# --- SetError constructors ---

testCase setErrorForbidden:
  let e = setError("forbidden")
  doAssert e.kind == setForbidden
  doAssert e.rawType == "forbidden"

testCase setErrorWithDescriptionAndExtras:
  let e = setError(
    "overQuota",
    description = Opt.some("quota exceeded"),
    extras = Opt.some(toRaw(%*{"limit": 100})),
  )
  doAssert e.kind == setOverQuota
  doAssert e.description.isSome
  doAssert e.description.get() == "quota exceeded"
  doAssert e.extras.isSome

testCase setErrorInvalidPropertiesVariant:
  let e = setErrorInvalidProperties("invalidProperties", @["name"])
  doAssert e.kind == setInvalidProperties
  doAssert e.properties == @["name"]
  doAssert e.rawType == "invalidProperties"
  doAssert e.description.isNone

testCase setErrorAlreadyExistsVariant:
  let someId = parseIdFromServer("existing-123").get()
  let e = setErrorAlreadyExists("alreadyExists", someId)
  doAssert e.kind == setAlreadyExists
  doAssert e.existingId == someId
  doAssert e.rawType == "alreadyExists"
  doAssert e.description.isNone

testCase setErrorDefensiveFallbackInvalidProperties:
  let e = setError("invalidProperties")
  doAssert e.kind == setUnknown
  doAssert e.rawType == "invalidProperties"

testCase setErrorDefensiveFallbackAlreadyExists:
  let e = setError("alreadyExists")
  doAssert e.kind == setUnknown
  doAssert e.rawType == "alreadyExists"

# --- RFC conformance: string backing ---

testCase requestErrorTypeStringBacking:
  doAssert $retUnknownCapability == "urn:ietf:params:jmap:error:unknownCapability"
  doAssert $retNotJson == "urn:ietf:params:jmap:error:notJSON"
  doAssert $retNotRequest == "urn:ietf:params:jmap:error:notRequest"
  doAssert $retLimit == "urn:ietf:params:jmap:error:limit"

testCase methodErrorTypeStringBacking:
  doAssert $metServerUnavailable == "serverUnavailable"
  doAssert $metServerFail == "serverFail"
  doAssert $metServerPartialFail == "serverPartialFail"
  doAssert $metUnknownMethod == "unknownMethod"
  doAssert $metInvalidArguments == "invalidArguments"
  doAssert $metInvalidResultReference == "invalidResultReference"
  doAssert $metForbidden == "forbidden"
  doAssert $metAccountNotFound == "accountNotFound"
  doAssert $metAccountNotSupportedByMethod == "accountNotSupportedByMethod"
  doAssert $metAccountReadOnly == "accountReadOnly"
  doAssert $metAnchorNotFound == "anchorNotFound"
  doAssert $metUnsupportedSort == "unsupportedSort"
  doAssert $metUnsupportedFilter == "unsupportedFilter"
  doAssert $metCannotCalculateChanges == "cannotCalculateChanges"
  doAssert $metTooManyChanges == "tooManyChanges"
  doAssert $metRequestTooLarge == "requestTooLarge"
  doAssert $metStateMismatch == "stateMismatch"
  doAssert $metFromAccountNotFound == "fromAccountNotFound"
  doAssert $metFromAccountNotSupportedByMethod == "fromAccountNotSupportedByMethod"

testCase setErrorTypeStringBacking:
  doAssert $setForbidden == "forbidden"
  doAssert $setOverQuota == "overQuota"
  doAssert $setTooLarge == "tooLarge"
  doAssert $setRateLimit == "rateLimit"
  doAssert $setNotFound == "notFound"
  doAssert $setInvalidPatch == "invalidPatch"
  doAssert $setWillDestroy == "willDestroy"
  doAssert $setInvalidProperties == "invalidProperties"
  doAssert $setAlreadyExists == "alreadyExists"
  doAssert $setSingleton == "singleton"

testCase enumParserCaseSensitivity:
  doAssert parseMethodErrorKind("ServerFail") == metUnknown
  doAssert parseSetErrorKind("Forbidden") == setUnknown
  ## parseEnum uses nimIdentNormalize: first-char case-sensitive, rest insensitive.
  ## Same first char ('u') with different case in the rest still resolves.
  doAssert parseRequestErrorKind("urn:ietf:params:jmap:error:notJson") == retNotJson

testCase parseRequestErrorKindIdempotent:
  doAssert parseRequestErrorKind($retUnknownCapability) == retUnknownCapability
  doAssert parseRequestErrorKind($retNotJson) == retNotJson
  doAssert parseRequestErrorKind($retNotRequest) == retNotRequest
  doAssert parseRequestErrorKind($retLimit) == retLimit

testCase parseMethodErrorKindIdempotent:
  doAssert parseMethodErrorKind($metServerFail) == metServerFail
  doAssert parseMethodErrorKind($metInvalidArguments) == metInvalidArguments
  doAssert parseMethodErrorKind($metForbidden) == metForbidden
  doAssert parseMethodErrorKind($metStateMismatch) == metStateMismatch

testCase parseSetErrorKindIdempotent:
  doAssert parseSetErrorKind($setForbidden) == setForbidden
  doAssert parseSetErrorKind($setInvalidProperties) == setInvalidProperties
  doAssert parseSetErrorKind($setSingleton) == setSingleton

testCase requestErrorRawTypeAllVariants:
  for uri in [
    "urn:ietf:params:jmap:error:unknownCapability",
    "urn:ietf:params:jmap:error:notJSON", "urn:ietf:params:jmap:error:notRequest",
    "urn:ietf:params:jmap:error:limit", "urn:vendor:custom",
  ]:
    doAssert requestError(uri).rawType == uri

testCase methodErrorRawTypeAllVariants:
  for s in ["serverFail", "unknownMethod", "forbidden", "customVendorError"]:
    doAssert methodError(s).rawType == s

testCase setErrorRawTypeAllVariants:
  for s in [
    "forbidden", "overQuota", "tooLarge", "rateLimit", "notFound", "invalidPatch",
    "willDestroy", "singleton", "vendorCustom",
  ]:
    doAssert setError(s).rawType == s

testCase methodErrorRfc8621FallThrough:
  doAssert parseMethodErrorKind("mailboxHasChild") == metUnknown
  doAssert parseMethodErrorKind("mailboxHasEmail") == metUnknown
  doAssert parseMethodErrorKind("tooManyKeywords") == metUnknown

# --- Missing error paths ---

testCase httpStatusError404:
  let e = httpStatusError(404, "Not Found")
  doAssert e.kind == tekHttpStatus
  doAssert e.httpStatus == 404

testCase httpStatusError500:
  let e = httpStatusError(500, "Internal Server Error")
  doAssert e.kind == tekHttpStatus
  doAssert e.httpStatus == 500

testCase httpStatusErrorZero:
  let e = httpStatusError(0, "zero")
  doAssert e.kind == tekHttpStatus
  doAssert e.httpStatus == 0

testCase setErrorAllElseBranch:
  doAssert setError("tooLarge").kind == setTooLarge
  doAssert setError("rateLimit").kind == setRateLimit
  doAssert setError("notFound").kind == setNotFound
  doAssert setError("invalidPatch").kind == setInvalidPatch
  doAssert setError("willDestroy").kind == setWillDestroy
  doAssert setError("singleton").kind == setSingleton

testCase requestErrorAllFieldsPopulated:
  let e = requestError(
    "urn:ietf:params:jmap:error:limit",
    status = Opt.some(400),
    title = Opt.some("Request Limit"),
    detail = Opt.some("Too many calls"),
    limit = Opt.some("maxCallsInRequest"),
    extras = Opt.some(toRaw(%*{"requestId": "abc"})),
  )
  doAssert e.status.isSome
  doAssert e.status.get() == 400
  doAssert e.title.isSome
  doAssert e.detail.isSome
  doAssert e.limit.isSome
  doAssert e.extras.isSome

testCase methodErrorRawTypePreserved:
  doAssert methodError("vendorSpecific").rawType == "vendorSpecific"
  doAssert methodError("vendorSpecific").kind == metUnknown

# --- nimIdentNormalize documentation tests ---

testCase parseMethodErrorKindAllLowercase:
  # nimIdentNormalize: case-insensitive after first char
  # "serverfail" has same first char 's' as "serverFail" -> matches
  doAssert parseMethodErrorKind("serverfail") == metServerFail

testCase parseMethodErrorKindUnderscore:
  # nimIdentNormalize strips underscores -> "server_Fail" matches "serverFail"
  doAssert parseMethodErrorKind("server_Fail") == metServerFail

testCase parseSetErrorKindUnderscore:
  doAssert parseSetErrorKind("over_Quota") == setOverQuota

testCase parseRequestErrorKindUnderscore:
  # nimIdentNormalize strips underscores in URI-style error types too.
  # "urn:ietf:params:jmap:error:not_JSON" normalises the same as
  # "urn:ietf:params:jmap:error:notJSON" (underscore removed, case-folded).
  doAssert parseRequestErrorKind("urn:ietf:params:jmap:error:not_JSON") == retNotJson

# --- SetError multi-element properties ---

testCase setErrorInvalidPropertiesMultiple:
  let se = setErrorInvalidProperties(
    "invalidProperties", @["from", "to", "subject"], Opt.none(string), Opt.none(RawJson)
  )
  doAssert se.kind == setInvalidProperties
  doAssert se.properties.len == 3
  doAssert se.properties[0] == "from"
  doAssert se.properties[2] == "subject"

# --- SetError exhaustive variant iteration ---

testCase setErrorAllVariantsThroughGenericConstructor:
  # Every SetErrorKind variant through setError() must not crash
  # and must preserve rawType
  for variant in SetErrorKind:
    let rawType = $variant
    let se = setError(rawType, Opt.none(string), Opt.none(RawJson))
    doAssert se.rawType == rawType

# --- JmapError request-arm message cascade ---

testCase clientErrorMessageCascadeDetail:
  # When detail is present, message returns detail
  let re = requestError(
    "urn:ietf:params:jmap:error:limit",
    Opt.some(429),
    Opt.some("Rate Limited"),
    Opt.some("Too many requests"),
    Opt.some("maxCallsInRequest"),
    Opt.none(RawJson),
  )
  let ce = jmapRequest(re)
  assertEq message(ce), "Too many requests"

testCase clientErrorMessageCascadeTitle:
  # When detail is absent, message returns title
  let re = requestError(
    "urn:ietf:params:jmap:error:limit",
    Opt.some(429),
    Opt.some("Rate Limited"),
    Opt.none(string),
    Opt.none(string),
    Opt.none(RawJson),
  )
  let ce = jmapRequest(re)
  assertEq message(ce), "Rate Limited"

testCase clientErrorMessageCascadeRawType:
  # When both detail and title absent, message returns rawType
  let re = requestError(
    "urn:ietf:params:jmap:error:limit",
    Opt.none(int),
    Opt.none(string),
    Opt.none(string),
    Opt.none(string),
    Opt.none(RawJson),
  )
  let ce = jmapRequest(re)
  assertEq message(ce), "urn:ietf:params:jmap:error:limit"

# --- SetError variant constructor edge cases ---

testCase setErrorInvalidPropertiesEmptyList:
  # Empty property list is structurally valid
  let se = setErrorInvalidProperties("invalidProperties", @[])
  doAssert se.kind == setInvalidProperties
  doAssert se.properties.len == 0
  doAssert se.rawType == "invalidProperties"

testCase setErrorInvalidPropertiesAllFields:
  # All optional fields populated
  let se = setErrorInvalidProperties(
    "invalidProperties",
    @["from", "to"],
    description = Opt.some("bad properties"),
    extras = Opt.some(toRaw(%*{"hint": "check format"})),
  )
  doAssert se.kind == setInvalidProperties
  doAssert se.properties == @["from", "to"]
  doAssert se.description.isSome
  doAssert se.description.get() == "bad properties"
  doAssert se.extras.isSome

testCase setErrorAlreadyExistsAllFields:
  # All optional fields populated
  let existId = parseIdFromServer("existing-456").get()
  let se = setErrorAlreadyExists(
    "alreadyExists",
    existId,
    description = Opt.some("duplicate detected"),
    extras = Opt.some(toRaw(%*{"server": "info"})),
  )
  doAssert se.kind == setAlreadyExists
  doAssert se.existingId == existId
  doAssert se.description.isSome
  doAssert se.description.get() == "duplicate detected"
  doAssert se.extras.isSome

# --- Phase 4: Error constructor mutation resistance ---

testCase transportErrorEmptyMessage:
  ## Empty message string is valid — no restriction on message content.
  let te = transportError(tekNetwork, "")
  assertEq te.message, ""

testCase setErrorAlreadyExistsMaxLengthId:
  ## alreadyExists with maximum-length Id (255 bytes).
  let id = parseId("A".repeat(255)).get()
  let se = setErrorAlreadyExists("alreadyExists", id)
  assertEq se.kind, setAlreadyExists
  assertEq se.existingId, id

testCase requestErrorLimitFieldNonLimitType:
  ## Limit field populated for a non-retLimit error type.
  let re =
    requestError("urn:ietf:params:jmap:error:notJSON", limit = Opt.some("maxSize"))
  assertEq re.kind, retNotJson
  assertSome re.limit

testCase clientErrorMessageAllNone:
  ## When all optional fields are None, message falls back to rawType.
  let re = requestError("urn:ietf:params:jmap:error:notJSON")
  let ce = jmapRequest(re)
  assertEq message(ce), "urn:ietf:params:jmap:error:notJSON"

testCase httpStatusErrorLargeStatus:
  ## Very large or unusual HTTP status codes.
  let te = httpStatusError(999, "unusual")
  assertEq te.httpStatus, 999
  let te0 = httpStatusError(0, "zero status")
  assertEq te0.httpStatus, 0

# --- Phase 2: Error constructor zero-coverage gaps ---

testCase clientErrorFromTransport:
  ## jmapTransport(te) lifts a transport error onto the JmapError rail.
  let te = transportError(tekNetwork, "connection refused")
  let ce = jmapTransport(te)
  doAssert ce.kind == jeTransport
  doAssert ce.transport.kind == tekNetwork
  doAssert ce.transport.message == "connection refused"

testCase clientErrorFromRequest:
  ## jmapRequest(re) lifts a request error onto the JmapError rail.
  let re = requestError("urn:ietf:params:jmap:error:notJSON")
  let ce = jmapRequest(re)
  doAssert ce.kind == jeRequest
  doAssert ce.request.kind == retNotJson

testCase transportErrorAllKindsNetwork:
  ## transportError with tekNetwork variant.
  let e = transportError(tekNetwork, "host unreachable")
  doAssert e.kind == tekNetwork
  doAssert e.detail == "host unreachable"
  doAssert e.message == "host unreachable"

testCase transportErrorAllKindsTls:
  ## transportError with tekTls variant.
  let e = transportError(tekTls, "handshake failed")
  doAssert e.kind == tekTls
  doAssert e.detail == "handshake failed"
  doAssert e.message == "handshake failed"

testCase transportErrorAllKindsTimeout:
  ## transportError with tekTimeout variant.
  let e = transportError(tekTimeout, "request timed out after 30s")
  doAssert e.kind == tekTimeout
  doAssert e.detail == "request timed out after 30s"
  doAssert e.message == "request timed out after 30s"

testCase transportErrorAllKindsHttpStatus:
  ## httpStatusError constructs a tekHttpStatus variant.
  let e = httpStatusError(503, "Service Unavailable")
  doAssert e.kind == tekHttpStatus
  doAssert e.httpStatus == 503
  doAssert e.detail == "Service Unavailable"
  doAssert e.message == "HTTP 503: Service Unavailable"

testCase httpStatusErrorFieldAccess:
  ## httpStatusError provides access to httpStatus, detail, and message().
  let e = httpStatusError(429, "Too Many Requests")
  assertEq e.kind, tekHttpStatus
  assertEq e.httpStatus, 429
  assertEq e.detail, "Too Many Requests"
  assertEq e.message, "HTTP 429: Too Many Requests"

testCase messageClientErrorTransportPath:
  ## message(ClientError) for jeTransport returns transport.msg.
  let ce = jmapTransport(transportError(tekTls, "expired certificate"))
  assertEq message(ce), "expired certificate"

testCase messageClientErrorRequestWithDetail:
  ## message(ClientError) for jeRequest prefers detail over title.
  let re = requestError(
    "urn:ietf:params:jmap:error:limit",
    title = Opt.some("Limit"),
    detail = Opt.some("Too many objects in request"),
  )
  let ce = jmapRequest(re)
  assertEq message(ce), "Too many objects in request"

testCase messageClientErrorRequestWithTitleOnly:
  ## message(ClientError) for jeRequest uses title when detail is absent.
  let re = requestError(
    "urn:ietf:params:jmap:error:notRequest", title = Opt.some("Not a JMAP Request")
  )
  let ce = jmapRequest(re)
  assertEq message(ce), "Not a JMAP Request"

testCase messageClientErrorRequestRawTypeFallback:
  ## message(ClientError) for jeRequest falls back to rawType.
  let re = requestError("urn:ietf:params:jmap:error:unknownCapability")
  let ce = jmapRequest(re)
  assertEq message(ce), "urn:ietf:params:jmap:error:unknownCapability"

# --- Phase 3: SetError empty rawType ---

testCase setErrorEmptyRawType:
  ## setError with empty rawType — still constructs, rawType preserved.
  let se = setError("")
  doAssert se.rawType == ""
  doAssert se.kind == setUnknown
