# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## H18 — the C header and the exportc inventory cannot drift apart.
##
## Direction 1: every ``{.exportc: "jmap_…".}`` under ``src/`` must be
## declared as a function in ``include/jmap_client.h``, or the shared
## object exports a symbol no consumer can call. Direction 2: every
## function the header declares must exist as an exportc, or a consumer
## compiles against a declaration that will not link.
##
## Third, every exportc pragma must carry ``dynlib``, ``cdecl`` and
## ``raises: []`` alongside the exported name. Each of the four prevents
## a distinct failure — Nim name mangling, POSIX symbol hiding, the
## wrong calling convention, and an exception unwinding through a C
## stack frame. The Nim compiler flags none of the three omissions: a
## missing ``dynlib`` hides the symbol under ``--app:lib`` and surfaces
## when a C consumer fails to LINK, and a missing ``cdecl`` or
## ``raises: []`` goes wrong at run time. That is why they are checked
## here.
##
## Fourth, every export's first statement must be the guard,
## ``guardStarted(…)`` or ``guardStartedVoid()``, which starts the
## runtime on the first call and refuses once it has been cleaned up. An
## export without it reads runtime state that does not exist yet, or no
## longer does, and nothing else notices: the function works in every
## test that happens to call something else first. The five exports
## that must never start the runtime are held to the opposite rule: the
## guard may not appear in them at all. An export the header declares
## as returning ``jmap_status`` must hand the guard exactly
## ``asCint(jsMisuse)``: after cleanup a status call reports misuse, and
## any other absent value would read to the caller as some unrelated
## status, ``0`` as ``JMAP_OK``. The body is read as text, from the line
## after the pragma to the next line that starts in column one, skipping
## doc-comment lines.
##
## What this lint does NOT check is that a declaration's TYPES match the
## Nim proc's; ``tests/lint/h20_c_header_types.nim`` does that.
##
## The header side is parsed by ``scripts/render_c_header.nim``, the same
## parser the H19 snapshot renders through, so the two gates cannot
## disagree about what the header declares. The Nim side is a text scan:
## the pragma text runs from ``exportc: "`` to the next ``.}``, so a
## pragma wrapped across lines is still read whole. The scan takes every
## occurrence of that marker at face value, pragma or not, so it reads
## what the file literally says rather than what the compiler sees.
##
## The library is pre-1.0 and this lint is not a compatibility promise:
## it only holds the two inventories to each other.

import std/[algorithm, os, sequtils, sets, strutils]
import ../../scripts/render_c_header

const
  RepoRoot = currentSourcePath().parentDir.parentDir.parentDir
  SourceDir = "src"
  ExportcMarker = "exportc: \""
  PragmaEnd = ".}"
  RequiredPragmas = ["dynlib", "cdecl", "raises: []"]
  GuardMarker = "guardStarted"
  GuardCall = "guardStarted("
  GuardVoidCall = "guardStartedVoid()"
  StatusType = "jmap_status"
  StatusGuardCall = "guardStarted(asCint(jsMisuse))"
  NonStarting = [
    "jmap_version", "jmap_strerror", "jmap_global_set_allocator",
    "jmap_global_set_fatal_handler", "jmap_global_cleanup",
  ]

proc nimSources(): string =
  ## Every ``.nim`` file under ``src/`` concatenated. The exports all sit
  ## in ``src/jmap_client.nim`` today, but scanning the whole tree is
  ## what makes that a finding rather than an assumption: an exportc
  ## added to another module would otherwise be invisible here.
  result = ""
  for path in walkDirRec(RepoRoot / SourceDir):
    if not path.endsWith(".nim"):
      continue
    try:
      result.add(readFile(path))
      result.add("\n")
    except IOError, OSError:
      stderr.writeLine "H18: cannot read " & path
      quit(2)

proc procBody(source: string, pragmaEnd: int): seq[string] =
  ## The lines of the proc whose pragma ends at ``pragmaEnd``: from the
  ## line after it up to the next line that starts in column one, with
  ## doc-comment lines left out.
  result = @[]
  let lineEnd = source.find('\n', pragmaEnd)
  if lineEnd < 0:
    return
  for line in source[lineEnd + 1 .. ^1].splitLines():
    if line.len > 0 and line[0] notin Whitespace:
      break
    if not line.strip().startsWith("##"):
      result.add(line)

proc firstStatement(body: openArray[string]): string =
  ## The first non-blank line of ``body``, stripped; "" if there is none.
  for line in body:
    if line.strip().len > 0:
      return line.strip()
  ""

proc guardFinding(
    name: string, body: openArray[string], statusReturning: HashSet[string]
): string =
  ## Why ``name``'s body breaks the guard rule, or "" if it keeps it.
  if name in NonStarting:
    if body.anyIt(GuardMarker in it):
      return name & " must never start the runtime but contains the guard"
    return ""
  let first = firstStatement(body)
  if name in statusReturning:
    if first == StatusGuardCall:
      return ""
    return
      name & " returns " & StatusType & " but does not begin with " & StatusGuardCall &
      " (first statement: " & first & ")"
  if first.startsWith(GuardCall) or first == GuardVoidCall:
    return ""
  name & " does not begin with the guard (first statement: " & first & ")"

proc exportcInventory(
    source: string, statusReturning: HashSet[string]
): tuple[names: HashSet[string], violations, unguarded: seq[string]] =
  ## Collects every exported C name in ``source``, reports the pragma
  ## lists that are missing one of the four mandatory pragmas, and the
  ## exports that break the guard rule. ``statusReturning`` names the
  ## functions the header declares as returning ``jmap_status``.
  var names = initHashSet[string]()
  var violations: seq[string] = @[]
  var unguarded: seq[string] = @[]
  var idx = source.find(ExportcMarker)
  while idx >= 0:
    let nameStart = idx + ExportcMarker.len
    let nameEnd = source.find('"', nameStart)
    let pragmaEnd = source.find(PragmaEnd, nameStart)
    if nameEnd < 0 or pragmaEnd < 0:
      stderr.writeLine "H18: unterminated exportc pragma at offset " & $idx
      quit(2)
    let name = source[nameStart ..< nameEnd]
    let pragma = source[idx ..< pragmaEnd]
    names.incl(name)
    for required in RequiredPragmas:
      if required notin pragma:
        violations.add(name & " is missing " & required)
    let finding = guardFinding(name, procBody(source, pragmaEnd), statusReturning)
    if finding.len > 0:
      unguarded.add(finding)
    idx = source.find(ExportcMarker, pragmaEnd)
  (names: names, violations: violations, unguarded: unguarded)

proc declaredFunctions(): tuple[names, statusReturning: HashSet[string]] =
  ## The names of every function ``include/jmap_client.h`` declares, and
  ## of those among them that return ``jmap_status``.
  var names = initHashSet[string]()
  var statusReturning = initHashSet[string]()
  for decl in parseHeader(readHeaderSource(RepoRoot)):
    case decl.section
    of secFunctions:
      names.incl(decl.name)
      if decl.returnType == StatusType:
        statusReturning.incl(decl.name)
    of secMacros, secTypes, secEnums:
      discard
  (names: names, statusReturning: statusReturning)

proc reportAll(label: string, names: seq[string]) =
  ## Prints one classified group of names, sorted for a stable report.
  if names.len == 0:
    return
  stderr.writeLine ""
  stderr.writeLine "  " & label
  for name in names.sorted():
    stderr.writeLine "    " & name

proc main() =
  ## Compares the two inventories in both directions, audits the pragma
  ## lists, and exits non-zero on any divergence.
  let (declared, statusReturning) = declaredFunctions()
  let (exported, violations, unguarded) =
    exportcInventory(nimSources(), statusReturning)
  # Two empty inventories agree, and agreeing on nothing is how a gate
  # stops being one: a scan that finds no exportc and a parse that finds
  # no declaration would report a clean match. Neither side is ever
  # legitimately empty, so an empty one is a broken input, not a result.
  if exported.len == 0:
    stderr.writeLine "H18: no exportc found under src/ — with nothing to compare"
    stderr.writeLine "this gate would pass on nothing."
    quit(2)
  if declared.len == 0:
    stderr.writeLine "H18: include/jmap_client.h declares no functions — with"
    stderr.writeLine "nothing to compare this gate would pass on nothing."
    quit(2)
  let missing = toSeq(exported - declared)
  let extra = toSeq(declared - exported)
  if violations.len == 0 and unguarded.len == 0 and missing.len == 0 and extra.len == 0:
    echo "H18 C header inventory: ",
      exported.len, " symbols match the header, each guarded as its class requires"
    return

  stderr.writeLine "H18 C header inventory mismatch."
  reportAll("PRAGMA (an exportc without the full four-pragma list):", violations)
  reportAll("GUARD (an export whose first statement breaks the guard rule):", unguarded)
  reportAll("MISSING from include/jmap_client.h (exported, undeclared):", missing)
  reportAll("EXTRA in include/jmap_client.h (declared, not exported):", extra)
  stderr.writeLine ""
  stderr.writeLine "A GUARD finding is fixed in src/jmap_client.nim. For the rest:"
  stderr.writeLine "The header is hand-written: add, remove or rename the declaration"
  stderr.writeLine "in include/jmap_client.h to match the Nim exports, then run:"
  stderr.writeLine "    just snapshot-c-header   # rewrites tests/wire_contract/c-header.txt"
  quit(1)

when isMainModule:
  main()
