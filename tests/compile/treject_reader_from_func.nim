discard """
  action: "reject"
  errormsg: "side effects"
"""

# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Purity control: a reader is a ``proc``, so a ``func`` that calls one
## directly does not compile. The only pure way in is a door.

import jmap_client/internal/serialisation/read_core

func bad(r: var JmapReader, s: var string) {.raises: [IOError, JmapReadError].} =
  ## Must not compile: a reader has side effects.
  readValue(r, s)

var r = default(JmapReader)
var s = ""
bad(r, s)
