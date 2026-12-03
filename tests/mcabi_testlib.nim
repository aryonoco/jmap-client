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
