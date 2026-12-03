# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## H22 — no standard module under ``src/`` that hands Nim code a buffer
## libc allocated.
##
## In the library build every ``free`` the Nim code makes is rewritten to
## the host's ``free_fn``. A standard module that wraps a libc function
## returning a ``malloc``'ed buffer (``std/os.expandFilename`` frees
## ``realpath``'s result, for one) hands that hook a pointer it never
## allocated. ``std/os`` and its neighbours are the modules that do so,
## and nothing in a JMAP client needs the file system or processes, so
## ``src/`` imports none of them. The ``foreign-free`` binary gate
## catches the libc call itself; this lint names the import that brought
## it in, before anything is built.
##
## **Scope.** Every ``.nim`` file under ``src/``.
##
## **What it flags.** A direct import of ``std/os``, ``std/osproc``,
## ``std/dirs``, ``std/files``, ``std/paths``, ``std/tempfiles`` or
## ``std/posix`` in any spelling: with or without the ``std/`` prefix,
## inside a bracketed group, in a comma list, with ``as`` or ``except``,
## split across lines, or as the module of ``from … import``. A
## relative import (``./paths``) names a module of this repository and
## is not flagged.

import std/[algorithm, os, strutils]

const
  RepoRoot = currentSourcePath().parentDir.parentDir.parentDir
  ScannedRoot = "src"
  BannedModules = ["os", "osproc", "dirs", "files", "paths", "tempfiles", "posix"]
  StdPrefixes = ["", "std", "pure", "posix"]
    ## The directories a banned module can be reached through: none, the
    ## ``std/`` alias, and the library's own directory names.

type Hit = object ## One banned import: the line it starts on and the module it names.
  line*: int
  module*: string

func stripComment(line: string): string =
  ## Drops a trailing ``#`` comment. Import statements carry no string
  ## that could hold a ``#`` other than a quoted module path.
  let at = line.find('#')
  if at < 0:
    line
  else:
    line[0 ..< at]

func bracketDepth(text: string): int =
  ## Opening minus closing brackets: positive while a group is unfinished.
  text.count('[') - text.count(']')

func splitTopLevel(text: string): seq[string] =
  ## Splits on the commas that are not inside a bracketed group.
  var depth = 0
  var current = ""
  for c in text:
    case c
    of '[':
      inc depth
      current.add c
    of ']':
      dec depth
      current.add c
    of ',':
      if depth == 0:
        result.add current
        current = ""
      else:
        current.add c
    else:
      current.add c
  result.add current

func normalise(path: string): string =
  ## A module path without whitespace or quotes, so ``std / os`` and
  ## ``"std/os"`` compare as ``std/os``.
  for c in path:
    if c notin Whitespace and c != '"':
      result.add c

func dropAlias(item: string): string =
  ## ``std/os as sysos`` names ``std/os``.
  let words = item.splitWhitespace()
  let at = words.find("as")
  if at < 0:
    item
  else:
    words[0 ..< at].join(" ")

func expandItem(item: string): seq[string] =
  ## ``std/[a, b]`` stands for ``std/a`` and ``std/b``.
  let open = item.find('[')
  let close = item.rfind(']')
  if open < 0 or close < open:
    return @[normalise(dropAlias(item))]
  let prefix = normalise(item[0 ..< open]).strip(leading = false, chars = {'/'})
  for inner in item[open + 1 ..< close].split(','):
    let name = normalise(dropAlias(inner))
    if name.len > 0:
      result.add(
        if prefix.len == 0:
          name
        else:
          prefix & "/" & name
      )

func importedModules(statement: string): seq[string] =
  ## The module paths one ``import`` or ``from`` statement names.
  let words = statement.splitWhitespace()
  if words.len < 2:
    return @[]
  if words[0] == "from":
    let at = statement.find(" import")
    let module =
      if at < 0:
        statement["from".len .. ^1]
      else:
        statement["from".len ..< at]
    return @[normalise(module)]
  var rest = statement["import".len .. ^1]
  let exceptAt = rest.find(" except ")
  if exceptAt >= 0:
    rest = rest[0 ..< exceptAt]
  for item in splitTopLevel(rest):
    result.add expandItem(item)

func bannedName(module: string): string =
  ## ``std/<name>`` when ``module`` reaches a banned standard module,
  ## otherwise empty.
  if module.len == 0 or module.startsWith('.'):
    return ""
  let parts = module.split('/')
  let prefix = parts[0 ..^ 2].join("/")
  if parts[^1] in BannedModules and prefix in StdPrefixes:
    "std/" & parts[^1]
  else:
    ""

func startsStatement(code: string, keyword: string): bool =
  ## ``code`` begins with ``keyword`` as a whole word.
  code.startsWith(keyword) and
    (code.len == keyword.len or code[keyword.len] in Whitespace + {'"'})

func scanSource(source: string): seq[Hit] =
  ## Every banned import in ``source``. A statement continues onto the
  ## next line while a bracketed group is open or the line ends in a
  ## comma.
  let lines = source.splitLines()
  var i = 0
  while i < lines.len:
    let first = i
    var statement = stripComment(lines[i]).strip()
    inc i
    if not (statement.startsStatement("import") or statement.startsStatement("from")):
      continue
    while i < lines.len and (statement.bracketDepth > 0 or statement.endsWith(",")):
      statement.add " " & stripComment(lines[i]).strip()
      inc i
    for module in importedModules(statement):
      let name = bannedName(module)
      if name.len > 0:
        result.add Hit(line: first + 1, module: name)

const
  MustFlag = [
    "import os", "import std/os", "import std / os", "  import std/posix",
    "import std/[strutils, os]", "import std/[\n  strutils,\n  osproc]",
    "import strutils,\n  dirs", "import std/os as sysos", "import std/os except getEnv",
    "from std/os import expandFilename", "from os import nil",
    "import \"std/tempfiles\"", "import pure/files", "import std/paths # paths",
    "import results, std/[json, os]",
  ]
  MustPass = [
    "import ./paths", "from ./files import x", "import std/oids",
    "import std/[strutils, tables]", "import jmap_client/internal/os",
    "# import std/os", "## import std/os", "let important = 1", "importOs()",
    "import std/osdirs_not_real",
  ]

proc selfTest() =
  ## The scanner sees every spelling the doc comment promises, and none
  ## of the look-alikes. A scanner that stopped seeing them would pass
  ## every file in the tree.
  var wrong: seq[string] = @[]
  for source in MustFlag:
    if scanSource(source).len != 1:
      wrong.add "not flagged: " & source.escape
  for source in MustPass:
    if scanSource(source).len != 0:
      wrong.add "flagged: " & source.escape
  if wrong.len > 0:
    stderr.writeLine "H22 self-test failed:"
    for w in wrong:
      stderr.writeLine "  " & w
    quit(1)

proc main() =
  ## Walks ``src/``, reports every banned import and exits non-zero on
  ## any. Wired to ``just lint-banned-imports`` and ``just ci``.
  selfTest()
  var violations: seq[string] = @[]
  var files: seq[string] = @[]
  for path in walkDirRec(RepoRoot / ScannedRoot, relative = true):
    if path.endsWith(".nim"):
      files.add ScannedRoot / path
  files.sort()
  if files.len == 0:
    quit("H22: no .nim files under " & ScannedRoot, 1)
  for path in files:
    let source =
      try:
        readFile(RepoRoot / path)
      except IOError, OSError:
        quit("H22: cannot read " & path, 1)
    for hit in scanSource(source):
      violations.add path & ":" & $hit.line & ": imports " & hit.module
  if violations.len > 0:
    stderr.writeLine "H22 banned-import violations:"
    for v in violations:
      stderr.writeLine "  " & v
    stderr.writeLine ""
    stderr.writeLine "These modules hand Nim code buffers that libc allocated, and"
    stderr.writeLine "the library's free goes to the host's allocator hooks, which"
    stderr.writeLine "never saw them. Remove the import."
    quit(1)
  echo "H22 banned imports: " & $files.len & " files, 0 violations"

when isMainModule:
  main()
