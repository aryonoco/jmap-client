# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Readers of a raw header field and of the parsed header forms (RFC 8621
## §4.1.2, §4.1.3).
##
## A parsed form's value has no reader of its own: which form it takes is
## named by the property that holds it, so ``readHeaderValue`` is given the
## form. Every form is optional on the wire. RFC 8621 §4.1.3 sends ``null``
## for a requested header the message lacks, and a value of the wrong kind
## reads as none too, as any optional member does.

{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../types/primitives
import ../serialisation/read_core
import ../serialisation/read_primitives
import ./addresses
import ./headers
import ./read_addresses

# The generic list and optional readers find the address reader by mixin
# where they are instantiated; an instance made earlier elsewhere is reused,
# so the import alone may count as unused. Re-exported, it always counts.
export read_addresses

{.pragma: rd, raises: [IOError, JmapReadError].}

type HeaderWire = object ## A header field's members as sent.
  name*: string
  value*: string

proc readValue*(r: var JmapReader, v: var EmailHeader) {.rd.} =
  ## A header field in the order the message holds it. The constructor
  ## copies both strings, charged for the call; its one refusal holds the
  ## empty name, which allocates nothing.
  let before = r.heldOctets
  var wire = default(HeaderWire)
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  r.charge(wireOctets)
  var outcome = parseEmailHeader(wire.name, wire.value)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)
  of false:
    r.failInner(move(outcome.unsafeError))
  r.refund(wireOctets)

template expectedKind*(T: type EmailHeader): JsonKind =
  ## An object.
  discard $T
  jkObject

template readForm(r: var JmapReader, E: typedesc, built: untyped) =
  ## Reads the optional value of one form, injected as ``held``, and builds
  ## that form's arm from it.
  var held {.inject.} = Opt.none(E)
  readValue(r, held)
  built

proc readTextForms(r: var JmapReader, form: HeaderForm, v: var HeaderValue) {.rd.} =
  ## The forms held as one string or a list of them.
  case form
  of hfRaw:
    r.readForm(string):
      v = HeaderValue(form: hfRaw, rawValue: move(held))
  of hfText:
    r.readForm(string):
      v = HeaderValue(form: hfText, textValue: move(held))
  of hfMessageIds:
    r.readForm(seq[string]):
      v = HeaderValue(form: hfMessageIds, messageIds: move(held))
  of hfUrls:
    r.readForm(seq[string]):
      v = HeaderValue(form: hfUrls, urls: move(held))
  of hfAddresses, hfGroupedAddresses, hfDate:
    discard

proc readHeaderValue*(r: var JmapReader, form: HeaderForm, v: var HeaderValue) {.rd.} =
  ## The value of a header property parsed as ``form``.
  case form
  of hfAddresses:
    r.readForm(seq[EmailAddress]):
      v = HeaderValue(form: hfAddresses, addresses: move(held))
  of hfGroupedAddresses:
    r.readForm(seq[EmailAddressGroup]):
      v = HeaderValue(form: hfGroupedAddresses, groups: move(held))
  of hfDate:
    r.readForm(Date):
      v = HeaderValue(form: hfDate, date: move(held))
  of hfRaw, hfText, hfMessageIds, hfUrls:
    r.readTextForms(form, v)
