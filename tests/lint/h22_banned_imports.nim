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

import ./mimports

const
  RepoRoot = currentSourcePath().parentDir.parentDir.parentDir
  ScannedRoot = "src"
  BannedModules = ["os", "osproc", "dirs", "files", "paths", "tempfiles", "posix"]
  StdPrefixes = ["", "std", "pure", "posix"]
    ## The directories a banned module can be reached through: none, the
    ## ``std/`` alias, and the library's own directory names.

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

func scanSource(source: string): seq[Hit] =
  ## Every banned import in ``source``.
  result = @[]
  for site in importsOf(source):
    let name = bannedName(site.module)
    if name.len > 0:
      result.add Hit(line: site.line, module: name)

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
