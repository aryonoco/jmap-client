# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The octet range of one JSON value inside a body (Layer 1). Not re-exported
## by the hub: only the decoder and the dispatch handles hold spans.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

type Span* = object
  ## Octets ``[a, b)`` of one JSON value. Plain data with no invariant of its
  ## own; the scanner that produces it guarantees ``0 <= a <= b <= body.len``.
  a*, b*: int
