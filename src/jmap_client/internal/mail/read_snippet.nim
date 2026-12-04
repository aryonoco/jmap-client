# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Reader of a search snippet (RFC 8621 §5).

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../serialisation/read_core
import ../serialisation/read_primitives
import ./snippet

{.pragma: rd, raises: [IOError, JmapReadError].}

proc readValue*(r: var JmapReader, v: var SearchSnippet) {.rd.} =
  ## A snippet: ``emailId`` is required; ``subject`` and ``preview`` are
  ## ``null`` when that part held no match.
  r.readRecord(v)

template expectedKind*(T: type SearchSnippet): JsonKind =
  ## An object.
  discard $T
  jkObject
