# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The counting allocator of ``mmemshim.c``, bound for the memory tests.
## Importing this module puts it in front of libc for the whole program.
## Counts are octets requested, not what libc hands out.

{.push raises: [].}

when not defined(useMalloc):
  {.
    error:
      "mmemshim needs -d:useMalloc: Nim's own allocator takes its memory from " &
      "the system in large chunks, so the shim would see none of the blocks"
  .}

{.compile: "mmemshim.c".}
{.passL: "-Wl,--wrap=malloc,--wrap=calloc,--wrap=realloc,--wrap=free".}

proc cShimLive(): clong {.importc: "shim_live", cdecl.}
  ## The C counter behind ``shimLive``.

proc cShimPeak(): clong {.importc: "shim_peak", cdecl.}
  ## The C counter behind ``shimPeak``.

proc cShimCalls(): clong {.importc: "shim_calls", cdecl.}
  ## The C counter behind ``shimCalls``.

proc cShimMark() {.importc: "shim_mark", cdecl.} ## The C side of ``shimMark``.

proc shimLive*(): int =
  ## Octets requested and not yet freed.
  int(cShimLive())

proc shimPeak*(): int =
  ## The most ``shimLive`` has been since the last ``shimMark``.
  int(cShimPeak())

proc shimCalls*(): int =
  ## Allocations and reallocations since the program began.
  int(cShimCalls())

proc shimMark*() =
  ## Starts a new peak at what is live now.
  cShimMark()
