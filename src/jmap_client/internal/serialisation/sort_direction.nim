# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The sort direction as RFC 8620 §5.5 ``isAscending`` sends it (Layer 2).
## Apart from the tree helpers and free of ``std/json``, so both the tree
## decoders and the typed readers translate it the one way.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import results

import ../types/framework

func sortDirectionFromWire*(ascending: Opt[bool]): SortDirection =
  ## An absent ``isAscending`` is the server's default; ``true`` and
  ## ``false`` are the two directions. Whether a value of the wrong kind
  ## reads as absent is the caller's to decide.
  for v in ascending:
    return (if v: sdAscending else: sdDescending)
  sdServerDefault
