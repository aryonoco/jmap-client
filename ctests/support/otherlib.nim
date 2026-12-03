# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## A second, unrelated Nim library for the link tests. It is built the
## way any third party would build one, with its own runtime, its own
## ``NimMain`` and nothing localised, so a program that links it beside
## jmap shows whether jmap's runtime collides with someone else's. The
## thread-local and the allocation make it touch the parts of the
## runtime that collide: thread-local storage and the heap.

{.push raises: [].}

var width {.threadvar.}: int

proc otherAnswer(): cint {.exportc: "other_answer", dynlib, cdecl.} =
  if width == 0:
    width = 7
  let s = newString(width)
  result = cint(s.len)
