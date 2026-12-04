# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## A JSON value's text exactly as the server sent it (Layer 1). Sealed: the
## text is valid UTF-8 and nothing more. It is **not** checked to be
## well-formed JSON, because the decoder delimits it with the scanner, which
## accepts comments and trailing commas; an application that parses it must
## handle a failure.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import ./utf8
import ./validation

type RawJson* {.ruleOff: "objects".} = object
  ## Sealed Pattern-A object; ``rawText`` is module-private. Only the decoder
  ## constructs it, through ``parseRawJson`` or ``rawEmptyObject``.
  rawText: string

func parseRawJson*(text: sink string): Result[RawJson, ValidationError] =
  ## Refuses text that is not strict UTF-8; checks nothing else. The refused
  ## text is not echoed back, because it can be as large as a response.
  if not isStrictUtf8(text):
    return err(validationError("RawJson", "not valid UTF-8", ""))
  ok(RawJson(rawText: text))

func text*(r: RawJson): lent string =
  ## The octets as sent, borrowed.
  r.rawText

func `$`*(r: RawJson): string =
  ## The octets as sent.
  r.rawText

func `==`*(a, b: RawJson): bool =
  ## Octet equality.
  a.rawText == b.rawText

func rawEmptyObject*(): RawJson =
  ## The text ``{}``: what a raw capability arm holds when the server sent
  ## no data for it.
  RawJson(rawText: "{}")
