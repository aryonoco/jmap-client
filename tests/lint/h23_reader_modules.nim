# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## H23 — the typed reader is reached only through its pure doors.
##
## A reader module (``read_*.nim``) is ``proc`` under ``{.push raises:
## [].}``: the stream it reads is not pure. The doors are pure because
## nim-serialization wraps the read in its own effect block. Purity of the
## library therefore rests on three facts this lint holds:
##
## - a reader module is imported only by another reader module or by one
##   of the three doors (``serialisation/decode.nim``,
##   ``protocol/decode_methods.nim``, ``mail/decode_mail.nim``);
## - nothing under ``src/`` casts effects away: no ``cast(noSideEffect``
##   and no ``{.noSideEffect.}:`` block;
## - a reader module, a door and the scanner hold no cast at all and do not
##   import ``std/json``, and each starts with its own push pragma
##   (``{.push raises: [].}`` for a reader module, ``{.push raises: [],
##   noSideEffect.}`` for a door).
##
## It also holds the cut-over: every body is decoded through a door, so no
## ``std/json`` tree is built on the receive path. ``parseJson`` appears
## nowhere under ``src/``, and no routine named ``fromJson`` is defined there
## for a tree decoder to return under.
##
## **Scope.** Every ``.nim`` file under ``src/``. Comments are ignored, so a
## module may name what it does not do.

import std/[algorithm, os, strutils]

import ./mimports

const
  RepoRoot = currentSourcePath().parentDir.parentDir.parentDir
  ScannedRoot = "src"
  Doors = [
    "src/jmap_client/internal/serialisation/decode.nim",
    "src/jmap_client/internal/protocol/decode_methods.nim",
    "src/jmap_client/internal/mail/decode_mail.nim",
  ]
  Scanner = "src/jmap_client/internal/serialisation/scan.nim"
  ReaderPush = "{.push raises: [].}"
  DoorPush = "{.push raises: [], noSideEffect.}"
  JsonModules = ["json", "std/json", "pure/json"]

type
  Role = enum
    ## What the lint asks of a file.
    roReader
    roDoor
    roScanner
    roOther

  Source = object ## One file: its path from the repository root and its text.
    path*: string
    text*: string

func roleOf(path: string): Role =
  ## A file's role, by its path.
  if path.extractFilename.startsWith("read_"):
    roReader
  elif path in Doors:
    roDoor
  elif path == Scanner:
    roScanner
  else:
    roOther

func squeezed(line: string): string =
  ## ``line`` without white space, so a spelling with spaces matches too.
  result = ""
  for c in line:
    if c notin Whitespace:
      result.add c

func hasToken(line, token: string): bool =
  ## ``token`` occurs in ``line`` not preceded by an identifier character, so
  ## ``broadcast(`` is not ``cast(``.
  var at = line.find(token)
  while at >= 0:
    if at == 0 or line[at - 1] notin IdentChars:
      return true
    at = line.find(token, at + 1)
  false

func codeOf(text: string): seq[string] =
  ## The lines with their comments dropped.
  result = @[]
  for line in text.splitLines():
    result.add stripComment(line)

func resolve(importer, module: string): string =
  ## The file under ``src/`` a module path names, or empty for a module
  ## from elsewhere.
  if module.startsWith('.'):
    normalizedPath(importer.parentDir / module) & ".nim"
  elif module.startsWith("jmap_client"):
    ScannedRoot / module & ".nim"
  else:
    ""

func importRule(src: Source): seq[string] =
  ## A reader module imported by a file that is neither a reader nor a door.
  result = @[]
  case roleOf(src.path)
  of roReader, roDoor:
    discard
  of roScanner, roOther:
    for site in importsOf(src.text):
      let target = resolve(src.path, site.module)
      if target.len > 0 and target.extractFilename.startsWith("read_"):
        result.add src.path & ":" & $site.line & ": imports the reader module " &
          site.module & "; only a reader module or a door may"

func effectCastRule(src: Source): seq[string] =
  ## No effect cast and no ``noSideEffect`` block anywhere.
  result = @[]
  for i, line in codeOf(src.text):
    let code = squeezed(line)
    if code.hasToken("cast(noSideEffect") or code.contains("{.noSideEffect.}:"):
      result.add src.path & ":" & $(i + 1) & ": casts effects away"

func firstCode(text: string): string =
  ## The first line that is not blank or a comment.
  for line in codeOf(text):
    if line.strip().len > 0:
      return line.strip()
  ""

func pushRule(src: Source, wanted: string): seq[string] =
  ## The file starts with ``wanted``.
  if firstCode(src.text) == wanted:
    @[]
  else:
    @[src.path & ":1: must start with " & wanted]

func purityRule(src: Source): seq[string] =
  ## No cast and no ``std/json`` in a reader module, a door or the scanner.
  result = @[]
  for i, line in codeOf(src.text):
    let code = squeezed(line)
    if code.hasToken("cast[") or code.hasToken("cast("):
      result.add src.path & ":" & $(i + 1) & ": casts"
  for site in importsOf(src.text):
    if site.module in JsonModules:
      result.add src.path & ":" & $site.line & ": imports std/json"

func roleRules(src: Source): seq[string] =
  ## The rules a file's role adds.
  case roleOf(src.path)
  of roReader:
    purityRule(src) & pushRule(src, ReaderPush)
  of roDoor:
    purityRule(src) & pushRule(src, DoorPush)
  of roScanner:
    purityRule(src)
  of roOther:
    @[]

func parseJsonRule(src: Source): seq[string] =
  ## No ``parseJson``: a body reaches the library only through a door.
  result = @[]
  for i, line in codeOf(src.text):
    if line.hasToken("parseJson"):
      result.add src.path & ":" & $(i + 1) & ": calls parseJson"

const RoutineKeywords = ["func", "proc", "template", "macro", "iterator", "converter"]

func definesFromJson(code: string): bool =
  ## ``code``, without white space, defines a routine named ``fromJson``,
  ## exported or not, plain or quoted in backticks.
  for keyword in RoutineKeywords:
    for name in ["fromJson", "`fromJson`"]:
      let head = keyword & name
      if code.startsWith(head) and
          (code.len == head.len or code[head.len] notin IdentChars):
        return true
  false

func fromJsonRule(src: Source): seq[string] =
  ## No routine named ``fromJson``: the receive side has only readers.
  result = @[]
  for i, line in codeOf(src.text):
    if definesFromJson(squeezed(line)):
      result.add src.path & ":" & $(i + 1) & ": defines fromJson"

func violations(src: Source): seq[string] =
  ## Every rule, over one file.
  importRule(src) & effectCastRule(src) & roleRules(src) & parseJsonRule(src) &
    fromJsonRule(src)

const
  MustFlag = [
    ("src/jmap_client/internal/serialisation/serde.nim", "import ./read_core"),
    (
      "src/jmap_client/internal/protocol/dispatch.nim",
      "import ../serialisation/[scan, read_core]",
    ),
    (
      "src/jmap_client/internal/client.nim",
      "import jmap_client/internal/serialisation/read_core",
    ),
    ("src/jmap_client/internal/client.nim", "  {.cast(noSideEffect).}:\n    x()"),
    ("src/jmap_client/internal/client.nim", "  {. noSideEffect .}:\n    x()"),
    (
      "src/jmap_client/internal/serialisation/read_x.nim",
      "{.push raises: [].}\nlet p = cast[int](q)",
    ),
    ("src/jmap_client/internal/serialisation/scan.nim", "let p = cast(int, q)"),
    (
      "src/jmap_client/internal/serialisation/decode.nim",
      "{.push raises: [], noSideEffect.}\nimport std/[strutils, json]",
    ),
    (
      "src/jmap_client/internal/serialisation/read_x.nim",
      "{.push raises: [], noSideEffect.}",
    ),
    ("src/jmap_client/internal/serialisation/decode.nim", "{.push raises: [].}"),
    ("src/jmap_client/internal/serialisation/serde.nim", "let n = parseJson(s)"),
    ("src/jmap_client/internal/transport/classify.nim", "let n = parseJson(s)"),
    (
      "src/jmap_client/internal/protocol/methods.nim",
      "func fromJson*(T: typedesc[X]) =",
    ),
    ("src/jmap_client/internal/mail/serde_email.nim", "proc fromJson(T: typedesc[X]) ="),
    ("src/jmap_client/internal/types/primitives.nim", "func `fromJson`*[T](x: T) ="),
    (
      "src/jmap_client/internal/types/primitives.nim",
      "  template fromJson(x: untyped) =",
    ),
  ]
  MustPass = [
    (
      "src/jmap_client/internal/serialisation/read_y.nim",
      "{.push raises: [].}\nimport ./read_core",
    ),
    (
      "src/jmap_client/internal/serialisation/decode.nim",
      "## a door\n{.push raises: [], noSideEffect.}\nimport ./read_core",
    ),
    ("src/jmap_client/internal/client.nim", "# {.cast(noSideEffect).}:\nimport ./ready"),
    ("src/jmap_client/internal/client.nim", "import std/json\nlet broadcast = 1"),
    ("src/jmap_client/internal/serialisation/serde.nim", "## std/json's parseJson"),
    (
      "src/jmap_client/internal/serialisation/read_x.nim",
      "{.push raises: [].}\nimport json_serialization/lexer",
    ),
    ("src/jmap_client/internal/protocol/methods.nim", "func fromJsonish(x: int) ="),
    ("src/jmap_client/internal/protocol/methods.nim", "## the old func fromJson*"),
    ("src/jmap_client/internal/protocol/methods.nim", "func toJson*(x: X): JsonNode ="),
  ]

proc selfTest() =
  ## Each rule sees what it must and nothing it must not. A rule that
  ## stopped seeing would pass every file in the tree.
  var wrong: seq[string] = @[]
  for (path, text) in MustFlag:
    if violations(Source(path: path, text: text)).len == 0:
      wrong.add "not flagged: " & path & ": " & text.escape
  for (path, text) in MustPass:
    let found = violations(Source(path: path, text: text))
    if found.len != 0:
      wrong.add "flagged: " & found.join("; ")
  if wrong.len > 0:
    stderr.writeLine "H23 self-test failed:"
    for w in wrong:
      stderr.writeLine "  " & w
    quit(1)

proc main() =
  ## Walks ``src/``, reports every violation and exits non-zero on any.
  ## Wired to ``just lint-reader-modules`` and ``just ci``.
  selfTest()
  var files: seq[string] = @[]
  for path in walkDirRec(RepoRoot / ScannedRoot, relative = true):
    if path.endsWith(".nim"):
      files.add ScannedRoot / path
  files.sort()
  if files.len == 0:
    quit("H23: no .nim files under " & ScannedRoot, 1)
  if Doors[0] notin files:
    quit("H23: the door " & Doors[0] & " is missing", 1)
  var found: seq[string] = @[]
  for path in files:
    let text =
      try:
        readFile(RepoRoot / path)
      except IOError, OSError:
        quit("H23: cannot read " & path, 1)
    found.add violations(Source(path: path, text: text))
  if found.len > 0:
    stderr.writeLine "H23 reader-module violations:"
    for v in found:
      stderr.writeLine "  " & v
    stderr.writeLine ""
    stderr.writeLine "A reader module is impure and is reached only through a door;"
    stderr.writeLine "the doors are pure only while nothing casts effects away."
    quit(1)
  echo "H23 reader modules: " & $files.len & " files, 0 violations"

when isMainModule:
  main()
