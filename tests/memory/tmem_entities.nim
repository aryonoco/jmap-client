# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  matrix: "-d:useMalloc"
"""

## The entity readers stay inside the budget on what real servers send: a
## smart constructor that allocates something its reader did not charge
## shows here as requested memory beyond the peak charge.

import std/strutils

import jmap_client/internal/types/session

import ./mbounded
import ../mtestblock

testCase capturedSessions:
  const fixtures = [
    staticRead("../testdata/captured/session-stalwart.json"),
    staticRead("../testdata/captured/session-james.json"),
    staticRead("../testdata/captured/session-cyrus.json"),
    staticRead("../testdata/captured/bob-session-stalwart.json"),
    staticRead("../testdata/captured/bob-session-james.json"),
    staticRead("../testdata/captured/bob-session-cyrus.json"),
  ]
  for text in fixtures:
    assertBounded(Session, text, defaultLimits())

func manyVariables(count: int): string =
  ## A session whose download template names ``count`` variables beside the
  ## four RFC 8620 §2 requires: what the template's parse allocates is then
  ## most of what the session holds, so an uncharged allocation shows.
  var extra = ""
  for i in 0 ..< count:
    extra.add "{v" & $i & "}"
  const fixture = staticRead("../testdata/captured/session-james.json")
  const marker = "{name}"
  let at = fixture.find(marker)
  doAssert at >= 0
  fixture[0 ..< at + marker.len] & extra & fixture[at + marker.len .. ^1]

testCase templateHeavySession:
  assertBounded(Session, manyVariables(5_000), defaultLimits())
