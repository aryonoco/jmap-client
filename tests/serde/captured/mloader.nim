# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Compile-time fixture loader for the captured-payload replay suite.
##
## ``staticRead`` resolves its path argument relative to the calling
## module file. The path ``../../testdata/captured/<name>.json`` lands
## at ``tests/testdata/captured/<name>.json`` so missing fixtures fail
## the megatest with a clear compile-time error rather than a runtime
## file-not-found, and the test binary's working directory is irrelevant.
## ``testdata`` is testament's hardcoded "non-category" directory, so
## the JSON files sit there without confusing ``just test`` enumeration.

{.push raises: [].}

import std/json

# Captured-payload tests reach the L2 serde surface (Response.fromJson,
# GetResponse[T].fromJson via mixin chain, etc.) directly. Re-export the
# shared test-side L2 aggregator so each captured test can stay focused
# on its fixture-replay assertion.
import ../../m_l2_serde
export m_l2_serde
import ../../mdecode
export mdecode

template loadCapturedFixture*(name: static string): JsonNode =
  ## Embeds ``tests/testdata/captured/<name>.json`` at compile time and
  ## returns it as a parsed ``JsonNode``. Missing fixtures fail at
  ## ``staticRead`` (compile error), not at test runtime. The two
  ## ``const`` bindings are required so the path concatenation and
  ## file read both occur in a compile-time context — ``parseJson``
  ## then runs at test runtime over the embedded literal.
  const path = "../../testdata/captured/" & name & ".json"
  const data = staticRead(path)
  parseJson(data)

template loadCapturedText*(name: static string): string =
  ## Embeds ``tests/testdata/captured/<name>.json`` at compile time and
  ## returns its text octet for octet, for the typed decoder.
  const path = "../../testdata/captured/" & name & ".json"
  const data = staticRead(path)
  data

template forEachCapturedServer*(baseName: static string, fixture, body: untyped) =
  ## Loads ``<baseName>-stalwart.json``, ``<baseName>-james.json``, and
  ## ``<baseName>-cyrus.json`` in sequence and runs ``body`` once per
  ## server. Three static-read paths are emitted at compile time —
  ## missing fixtures fail at build, not at runtime. Post-Phase-L every
  ## live test produces a fixture per configured target (Cat-B success
  ## arms and typed-error arms both emit a wire response that mcapture
  ## records), so every captured-replay site has all three arms.
  block:
    let fixture {.inject.} = loadCapturedFixture(baseName & "-stalwart")
    body
  block:
    let fixture {.inject.} = loadCapturedFixture(baseName & "-james")
    body
  block:
    let fixture {.inject.} = loadCapturedFixture(baseName & "-cyrus")
    body

template forEachCapturedServer*(baseName: static string, fixture, text, body: untyped) =
  ## As above, with ``text`` bound to the fixture's octets as well, for a
  ## body the typed decoder reads whole.
  block:
    let fixture {.inject, used.} = loadCapturedFixture(baseName & "-stalwart")
    let text {.inject, used.} = loadCapturedText(baseName & "-stalwart")
    body
  block:
    let fixture {.inject, used.} = loadCapturedFixture(baseName & "-james")
    let text {.inject, used.} = loadCapturedText(baseName & "-james")
    body
  block:
    let fixture {.inject, used.} = loadCapturedFixture(baseName & "-cyrus")
    let text {.inject, used.} = loadCapturedText(baseName & "-cyrus")
    body
