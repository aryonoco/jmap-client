# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

{.push raises: [].}
{.experimental: "strictCaseObjects".}

## The Nim side of the library's lifecycle: whether the runtime has
## started, the two process-wide setters, and teardown. In the shipped
## library all of it lives in ``jmc_runtime.c``, because it must work
## before the Nim runtime exists; these procs only forward to it. Every
## one of them runs before ``jmcNimMain`` may have, so none may allocate
## or touch a Nim global.
##
## The runtime file is compiled only under ``-d:jmcRuntime``, which the
## library build passes. A Nim program that imports ``jmap_client``,
## including one that wraps it in a shared library of its own, has
## started its runtime from its own ``main`` and gets the stubs instead:
## it must not have the renamed ``NimMain`` or the runtime file pulled
## into its build.

type
  RuntimeState* = enum
    ## The two states a call can find. Unstarted is never seen: entering
    ## starts the runtime.
    rsStarted
    rsFinalised

  FatalHandler* = proc(userdata: pointer, reason: cstring) {.cdecl, raises: [].}
    ## The C ``jmap_fatal_fn_t``.

when defined(jmcRuntime):
  when not defined(library):
    {.
      error:
        "-d:jmcRuntime is for the library build alone (--app:lib or --app:staticlib)"
    .}

  {.compile("jmc_runtime.c", "-DJMC_RUNTIME_FILE").}

  proc jmcEnter(): cint {.importc: "jmc_enter", cdecl.}
  proc jmcSetAllocator(allocator: pointer): cint {.importc: "jmc_set_allocator", cdecl.}
  proc jmcSetFatalHandler(
    handler: FatalHandler, userdata: pointer
  ): cint {.importc: "jmc_set_fatal_handler", cdecl.}

  proc jmcGlobalCleanup() {.importc: "jmc_global_cleanup", cdecl.}

  proc enterLibrary*(): RuntimeState =
    ## Starts the runtime on the first call from any thread; afterwards
    ## only reads the lifecycle state.
    if jmcEnter() == 1: rsStarted else: rsFinalised

  proc setAllocator*(table: pointer): cint =
    ## ``table`` is a ``const jmap_allocator_t *``; the runtime file
    ## validates and copies it.
    jmcSetAllocator(table)

  proc setFatalHandler*(handler: FatalHandler, userdata: pointer): cint =
    ## The runtime file holds the handler, so it can run with no Nim
    ## runtime at all.
    jmcSetFatalHandler(handler, userdata)

  proc globalCleanup*() =
    ## Tears the runtime down if it started; never starts it.
    jmcGlobalCleanup()

  proc libcFree*(p: pointer) {.importc: "jmc_libc_free", cdecl.}
    ## Releases a buffer the host allocated with libc. The forced include
    ## rewrites every ``free`` in the library to the host's ``free_fn``,
    ## which never saw this pointer; only the runtime file still reaches
    ## libc's own.

else:
  const MisuseStatus = cint(5)
    ## ``JMAP_E_MISUSE``: the stubs have no runtime file to install into.

  proc enterLibrary*(): RuntimeState =
    ## A program with its own ``main`` started its runtime before any
    ## call could arrive, and nothing here can finalise it.
    rsStarted

  proc setAllocator*(table: pointer): cint =
    ## Without the runtime file there are no trampolines to route
    ## through, so no table can be honoured.
    discard table
    MisuseStatus

  proc setFatalHandler*(handler: FatalHandler, userdata: pointer): cint =
    ## Without the runtime file there is nothing that would call it.
    discard handler.isNil
    discard userdata
    MisuseStatus

  proc globalCleanup*() =
    ## The program's own exit tears its runtime down.
    discard

  proc libcFree*(p: pointer) {.importc: "free", header: "<stdlib.h>".}
    ## Without the forced include nothing rewrites ``free``, so libc's own
    ## is the one to call.
