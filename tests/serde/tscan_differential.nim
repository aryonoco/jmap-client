# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

discard """
  joinable: false
"""

## The structural scanner against the real lexer. Every captured document is
## walked with ``json_serialization``'s lexer under the flags the reader will
## use. At the start of every value, at every depth, the offset the library
## reaches after skipping that value must equal what ``valueEnd`` answers.
## The count of values compared is printed, and a joined megatest refuses any
## output, so this file is compiled on its own.

import std/[os, strutils]

import json_serialization/lexer
import results

import jmap_client/internal/serialisation/scan

import ../mtestblock

const
  FixtureDir = currentSourcePath().parentDir().parentDir() / "testdata" / "captured"
  Flags = {
    JsonReaderFlag.allowUnknownFields, JsonReaderFlag.trailingComma,
    JsonReaderFlag.allowComments, JsonReaderFlag.leadingFraction,
    JsonReaderFlag.rawControlChars, JsonReaderFlag.leadingZeros,
  }
  Conf = defaultJsonReaderConf

type Walk = object ## The document under test and what has been compared so far.
  body*: string
  compared*: int
  mismatches*: seq[string]

proc libraryEnd(body: string, start: int): int =
  ## Where the library's skipper leaves the stream after the value at
  ## ``start``, or -1 when it refuses the value.
  var lex = JsonLexer.init(unsafeMemoryInput(body).s, Flags, Conf)
  if start > 0:
    lex.stream.advance(start)
  var skipped = JsonVoid()
  try:
    lex.scanValue(skipped)
  except IOError:
    return -1
  if lex.isErr: -1 else: lex.stream.pos

proc compare(w: var Walk, start: int) =
  ## One value: the scanner and the library must agree on where it ends.
  inc w.compared
  let lib = libraryEnd(w.body, start)
  let mine = valueEnd(w.body, start)
  if mine != Opt.some(lib):
    w.mismatches.add "at " & $start & ": library " & $lib & ", scanner " & $mine

proc walkValue(w: var Walk, lex: var JsonLexer) {.raises: [IOError].}
  ## Compares the value at the stream, then every value inside it.

proc walkArray(w: var Walk, lex: var JsonLexer) {.raises: [IOError].} =
  ## Walks each element of the array at the stream.
  lex.stream.advance()
  while true:
    let c = lex.nonws()
    case c
    of ']':
      lex.stream.advance()
      return
    of ',':
      lex.stream.advance()
    else:
      w.walkValue(lex)
      if lex.isErr:
        return

proc walkObject(w: var Walk, lex: var JsonLexer) {.raises: [IOError].} =
  ## Walks each member value of the object at the stream; keys are not values.
  lex.stream.advance()
  while true:
    let c = lex.nonws()
    case c
    of '}':
      lex.stream.advance()
      return
    of ',':
      lex.stream.advance()
    else:
      var key = JsonVoid()
      lex.scanString(key, 0)
      if lex.isErr or lex.nonws() != ':':
        return
      lex.stream.advance()
      w.walkValue(lex)
      if lex.isErr:
        return

proc walkValue(w: var Walk, lex: var JsonLexer) =
  let c = lex.nonws()
  if lex.isErr:
    return
  w.compare(lex.stream.pos)
  case c
  of '[':
    w.walkArray(lex)
  of '{':
    w.walkObject(lex)
  else:
    var skipped = JsonVoid()
    lex.scanValue(skipped)

proc walkDocument(path: string): Walk =
  ## Walks one fixture and returns what was compared and what disagreed.
  var w = Walk(body: readFile(path))
  var lex = JsonLexer.init(unsafeMemoryInput(w.body).s, Flags, Conf)
  try:
    w.walkValue(lex)
  except IOError as e:
    w.mismatches.add path & ": " & e.msg
  if lex.isErr:
    w.mismatches.add path & ": the library refused the fixture: " & $lex.err
  w

testCase scannerAgreesWithTheLibrary:
  var total = 0
  var files = 0
  var failures: seq[string]
  for path in walkDirRec(FixtureDir):
    if path.endsWith(".json"):
      let w = walkDocument(path)
      total += w.compared
      inc files
      for m in w.mismatches:
        failures.add path.extractFilename() & " " & m
  echo "tscan_differential: compared ", total, " values in ", files, " files"
  doAssert failures.len == 0, "scanner and library disagree:\n" & failures.join("\n")
  doAssert files > 0
  doAssert total > 10_000, "too few values compared: " & $total
