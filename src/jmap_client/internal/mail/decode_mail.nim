# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The door to the typed reader for mail (Layer 2): the generic doors of
## ``decode``, re-exported with the readers of the RFC 8621 types. A generic
## door resolves the reader of ``T`` where it is instantiated, so a module
## that decodes a mail type imports this one.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ../serialisation/decode
import ./read_addresses
import ./read_headers
import ./read_keyword
import ./read_mailbox
import ./read_thread
import ./read_identity
import ./read_vacation
import ./read_snippet
import ./read_body
import ./read_email
import ./read_submission_envelope
import ./read_submission_status
import ./read_email_submission

export
  decode, read_addresses, read_headers, read_keyword, read_mailbox, read_thread,
  read_identity, read_vacation, read_snippet, read_body, read_email,
  read_submission_envelope, read_submission_status, read_email_submission
