# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Extended Mailbox/changes response (RFC 8621 §2.2). Composes the
## standard ``ChangesResponse[Mailbox]`` with the Mailbox-specific
## ``updatedProperties`` extension field. The standard change fields are
## read directly through the public ``base`` (``r.base.created`` etc.) —
## one source of truth, no per-field forwarders to drift from it.
##
## Extracted into its own leaf module so ``mail_entities.nim`` can declare
## ``changesResponseType(Mailbox) = MailboxChangesResponse`` without
## creating an import cycle with ``mail_builders.nim`` (which now imports
## this leaf for its ``addMailboxChanges`` wrapper).

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ../types
import ../protocol/methods
import ./mailbox

{.push ruleOff: "objects".}

type MailboxChangesResponse* = object
  ## Extended Foo/changes response for Mailbox (RFC 8621 §2.2). Composes
  ## the standard ``ChangesResponse[Mailbox]`` with the Mailbox-specific
  ## ``updatedProperties`` extension field.
  base*: ChangesResponse[Mailbox]
  updatedProperties*: Opt[seq[string]]

{.pop.}
