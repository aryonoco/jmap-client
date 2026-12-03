# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Root of the test flavour, ``libjmap_client_test``: the whole library
## plus a few ``jmap_test_*`` exports that let a C test see inside the
## runtime. It is built beside the shipped library and never shipped, so
## the observers live here and not in ``src/``, where H18 requires every
## export to be in the header.
##
## Like the runtime file, an observer must work with no Nim runtime: the
## first thing a test asks is what happened before any call.

import jmap_client
import jmap_client/internal/runtime

# Re-exported only because the compiler rejects an import nothing uses; the
# import itself is what pulls every ``jmap_*`` export into this build.
export jmap_client

{.push raises: [].}

proc jmcInitCount(): cint {.importc: "jmc_init_count", cdecl.}
  ## The runtime file's count of initialiser runs; an atomic read.

proc jmapTestInitCount(): cint {.
    exportc: "jmap_test_init_count", dynlib, cdecl, raises: []
.} =
  ## How many times the runtime's start has run. Reads an atomic in the
  ## runtime file; never starts the runtime.
  jmcInitCount()

proc jmapTestForceDefect() {.
    exportc: "jmap_test_force_defect", dynlib, cdecl, raises: []
.} =
  ## Starts the runtime, then raises an IndexDefect. The seq is empty, so
  ## it owns no heap block: with allocation failing, the first allocation
  ## to fail is the Defect's own.
  discard enterLibrary()
  let empty = newSeq[int]()
  discard empty[empty.len]

proc descend(depth: int, parent: ptr int): int {.noinline.} =
  ## One Nim frame per level. The callee is handed the address of this
  ## frame's local, so the frame must outlive the call and the C compiler
  ## cannot turn the recursion into a loop. The outermost call has no
  ## parent.
  let here = (if parent.isNil: 1 else: parent[] + 1)
  if depth <= 1:
    here
  else:
    descend(depth - 1, addr here)

proc jmapTestRecurse(
    depth: cint
): cint {.exportc: "jmap_test_recurse", dynlib, cdecl, raises: [].} =
  ## Starts the runtime, then makes ``depth`` nested Nim calls and
  ## returns how many it made.
  discard enterLibrary()
  if depth < 1:
    cint(0)
  else:
    cint(descend(int(depth), nil))
