# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## What the mail readers forgive and refuse, carried over from the tree
## decoders: server quirks named beside them, and the paths and kinds of
## their violations.

import std/json

import results

import jmap_client/internal/mail/headers
import jmap_client/internal/mail/identity
import jmap_client/internal/mail/keyword
import jmap_client/internal/mail/mailbox
import jmap_client/internal/mail/vacation

import ../../mdecode
import ../../mtestblock

testCase keywordSetFoldsCaseAndRepeats:
  # RFC 8621 §4.1.1: keywords are case-insensitive, held lower-cased; a
  # keyword sent twice is one member.
  let ks = KeywordSet.fromWireText("""{"$Seen":true,"$seen":true,"X":true}""").get()
  doAssert ks.len == 2
  doAssert kwSeen in ks

testCase keywordSetRefusesFalseAndOtherKinds:
  let f = KeywordSet.fromWireText("""{"$seen":false}""").error().violation
  doAssert f.kind == svkEnumNotRecognised and f.rawValue == "false"
  doAssert $f.path == "/$seen"
  let k = KeywordSet.fromWireText("""{"$seen":1}""").error().violation
  doAssert k.kind == svkWrongKind and k.expectedKind == jkBool
  doAssert $k.path == "/$seen"

testCase mailboxIdSetRefusesABadKey:
  let v = MailboxIdSet.fromWireText("""{"a\u0001":true}""").error().violation
  doAssert v.kind == svkFieldParserFailed
  doAssert v.inner.typeName == "Id"

testCase mailboxNameMustNotBeEmpty:
  let body =
    """{"id":"m1","name":"","sortOrder":0,"totalEmails":0,"unreadEmails":0,""" &
    """"totalThreads":0,"unreadThreads":0,"isSubscribed":false,"myRights":""" &
    """{"mayReadItems":true,"mayAddItems":true,"mayRemoveItems":true,""" &
    """"maySetSeen":true,"maySetKeywords":true,"mayCreateChild":true,""" &
    """"mayRename":true,"mayDelete":true,"maySubmit":true}}"""
  let v = Mailbox.fromWireText(body).error().violation
  doAssert v.kind == svkEmptyRequired and v.emptyFieldLabel == "name"
  doAssert $v.path == "/name"

testCase mailboxCreatedItemMayBeBare:
  # Stalwart 0.15.5 sends only the id for a created mailbox.
  let item = MailboxCreatedItem.fromWireText("""{"id":"m1"}""").get()
  doAssert item.totalEmails.isNone and item.myRights.isNone

testCase identityQuirks:
  # Cyrus 3.12.2 sends an empty address for a server-default identity, and
  # Stalwart 0.15.5 omits mayDelete.
  let ident = Identity.fromWireText("""{"id":"i1","email":""}""").get()
  doAssert ident.email == "" and ident.mayDelete == daUnreported
  doAssert ident.name == "" and ident.textSignature == ""
  let created = IdentityCreatedItem.fromWireText("""{"id":"i1"}""").get()
  doAssert created.mayDelete == daUnreported
  let yes = IdentityCreatedItem.fromWireText("""{"id":"i1","mayDelete":true}""").get()
  doAssert yes.mayDelete == daYes

testCase vacationIdIsTheSingleton:
  let wrong = VacationResponse.fromWireText("""{"id":"other","isEnabled":true}""")
  let v = wrong.error().violation
  doAssert v.kind == svkEnumNotRecognised and v.rawValue == "other"
  doAssert $v.path == "/id"
  let missing = VacationResponse.fromWireText("""{"isEnabled":true}""")
  doAssert missing.error().violation.kind == svkMissingField
  doAssert missing.error().violation.missingFieldName == "id"

testCase headerValueFaultsAtTheElement:
  let v = HeaderValue.fromWire(hfAddresses, %*[{"name": "x"}]).error()
  doAssert v.kind == svkMissingField and v.missingFieldName == "email"
  doAssert $v.path == "/0"
