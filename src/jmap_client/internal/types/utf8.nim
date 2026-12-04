# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Strict RFC 3629 UTF-8 validation (Layer 1). ``std/unicode.validateUtf8``
## accepts encoded surrogates (U+D800..U+DFFF), so it cannot back the decoder's
## promise that every string it keeps is well-formed; this validator refuses
## surrogates, overlong forms and values above U+10FFFF.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

func continuationCount(lead: byte): int =
  ## Octets that must follow ``lead``, or -1 when ``lead`` starts no sequence:
  ## a lone continuation, ``C0`` and ``C1`` (always overlong), ``F5``..``FF``.
  if lead <= 0x7F'u8:
    0
  elif lead >= 0xC2'u8 and lead <= 0xDF'u8:
    1
  elif lead >= 0xE0'u8 and lead <= 0xEF'u8:
    2
  elif lead >= 0xF0'u8 and lead <= 0xF4'u8:
    3
  else:
    -1

func inRange(b, lo, hi: byte): bool =
  ## Closed interval test.
  b >= lo and b <= hi

func secondOctetOk(lead, b: byte): bool =
  ## The second octet is narrowed after four leads: ``E0`` and ``F0`` would
  ## otherwise be overlong, ``ED`` would encode a surrogate and ``F4`` would
  ## pass U+10FFFF.
  case lead
  of 0xE0'u8:
    b.inRange(0xA0'u8, 0xBF'u8)
  of 0xED'u8:
    b.inRange(0x80'u8, 0x9F'u8)
  of 0xF0'u8:
    b.inRange(0x90'u8, 0xBF'u8)
  of 0xF4'u8:
    b.inRange(0x80'u8, 0x8F'u8)
  else:
    b.inRange(0x80'u8, 0xBF'u8)

func sequenceOk(s: openArray[char], i, tail: int): bool =
  ## The ``tail`` octets after the lead at ``i`` are present and well-formed.
  if tail > s.len - 1 - i:
    return false
  let lead = byte(s[i])
  for k in 1 .. tail:
    let at = i + k
    let b = byte(s[at])
    let ok =
      if k == 1:
        secondOctetOk(lead, b)
      else:
        b.inRange(0x80'u8, 0xBF'u8)
    if not ok:
      return false
  true

func isStrictUtf8*(s: openArray[char]): bool =
  ## True when ``s`` is well-formed UTF-8 in the sense of Unicode Table 3-7.
  ## A byte-class loop, so no table is allocated and no input is copied.
  var i = 0
  while i < s.len:
    let tail = continuationCount(byte(s[i]))
    if tail < 0 or not sequenceOk(s, i, tail):
      return false
    i += tail + 1
  true
