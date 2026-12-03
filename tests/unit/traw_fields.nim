# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## What the library receives but does not recognise is kept as ``RawJson``
## text, never as a ``JsonNode``: nothing the decoder returns may reach a
## ``std/json`` value.

{.push raises: [].}

import std/json

import jmap_client
import jmap_client/internal/serialisation/serde_errors
import jmap_client/internal/types/capabilities

import ../mtestblock
import ../mdecode

testCase fieldTypes:
  doAssert default(MethodError).extras is Opt[RawJson]
  doAssert default(RequestError).extras is Opt[RawJson]
  doAssert default(SetError).extras is Opt[RawJson]
  doAssert default(ServerCapability).asRawData() is Opt[RawJson]
  doAssert default(AccountCapabilityEntry).asRawData() is Opt[RawJson]

testCase extrasKeepUnknownMembers:
  let e = MethodError
    .fromJson(%*{"type": "serverFail", "x-vendor": {"a": [1, 2]}, "n": 7})
    .get()
  doAssert parseJson(e.extras.get().text) == %*{"x-vendor": {"a": [1, 2]}, "n": 7}

testCase noExtrasIsNone:
  doAssert MethodError.fromWire(%*{"type": "serverFail"}).get().extras.isNone

testCase vendorCapabilityKeepsItsOctets:
  let cap = ServerCapability
    .fromWireText("https://vendor.example/ext", """{ "limit" : 5, }""")
    .get()
  doAssert cap.asRawData().get().text == """{ "limit" : 5, }"""

testCase vendorCapabilityKeepsItsData:
  let cap =
    ServerCapability.fromWire("https://vendor.example/ext", %*{"limit": 5}).get()
  doAssert parseJson(cap.asRawData().get().text) == %*{"limit": 5}

testCase vendorCapabilityWithoutDataIsEmptyObject:
  # No wire form carries a capability without data, so the ``{}`` default is
  # the constructor's alone.
  let cap = parseServerCapability(
      "https://vendor.example/ext", Opt.none(CoreCapabilities), Opt.none(RawJson)
    )
    .get()
  doAssert cap.asRawData().get().text == "{}"
