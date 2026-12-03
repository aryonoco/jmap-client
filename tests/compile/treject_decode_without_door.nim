discard """
  action: "reject"
  errormsg: "side effects"
"""

# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Purity control: the decode written out without ``JmapJson.decode``, a
## reader built over a memory stream and read inside a ``func``, does not
## compile. The library's own ``noSideEffect`` block is the only door.

import results

import jmap_client/internal/serialisation/read_core
import jmap_client/internal/types/limits

func direct(body: string): Result[int64, string] =
  ## Must not compile: only ``decode`` hides the stream's effects.
  try:
    let stream = unsafeMemoryInput(body)
    var reader = JmapReader.init(
      stream, ReadContext(limits: defaultLimits(), budget: 1_000, baseOffset: 0)
    )
    var v = 0'i64
    reader.readValue(v)
    ok(v)
  except SerializationError as e:
    err(e.msg)
  except IOError as e:
    err(e.msg)

discard direct("1")
