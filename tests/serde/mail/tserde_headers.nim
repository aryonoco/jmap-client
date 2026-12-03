# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Serde tests for header sub-types (scenarios 8–9, 11a–11f, 30–52, 52a–52c).

import std/json

import jmap_client/internal/mail/headers
import jmap_client/internal/mail/serde_headers
import jmap_client/internal/mail/addresses
import jmap_client/internal/types/validation
import jmap_client/internal/types/primitives

import ../../massertions
import ../../mtestblock

# ============= A. EmailHeader toJson (scenario 8) =============

testCase emailHeaderToJson: # scenario 8
  let eh = parseEmailHeader("From", "joe@example.com").get()
  let node = eh.toJson()
  assertJsonFieldEq node, "name", %"From"
  assertJsonFieldEq node, "value", %"joe@example.com"

# ============= B. EmailHeader round-trip (scenario 9) =============

testCase emailHeaderRoundTrip: # scenario 9
  let original = parseEmailHeader("From", "joe@example.com").get()
  let roundTripped = EmailHeader.fromWire(original.toJson()).get()
  assertEq roundTripped.name, original.name
  assertEq roundTripped.value, original.value

# ============= C. EmailHeader fromJson edge cases (scenarios 11a–11f) =============

testCase fromJsonNonObject: # scenario 11a
  assertErr EmailHeader.fromWire(%*[1, 2, 3])

testCase fromJsonAbsentName: # scenario 11b
  assertErr EmailHeader.fromWire(%*{"value": "test"})

testCase fromJsonNullName: # scenario 11c
  assertErr EmailHeader.fromWire(%*{"name": nil, "value": "test"})

testCase fromJsonWrongKindName: # scenario 11d
  assertErr EmailHeader.fromWire(%*{"name": 42, "value": "test"})

testCase fromJsonAbsentValue: # scenario 11e
  assertErr EmailHeader.fromWire(%*{"name": "From"})

testCase fromJsonNullValue: # scenario 11f
  assertErr EmailHeader.fromWire(%*{"name": "From", "value": nil})

# ============= D. parseHeaderValue — all forms (scenarios 30–39) =============

testCase parseHfRaw: # scenario 30
  let res = HeaderValue.fromWire(hfRaw, %"raw header content")
  assertOk res
  assertSomeEq res.get().rawValue, "raw header content"

testCase parseHfText: # scenario 31
  let res = HeaderValue.fromWire(hfText, %"text header content")
  assertOk res
  assertSomeEq res.get().textValue, "text header content"

testCase parseHfAddresses: # scenario 32
  let node = %*[{"name": "Joe", "email": "joe@example.com"}]
  let res = HeaderValue.fromWire(hfAddresses, node)
  assertOk res
  assertSome res.get().addresses
  assertLen res.get().addresses.get(), 1
  assertEq res.get().addresses.get()[0].email, "joe@example.com"

testCase parseHfGroupedAddresses: # scenario 33
  let node =
    %*[{"name": "Team", "addresses": [{"name": "Joe", "email": "joe@example.com"}]}]
  let res = HeaderValue.fromWire(hfGroupedAddresses, node)
  assertOk res
  assertSome res.get().groups
  assertLen res.get().groups.get(), 1
  assertSomeEq res.get().groups.get()[0].name, "Team"

testCase parseHfMessageIds: # scenario 34
  let node = %*["<msg1@example.com>", "<msg2@example.com>"]
  let res = HeaderValue.fromWire(hfMessageIds, node)
  assertOk res
  assertSome res.get().messageIds
  assertLen res.get().messageIds.get(), 2

testCase parseHfMessageIdsNull: # scenario 35
  let res = HeaderValue.fromWire(hfMessageIds, newJNull())
  assertOk res
  assertNone res.get().messageIds

testCase parseHfDate: # scenario 36
  let res = HeaderValue.fromWire(hfDate, %"2023-01-15T12:00:00Z")
  assertOk res
  assertSome res.get().date

testCase parseHfDateNull: # scenario 37
  let res = HeaderValue.fromWire(hfDate, newJNull())
  assertOk res
  assertNone res.get().date

testCase parseHfUrls: # scenario 38
  let node = %*["https://example.com/unsub", "https://example.com/help"]
  let res = HeaderValue.fromWire(hfUrls, node)
  assertOk res
  assertSome res.get().urls
  assertLen res.get().urls.get(), 2

testCase parseHfUrlsNull: # scenario 39
  let res = HeaderValue.fromWire(hfUrls, newJNull())
  assertOk res
  assertNone res.get().urls

# ============= E. Wrong JSON kinds (scenarios 40–41, 51–52) =============
# Every form is optional on the wire, so a value of the wrong JSON kind reads
# as none, as ``null`` does (spec §5.4); the tree decoder refused it.

func holdsNone(v: HeaderValue): bool =
  ## Whether the value of any form is none.
  case v.form
  of hfRaw: v.rawValue.isNone
  of hfText: v.textValue.isNone
  of hfAddresses: v.addresses.isNone
  of hfGroupedAddresses: v.groups.isNone
  of hfMessageIds: v.messageIds.isNone
  of hfDate: v.date.isNone
  of hfUrls: v.urls.isNone

proc assertReadsAsNone(form: HeaderForm, node: JsonNode) =
  ## ``node`` read as ``form`` is that form's none.
  let res = HeaderValue.fromWire(form, node)
  assertOk res
  doAssert res.get().form == form
  doAssert res.get().holdsNone, $form & " " & $node

testCase wrongKindHfRaw: # scenario 40
  assertReadsAsNone(hfRaw, %42)

testCase wrongKindHfAddresses: # scenario 41
  assertReadsAsNone(hfAddresses, %"not an array")

testCase wrongKindRemainingForms: # scenario 51
  assertReadsAsNone(hfText, %42)
  assertReadsAsNone(hfGroupedAddresses, %"not an array")
  assertReadsAsNone(hfMessageIds, %*{"not": "array"})
  assertReadsAsNone(hfDate, %*[1, 2])
  assertReadsAsNone(hfUrls, %*{"not": "array"})

testCase nullForSingleInstanceForm: # scenario 52
  # RFC 8621 §4.1.3: an absent single-instance header is returned as null, so
  # all four single-instance forms must accept null and yield Opt.none — they
  # no longer reject it. (Detailed none-value checks live in
  # ``tserde_header_null.nim``.)
  for form in [hfRaw, hfText, hfAddresses, hfGroupedAddresses]:
    assertOk HeaderValue.fromWire(form, newJNull())

# ============= F. HeaderValue toJson (scenario 42) =============

testCase headerValueToJsonAllForms: # scenario 42
  # hfRaw
  let rawVal = HeaderValue(form: hfRaw, rawValue: Opt.some("raw content"))
  assertEq rawVal.toJson(), %"raw content"

  # hfText
  let textVal = HeaderValue(form: hfText, textValue: Opt.some("text content"))
  assertEq textVal.toJson(), %"text content"

  # hfAddresses
  let ea = parseEmailAddress("joe@example.com", Opt.some("Joe")).get()
  let addrVal = HeaderValue(form: hfAddresses, addresses: Opt.some(@[ea]))
  let addrJson = addrVal.toJson()
  doAssert addrJson.kind == JArray
  assertLen addrJson.getElems(), 1

  # hfGroupedAddresses
  let group = EmailAddressGroup(name: Opt.some("Team"), addresses: @[ea])
  let groupVal = HeaderValue(form: hfGroupedAddresses, groups: Opt.some(@[group]))
  let groupJson = groupVal.toJson()
  doAssert groupJson.kind == JArray
  assertLen groupJson.getElems(), 1

  # hfMessageIds — Some
  let msgVal =
    HeaderValue(form: hfMessageIds, messageIds: Opt.some(@["<msg@example.com>"]))
  let msgJson = msgVal.toJson()
  doAssert msgJson.kind == JArray
  assertLen msgJson.getElems(), 1

  # hfDate — Some
  let d = parseDate("2023-01-15T12:00:00Z").get()
  let dateVal = HeaderValue(form: hfDate, date: Opt.some(d))
  let dateJson = dateVal.toJson()
  doAssert dateJson.kind == JString

  # hfUrls — Some
  let urlVal = HeaderValue(form: hfUrls, urls: Opt.some(@["https://example.com"]))
  let urlJson = urlVal.toJson()
  doAssert urlJson.kind == JArray
  assertLen urlJson.getElems(), 1

# ============= G. Round-trips (scenarios 43–44) =============

testCase headerValueRoundTrip: # scenario 43
  # hfRaw
  let rawOrig = HeaderValue(form: hfRaw, rawValue: Opt.some("test"))
  let rawRT = HeaderValue.fromWire(hfRaw, rawOrig.toJson()).get()
  assertSomeEq rawRT.rawValue, "test"

  # hfText
  let textOrig = HeaderValue(form: hfText, textValue: Opt.some("test text"))
  let textRT = HeaderValue.fromWire(hfText, textOrig.toJson()).get()
  assertSomeEq textRT.textValue, "test text"

  # hfAddresses
  let ea = parseEmailAddress("joe@example.com", Opt.some("Joe")).get()
  let addrOrig = HeaderValue(form: hfAddresses, addresses: Opt.some(@[ea]))
  let addrRT = HeaderValue.fromWire(hfAddresses, addrOrig.toJson()).get()
  assertSome addrRT.addresses
  assertLen addrRT.addresses.get(), 1
  assertEq addrRT.addresses.get()[0].email, "joe@example.com"

  # hfGroupedAddresses
  let group = EmailAddressGroup(name: Opt.some("Team"), addresses: @[ea])
  let groupOrig = HeaderValue(form: hfGroupedAddresses, groups: Opt.some(@[group]))
  let groupRT = HeaderValue.fromWire(hfGroupedAddresses, groupOrig.toJson()).get()
  assertSome groupRT.groups
  assertLen groupRT.groups.get(), 1

  # hfMessageIds — Some
  let msgOrig = HeaderValue(form: hfMessageIds, messageIds: Opt.some(@["<msg@ex.com>"]))
  let msgRT = HeaderValue.fromWire(hfMessageIds, msgOrig.toJson()).get()
  assertSomeEq msgRT.messageIds, @["<msg@ex.com>"]

  # hfMessageIds — None
  let msgNone = HeaderValue(form: hfMessageIds, messageIds: Opt.none(seq[string]))
  let msgNoneRT = HeaderValue.fromWire(hfMessageIds, msgNone.toJson()).get()
  assertNone msgNoneRT.messageIds

  # hfDate — Some
  let d = parseDate("2023-01-15T12:00:00Z").get()
  let dateOrig = HeaderValue(form: hfDate, date: Opt.some(d))
  let dateRT = HeaderValue.fromWire(hfDate, dateOrig.toJson()).get()
  assertSomeEq dateRT.date, d

  # hfUrls — Some
  let urlOrig = HeaderValue(form: hfUrls, urls: Opt.some(@["https://example.com"]))
  let urlRT = HeaderValue.fromWire(hfUrls, urlOrig.toJson()).get()
  assertSomeEq urlRT.urls, @["https://example.com"]

  # hfUrls — None
  let urlNone = HeaderValue(form: hfUrls, urls: Opt.none(seq[string]))
  let urlNoneRT = HeaderValue.fromWire(hfUrls, urlNone.toJson()).get()
  assertNone urlNoneRT.urls

testCase headerValueDateNoneToJson: # scenario 44
  let dateNone = HeaderValue(form: hfDate, date: Opt.none(Date))
  let node = dateNone.toJson()
  doAssert node.kind == JNull

# ============= H. Empty arrays (scenarios 45–48) =============

testCase emptyAddressesArray: # scenario 45
  let res = HeaderValue.fromWire(hfAddresses, %*[])
  assertOk res
  assertSome res.get().addresses
  assertLen res.get().addresses.get(), 0

testCase emptyGroupsArray: # scenario 46
  let res = HeaderValue.fromWire(hfGroupedAddresses, %*[])
  assertOk res
  assertSome res.get().groups
  assertLen res.get().groups.get(), 0

testCase emptyMessageIdsArray: # scenario 47
  let res = HeaderValue.fromWire(hfMessageIds, %*[])
  assertOk res
  assertSomeEq res.get().messageIds, newSeq[string]()

testCase emptyUrlsArray: # scenario 48
  let res = HeaderValue.fromWire(hfUrls, %*[])
  assertOk res
  assertSomeEq res.get().urls, newSeq[string]()

# ============= I. Malformed elements (scenarios 49–50) =============

testCase malformedAddressElement: # scenario 49
  let node = %*[{"name": "Joe"}] # missing email field
  assertErr HeaderValue.fromWire(hfAddresses, node)

testCase malformedDateString: # scenario 50
  assertErr HeaderValue.fromWire(hfDate, %"not-a-date")

# ============= J. Edge cases (scenarios 52a–52c) =============

testCase emptyRawString: # scenario 52a
  let res = HeaderValue.fromWire(hfRaw, %"")
  assertOk res
  assertSomeEq res.get().rawValue, ""

testCase mixedKindArray: # scenario 52b
  let node = %*[42, "not-an-object"]
  assertErr HeaderValue.fromWire(hfAddresses, node)

testCase nonStringInMessageIdArray: # scenario 52c
  let node = %*["valid", 42]
  assertErr HeaderValue.fromWire(hfMessageIds, node)
