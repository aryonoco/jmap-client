# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## H24 probe — the module ``just lint-one-results`` compiles.
##
## It imports every decode dependency the library pins and uses one
## symbol of each, so the compile pulls in each package's ``results``
## import. Nim drops a repeated ``--path`` and lets the last new one win,
## so a stray copy of ``results`` on the search path silently replaces
## the pinned fork. The recipe lists the files the compiler processed and
## passes only when exactly one ``results.nim`` is among them and it
## comes from the nimble package the lock installed.

import results
import serialization
import json_serialization
import faststreams/inputs

let probeResult = Result[int, string].ok(1)
let probeError = newException(SerializationError, "probe")
let probeFlags = {JsonReaderFlag.allowUnknownFields}
let probeStream = memoryInput("{}")

doAssert probeResult.isOk
doAssert probeError.msg.len > 0
doAssert JsonReaderFlag.allowUnknownFields in probeFlags
doAssert probeStream.readable
