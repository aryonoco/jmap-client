# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Bulk realistic input for the decoder: a JSON array of emails shaped as an
## RFC 8621 Email/get row that asked for the body as well as the metadata,
## with addresses, keywords, mailbox ids, raw headers, headers asked for by
## name, a body structure and a decoded body value. The same ``seed`` gives
## the same text.

{.push raises: [].}

import std/strutils

type Rng = object ## A small deterministic generator (xorshift64*).
  state*: uint64

func initRng(seed: int): Rng =
  ## A generator whose state is never zero.
  Rng(state: uint64(seed) * 0x9E3779B97F4A7C15'u64 + 0x2545F4914F6CDD1D'u64)

func next(g: var Rng, bound: int): int =
  ## A number in ``0 ..< bound``.
  g.state = g.state xor (g.state shr 12)
  g.state = g.state xor (g.state shl 25)
  g.state = g.state xor (g.state shr 27)
  int((g.state * 0x2545F4914F6CDD1D'u64) shr 33) mod max(bound, 1)

const
  givenNames = [
    "Alice", "Bjørn", "Chiara", "Dmitri", "Eilidh", "Farah", "Gwen", "Hiroshi",
    "Ifeoma", "José",
  ]
  familyNames = [
    "Okafor", "Lindqvist", "Rossi", "Ivanov", "MacLeod", "Haddad", "Jones", "Sato",
    "Nwosu", "García",
  ]
  domains =
    ["example.com", "example.org", "example.net", "mail.example", "lists.example"]
  subjects = [
    "Re: Quarterly figures and the revised forecast", "Lunch on Thursday?",
    "[jmap] Draft minutes of the interim meeting", "Your order has been dispatched",
    "Fwd: Fwd: photographs from the weekend in Wales",
    "Invitation: design review — week 49", "Re: Re: the build is red again",
  ]
  keywordPool = ["$seen", "$flagged", "$answered", "$forwarded", "$draft", "work"]
  sentence =
    "Thank you for the note. I have read the attachment and have a few " &
    "comments, which follow below in the order of the sections. "

func q(s: string): string =
  ## ``s`` as a JSON string; the pools hold no character that needs escaping
  ## beyond the quotes themselves.
  "\"" & s & "\""

func address(g: var Rng, named: bool): string =
  ## An address object, with a display name or a ``null`` one.
  let given = givenNames[g.next(givenNames.len)]
  let family = familyNames[g.next(familyNames.len)]
  let local = given.toLowerAscii() & "." & family.toLowerAscii() & $g.next(100)
  let name =
    if named:
      q(given & " " & family)
    else:
      "null"
  "{\"name\":" & name & ",\"email\":" & q(local & "@" & domains[g.next(domains.len)]) &
    "}"

func addresses(g: var Rng, count: int): string =
  ## A JSON array of ``count`` addresses.
  result = "["
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add g.address(g.next(4) != 0)
  result.add ']'

func idSet(g: var Rng, prefix: string, count: int): string =
  ## ``{"<id>": true, ...}`` with ``count`` items.
  result = "{"
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add q(prefix & $g.next(40)) & ":true"
  result.add '}'

func keywords(g: var Rng): string =
  ## A keyword set of up to three keywords.
  result = "{"
  let count = g.next(4)
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    result.add q(keywordPool[(i + g.next(2)) mod keywordPool.len]) & ":true"
  result.add '}'

func stamp(i, minute: int): string =
  ## A UTC date in November 2026.
  "2026-11-" & align($(1 + i mod 28), 2, '0') & "T" & align($(8 + i mod 12), 2, '0') &
    ":" & align($(minute mod 60), 2, '0') & ":00Z"

func messageId(n: int, host: string): string =
  ## A message id without its angle brackets.
  "msg." & $n & "." & toHex(n * 7919, 8).toLowerAscii() & "@" & host

func rawHeaders(g: var Rng, i: int, subject, msgId: string): string =
  ## The message's raw header fields, as ``headers`` sends them.
  let fields = [
    ("Return-Path", " <bounce-" & $i & "@example.org>"),
    (
      "Received",
      " from mx" & $g.next(9) & ".example.org (mx.example.org [192.0.2." & $g.next(250) &
        "]) by mail.example with ESMTPS id " & toHex(i, 10) & "; Mon, 30 Nov 2026 09:" &
        align($(i mod 60), 2, '0') & ":00 +0000",
    ),
    ("Message-ID", " <" & msgId & ">"),
    ("Date", " Mon, 30 Nov 2026 09:" & align($(i mod 60), 2, '0') & ":00 +0000"),
    ("Subject", " " & subject),
    ("MIME-Version", " 1.0"),
    ("Content-Type", " multipart/alternative; boundary=\\\"b" & $i & "\\\""),
    ("X-Mailer", " Example Mail " & $(1 + g.next(9)) & "." & $g.next(10)),
  ]
  result = "["
  for k, (name, value) in fields:
    if k > 0:
      result.add ','
    result.add "{\"name\":" & q(name) & ",\"value\":" & q(value) & "}"
  result.add ']'

func leaf(partId, blobId, contentType: string, size: int, extra: string = ""): string =
  ## A leaf part as Email/get sends it with the default body properties.
  "{\"partId\":" & q(partId) & ",\"blobId\":" & q(blobId) & ",\"size\":" & $size &
    ",\"headers\":[{\"name\":\"Content-Type\",\"value\":" & q(" " & contentType) &
    "}],\"name\":null,\"type\":" & q(contentType) & ",\"charset\":\"utf-8\"," &
    "\"disposition\":null,\"cid\":null,\"language\":null,\"location\":null" & extra & "}"

func emailJson(g: var Rng, i: int): string =
  ## One email of about three kilobytes.
  let n = $i
  let host = domains[g.next(domains.len)]
  let msgId = messageId(i, host)
  let subject = subjects[g.next(subjects.len)]
  let blob = "G" & n.align(10, '0')
  let textPart = leaf("1", blob & "p1", "text/plain", 400 + g.next(4000))
  let htmlPart = leaf("2", blob & "p2", "text/html", 900 + g.next(9000))
  let attached = g.next(5) == 0
  let attachment = leaf(
    "3",
    blob & "p3",
    "application/pdf",
    20_000 + g.next(200_000),
    ",\"name\":\"report-" & n & ".pdf\",\"disposition\":\"attachment\"",
  )
  let alternative =
    "{\"type\":\"multipart/alternative\",\"subParts\":[" & textPart & "," & htmlPart &
    "],\"size\":0,\"headers\":[],\"name\":null,\"charset\":null," &
    "\"disposition\":null,\"cid\":null,\"language\":null,\"location\":null}"
  let structure =
    if attached:
      "{\"type\":\"multipart/mixed\",\"subParts\":[" & alternative & "," & attachment &
        "],\"size\":0,\"headers\":[],\"name\":null,\"charset\":null," &
        "\"disposition\":null,\"cid\":null,\"language\":null,\"location\":null}"
    else:
      alternative
  let preview = sentence & "Reference " & n & "."
  result = "{\"id\":" & q("M" & n.align(8, '0')) & ",\"blobId\":" & q(blob)
  result.add ",\"threadId\":" & q("T" & $(i div 3))
  result.add ",\"mailboxIds\":" & g.idSet("mb-", 1 + g.next(3))
  result.add ",\"keywords\":" & g.keywords()
  result.add ",\"size\":" & $(2048 + g.next(240_000))
  result.add ",\"receivedAt\":" & q(stamp(i, i))
  result.add ",\"sentAt\":" & q(stamp(i, i + 1).replace("Z", "+00:00"))
  result.add ",\"messageId\":[" & q(msgId) & "]"
  result.add(
    if i > 0 and g.next(2) == 0:
      ",\"inReplyTo\":[" & q(messageId(i - 1, host)) & "],\"references\":[" &
        q(messageId(i - 1, host)) & "]"
    else:
      ",\"inReplyTo\":null,\"references\":null"
  )
  result.add ",\"sender\":null,\"from\":" & g.addresses(1)
  result.add ",\"to\":" & g.addresses(1 + g.next(4))
  result.add ",\"cc\":" & g.addresses(g.next(3))
  result.add ",\"bcc\":null,\"replyTo\":null"
  result.add ",\"subject\":" & q(subject)
  result.add ",\"headers\":" & g.rawHeaders(i, subject, msgId)
  result.add ",\"header:List-Id:asText\":" &
    q("Example list <list" & $g.next(5) & ".example>")
  result.add ",\"header:Received:asRaw:all\":[" &
    q(" from mx.example.org by mail.example; Mon, 30 Nov 2026 09:00:00 +0000") & "]"
  result.add ",\"bodyStructure\":" & structure
  result.add ",\"bodyValues\":{\"1\":{\"value\":" & q(sentence & sentence & n) &
    ",\"isEncodingProblem\":false,\"isTruncated\":" & $(g.next(3) == 0) & "}}"
  result.add ",\"textBody\":[" & textPart & "],\"htmlBody\":[" & htmlPart & "]"
  result.add ",\"attachments\":[" & (if attached: attachment else: "") & "]"
  result.add ",\"hasAttachment\":" & $attached
  result.add ",\"preview\":" & q(preview) & "}"

func realisticEmailsJson*(count: int, seed = 1, brokenEvery = 0): string =
  ## A JSON array of ``count`` emails, about three kilobytes each. With
  ## ``brokenEvery`` above zero, every email at that interval repeats
  ## ``size`` as a negative number just before its last member, so it fails only
  ## after nearly all of it has been read.
  var g = initRng(seed)
  result = newStringOfCap(count * 3_300 + 2)
  result.add '['
  for i in 0 ..< count:
    if i > 0:
      result.add ','
    let email = g.emailJson(i)
    if brokenEvery > 0 and (i + 1) mod brokenEvery == 0:
      result.add email.replace(",\"preview\":", ",\"size\":-1,\"preview\":")
    else:
      result.add email
  result.add ']'
