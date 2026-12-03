# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Re-export hub for all Layer 1 modules. Import this single module to access
## the complete domain type vocabulary.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import results

import ./types/validation
import ./types/primitives
import ./types/identifiers
import ./types/collation
import ./types/submission_atoms
import ./types/capabilities
import ./types/account_capability_schemas
import ./types/methods_enum
import ./types/session
import ./types/envelope
import ./types/framework
import ./types/errors
import ./types/field_echo
import ./types/credential
import ./types/session_endpoint
import ./types/limits
import ./types/raw_json
import ./types/wire_containers

export results
# ``TokenViolation`` (with its members) and the ``detect*`` token validators are
# internal construction primitives — every public smart constructor projects them
# to ``ValidationError`` at its boundary — so they are filtered from the public
# surface; ``ValidationError`` is the sole consumer-facing construction rail.
export validation except
  validationError, toValidationError, TokenViolation, tvEmpty, tvLengthOutOfRange,
  tvControlChars, tvNonPrintableAscii, tvForbiddenChar, tvNotBase64Url,
  tvCreationIdPrefix, detectNonEmpty, detectLenientToken, detectNonControlString,
  detectStrictBase64UrlToken, detectStrictPrintableToken, detectNonEmptyNoPrefix
export primitives except parseFromString
export identifiers except initBuilderId
export collation
# ``submissionExtensionMapFromOwned`` is the decoder's constructor: it hands
# over a map it allocated and charged.
export submission_atoms except submissionExtensionMapFromOwned
export capabilities except parseServerCapability, parseCoreCapabilities
export account_capability_schemas except
  parseAccountCapabilityEntry, parseMailAccountCapabilities,
  parseSubmissionAccountCapabilities
export methods_enum
export session except parseSession, parseAccount
export envelope except
  Invocation, Request, Response, ResponseInvocation, ResultReference, ReferencableKind,
  methodCallId, name, argumentsSpan, parseResponseInvocation, body, argumentsText,
  arguments, rawName, initInvocation, parseInvocation, `using`, methodCalls, createdIds,
  initRequest, parseRequest, methodResponses, sessionState, initResponse, path, rawPath,
  resultOf, initResultReference, parseResultReference, kind, asDirect, asReference,
  referenceTo
export framework
export errors except
  requestError, methodError, setError, setErrorInvalidProperties, setErrorAlreadyExists,
  setErrorBlobNotFound, setErrorInvalidEmail, setErrorTooManyRecipients,
  setErrorInvalidRecipients, setErrorTooLarge
export field_echo
export credential except authorizationHeaderValue
export session_endpoint except asDirectUrl, asDiscoveryDomain
export limits
# ``parseRawJson`` and ``rawEmptyObject`` are the decoder's constructors;
# consumers only read raw text.
export raw_json except parseRawJson, rawEmptyObject
# The octet functions and the owned constructors are the decoder's: it charges
# its budget by the first and hands over a sequence it allocated by the second.
export wire_containers except
  wireMapOctets, wireMapFromOwned, wireSetOctets, wireSetFromOwned
