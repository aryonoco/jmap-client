# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The import statements of a Nim source text, for the lints that rule on
## imports (H22, H23). Text only: no module is compiled or resolved here.
##
## A statement continues onto the next line while a bracketed group is open
## or the line ends in a comma. Every spelling is read: with or without the
## ``std/`` prefix, a bracketed group, a comma list, ``as`` or ``except``, and
## the module of ``from … import``.

import std/strutils

type Hit* = object
  ## One imported module: the line its statement starts on, and its path.
  line*: int
  module*: string

func stripComment*(line: string): string =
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
  result = @[]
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
  result = ""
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
  result = @[]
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
  result = @[]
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

func startsStatement(code: string, keyword: string): bool =
  ## ``code`` begins with ``keyword`` as a whole word.
  code.startsWith(keyword) and
    (code.len == keyword.len or code[keyword.len] in Whitespace + {'"'})

func importsOf*(source: string): seq[Hit] =
  ## Every module ``source`` imports, in order, as written (normalised).
  result = @[]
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
      result.add Hit(line: first + 1, module: module)
