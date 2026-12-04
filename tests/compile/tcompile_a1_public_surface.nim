# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Compile-only smoke test for the A1 closed-set public surface. Every
## core L1/L2/L3/L4 symbol that is part of the public contract must be
## reachable through a single ``import jmap_client``. A compile failure
## here is the canonical signal that A1's re-export cascade
## ``jmap_client.nim`` -> ``types``/``serialisation``/``protocol``/
## ``client``/``mail`` -> ``internal/<layer>/<leaf>`` is broken.

import jmap_client

static:
  # --- L1: identifiers + primitives + smart constructors ---
  doAssert declared(AccountId)
  doAssert declared(Id)
  doAssert declared(BlobId)
  doAssert declared(JmapState)
  doAssert declared(MethodCallId)
  doAssert declared(CreationId)
  doAssert declared(parseAccountId)
  doAssert declared(parseId)
  doAssert declared(parseUnsignedInt)

  # --- L1: capabilities + session ---
  doAssert declared(CapabilityKind)
  doAssert declared(CoreCapabilities)
  doAssert declared(Session)
  doAssert declared(Account)

  # --- L1: envelope (reference surface) + framework + errors ---
  # Invocation / Request / Response / ResultReference are hub-internal after
  # A30b (audited in tcompile_a30_envelope_hub_surface.nim); the public
  # envelope surface is the ``Referencable`` carrier and its ``direct``
  # constructor.
  doAssert declared(Referencable)
  doAssert declared(direct)
  doAssert declared(Filter)
  doAssert declared(Comparator)
  doAssert declared(SortDirection)
  doAssert declared(sdServerDefault)
  doAssert declared(sdAscending)
  doAssert declared(sdDescending)
  doAssert declared(JmapError)
  doAssert declared(TransportError)
  doAssert declared(RequestError)
  doAssert declared(MethodError)
  doAssert declared(SetError)
  doAssert declared(JmapResult)

  # --- L2: the send-side toJson is reachable; nothing that decodes is ---
  doAssert declared(toJson)
  doAssert not declared(fromJson)

  # --- L3: builder + dispatch (headline API) ---
  doAssert declared(RequestBuilder)
  doAssert declared(ResponseHandle)
  doAssert declared(GetResponse)
  doAssert declared(SetResponse)
  doAssert declared(QueryResponse)
  doAssert declared(ChangesResponse)
  # P19 send-side JsonNode exceptions
  doAssert declared(addEcho)
  doAssert declared(addCapabilityInvocation)
  # Per-entity typed builders (A5)
  doAssert declared(addMailboxGet)
  doAssert declared(addMailboxSet)
  doAssert declared(addMailboxQuery)
  doAssert declared(addMailboxQueryChanges)
  doAssert declared(addMailboxChanges)
  doAssert declared(addEmailGet)
  doAssert declared(addEmailSet)
  doAssert declared(addEmailQuery)
  doAssert declared(addEmailQueryChanges)
  doAssert declared(addEmailChanges)
  doAssert declared(addEmailCopy)
  doAssert declared(addThreadGet)
  doAssert declared(addThreadChanges)
  doAssert declared(addIdentityGet)
  doAssert declared(addIdentityChanges)
  doAssert declared(addIdentitySet)
  # Generic builders are hub-private under A5 — filtered from
  # ``import jmap_client``.
  doAssert not declared(addGet)
  doAssert not declared(addSet)
  doAssert not declared(addQuery)
  doAssert not declared(addQueryChanges)
  doAssert not declared(addChanges)
  doAssert not declared(addCopy)

  # --- L4: client transport ---
  doAssert declared(JmapClient)
  # A6 lifecycle: ``newBuilder`` is the blessed entry point for application
  # developers; ``freeze`` returns the sealed ``BuiltRequest`` that ``send``
  # consumes; ``DispatchedResponse`` is the sealed artifact returned by
  # ``send``. ``get`` / ``getBoth`` return ``MethodOutcome`` on the ok branch
  # (method errors are data) over the single ``JmapError`` rail.
  doAssert declared(newBuilder)
  doAssert declared(freeze)
  doAssert declared(BuiltRequest)
  doAssert declared(BuilderId)
  doAssert declared(DispatchedResponse)
  doAssert declared(JmapErrorKind)
  doAssert declared(MethodOutcome)
  doAssert declared(MethodOutcomeKind)
  doAssert declared(SessionFault)
  doAssert declared(Misuse)
  doAssert declared(ProtocolFault)
  # Factories of the sealed types are hub-private (A6 P5/P8) — application
  # developers must use the lifecycle, not raw construction.
  doAssert not declared(initRequestBuilder)
  doAssert not declared(initResponseHandle)
  doAssert not declared(initNameBoundHandle)
  doAssert not declared(initDispatchedResponse)
  doAssert not declared(initBuilderId)
  doAssert not declared(build) # replaced by freeze

# Runtime anchor pins the import against UnusedImport warnings.
doAssert $mnCoreEcho == "Core/echo"
