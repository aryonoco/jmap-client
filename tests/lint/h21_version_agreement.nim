# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## H21 — one version, stated five times.
##
## The nimble file, the header's three ``JMAP_CLIENT_VERSION_*`` macros,
## the string ``jmap_version()`` returns, the shared library's SONAME and
## its symbol version node each state the library's version, and nothing
## else holds them to each other. A consumer compiles against the
## macros, the dynamic linker matches on the SONAME and the version
## node, and a program that asks at run time reads ``jmap_version()``;
## any two of them disagreeing means one of those parties is told
## something false.
##
## Run as ``h21_version_agreement <outdir>``, where ``<outdir>`` is a
## directory ``scripts/build_library.sh`` filled. The nimble version is
## the reference: each other statement is compared with it in turn, and
## the first that disagrees is named. A value that cannot be read fails
## the lint, so a missing tool or library never passes as agreement.

import std/[dynlib, os, osproc, strutils]
import ../../scripts/render_c_header

const
  RepoRoot = currentSourcePath().parentDir.parentDir.parentDir
  NimbleFile = "jmap_client.nimble"
  LibName = "libjmap_client.so"
  MacroParts = [
    "JMAP_CLIENT_VERSION_MAJOR", "JMAP_CLIENT_VERSION_MINOR",
    "JMAP_CLIENT_VERSION_PATCH",
  ]

type
  Statement = object ## One place the version is written down, and what it says there.
    source*: string
    value*: string

  JmapVersionFn = proc(): cstring {.cdecl, gcsafe, raises: [].}

proc fail(msg: string) {.noreturn.} =
  ## Stops the lint with a diagnostic naming what went wrong.
  quit("H21: " & msg, 1)

proc readText(path: string): string =
  ## Reads a file, failing the lint if it cannot be read.
  try:
    readFile(path)
  except IOError, OSError:
    fail("cannot read " & path)

proc run(cmd: string, args: openArray[string]): string =
  ## Runs a binutils tool and returns its output. A tool that fails or
  ## is missing fails the lint rather than yielding an empty answer.
  var output = ""
  var code = 0
  try:
    (output, code) = execCmdEx(quoteShellCommand(@[cmd] & @args), options = {poUsePath})
  except OSError, IOError, ValueError:
    fail("cannot run " & cmd & ": " & getCurrentExceptionMsg())
  if code != 0:
    fail(cmd & " exited " & $code & ": " & output.strip())
  output

proc nimbleVersion(): Statement =
  ## The reference: the version the nimble file declares.
  for line in readText(RepoRoot / NimbleFile).splitLines():
    let fields = line.split('=', maxsplit = 1)
    if fields.len == 2 and fields[0].strip() == "version":
      let value = fields[1].strip().strip(chars = {'"'})
      if value.len > 0:
        return Statement(source: NimbleFile, value: value)
  fail(NimbleFile & " has no version line")

proc headerVersion(): Statement =
  ## The three macros, through the parser the header gates use.
  let declarations = parseHeader(readHeaderSource(RepoRoot))
  var parts: seq[string] = @[]
  for name in MacroParts:
    var found = ""
    for declaration in declarations:
      if declaration.section == secMacros and declaration.name == name:
        let fields = declaration.lines[0].splitWhitespace()
        if fields.len == 2:
          found = fields[1]
    if found.len == 0:
      fail(HeaderRelPath & " has no value for " & name)
    parts.add(found)
  Statement(source: HeaderRelPath, value: parts.join("."))

proc runtimeVersion(lib: string): Statement =
  ## What a program asking at run time is told. The library is loaded
  ## into this process: it exports nothing but the header's functions,
  ## so its runtime cannot collide with this program's.
  let handle = loadLib(lib)
  if handle.isNil:
    fail("cannot load " & lib)
  let sym = handle.symAddr("jmap_version")
  if sym.isNil:
    fail(lib & " does not export jmap_version")
  let value = $cast[JmapVersionFn](sym)()
  if value.len == 0:
    fail("jmap_version() in " & lib & " returned an empty string")
  Statement(source: "jmap_version() in " & lib, value: value)

proc soname(lib: string): string =
  ## The SONAME the dynamic linker records in a consumer.
  for line in run("readelf", ["-d", lib]).splitLines():
    if "(SONAME)" in line:
      let first = line.find('[')
      let last = line.rfind(']')
      if first >= 0 and last > first:
        return line[first + 1 ..< last]
  fail(lib & " has no SONAME")

proc versionNode(lib: string): string =
  ## GNU ld defines one absolute symbol named after each version node.
  var nodes: seq[string] = @[]
  for line in run("nm", ["-D", "--defined-only", lib]).splitLines():
    let fields = line.splitWhitespace()
    if fields.len == 3 and fields[1] == "A":
      nodes.add(fields[2])
  if nodes.len != 1:
    fail(lib & " has " & $nodes.len & " version nodes, want 1: " & nodes.join(" "))
  nodes[0]

proc majorMinor(version: string): string =
  ## The part of the version the SONAME and the version node carry.
  let parts = version.split('.')
  if parts.len != 3:
    fail("version " & version & " is not MAJOR.MINOR.PATCH")
  parts[0] & "." & parts[1]

proc main() =
  ## Compares each statement with the nimble version, in turn.
  if paramCount() != 1:
    fail("usage: h21_version_agreement <outdir>")
  let lib = paramStr(1) / LibName
  let reference = nimbleVersion()
  let abi = majorMinor(reference.value)
  # SONAME and node carry only MAJOR.MINOR, so each is compared with
  # what the reference version says it should be, written out whole.
  let statements = [
    headerVersion(),
    runtimeVersion(lib),
    Statement(source: "SONAME of " & lib, value: soname(lib)),
    Statement(source: "version node of " & lib, value: versionNode(lib)),
  ]
  let expected =
    [reference.value, reference.value, "libjmap_client.so." & abi, "JMAP_" & abi]
  for i, statement in statements:
    if statement.value != expected[i]:
      fail(
        "version disagreement: " & statement.source & " says " & statement.value &
          " but " & reference.source & " (version " & reference.value & ") means " &
          expected[i]
      )
  echo "H21: version " & reference.value & " agrees in all five places"

when isMainModule:
  main()
