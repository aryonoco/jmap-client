# Memory, Lifecycle, Strings, and Handles

Patterns for implementing the body of exported procs. Consult when writing
a new handle `_new` / `_free` pair, returning strings, or handling errors.


## String Handling

`cstring` is literally `char*` (a magic Nim type, not a wrapper). Under
ARC the backing `NimStringV2` payload pointer is freed deterministically
at scope exit via `=destroy`. A `cstring` pointing into a local `string`
becomes dangling the moment the scope ends.

Convert `cstring` parameters to `string` immediately on entry:

```nim
let s = $cParam   # allocates a new Nim string, safe to keep
```

`--warningAsError:CStringConv` catches dangerous implicit conversions at
compile time.

### Pattern A: Caller-Allocated Buffer (exception, not default)

The C caller provides a buffer and the Nim proc copies into it. Reserved
for bulk payloads a caller genuinely wants in its own memory; the default
for every read accessor is Pattern B. Whatever the payload, the operation
reports the required size and never truncates silently -- a silently
truncated buffer is a data-loss bug the caller cannot detect.

```nim
proc jmapEmailBodyCopy(email: pointer, buf: cstring, bufLen: csize_t,
    required: ptr csize_t): cint
    {.exportc: "jmap_email_body_copy", dynlib, cdecl, raises: [].} =
  if email.isNil or buf.isNil or required.isNil:
    return cint(ord(jsMisuse))
  let e = cast[ptr JmapEmailObj](email)
  let body = e[].bodyText
  required[] = csize_t(body.len + 1)          # including the NUL
  if csize_t(body.len + 1) > bufLen:
    return cint(ord(jsMisuse))                # too small -- size reported, retry
  copyMem(buf, body.cstring, body.len + 1)
  return cint(ord(jsOk))
```

### Pattern B: Handle-Owned Storage (default)

The owning object keeps the Nim `string` alive; the returned `cstring`
borrows from it. Nothing a read accessor returns is ever freed by the
caller, so there is one ownership rule to remember rather than one per
accessor. The header documents the invalidation window on every accessor
whose window is narrower than the owning handle's lifetime.

```nim
type ErrorSlot = object
  status: JmapStatus
  message: string ## handle-owned storage backing the const char* borrow
  wireErrorType: string ## likewise, for jmap_errtype

type JmapClientHandle = object
  ## L5-owned wrapper: what a C `jmap_client*` points at. It holds the
  ## L4 `JmapClient` ref (whose object type is private to
  ## internal/client.nim) plus this handle's error slot.
  client: JmapClient
  err: ErrorSlot ## most recent failure on THIS handle -- never a threadvar

proc jmapErrmsg(client: pointer): cstring
    {.exportc: "jmap_errmsg", dynlib, cdecl, raises: [].} =
  ## Borrow valid until the next fallible call on this handle or
  ## jmap_client_free -- sqlite3_errmsg semantics.
  if client.isNil:
    return cstring"null client handle"
  let c = cast[ptr JmapClientHandle](client)
  if c[].err.status == jsOk:
    return cstring"no error"
  c[].err.message.cstring
```

**Never `{.threadvar.}` storage.** A borrow anchored to an object the
caller holds has a validity window the caller can reason about and control
by holding the object; a TLS slot's window depends on which thread ran
which unrelated call, which is exactly how OpenSSL-style last-error state
produces cross-thread contamination bugs.


## Memory Ownership (ARC)

ARC = deterministic destruction, no GC pauses, no GC thread.

**`createShared(T)`** allocates a zero-initialised block on the shared
heap and returns `ptr T` -- untracked by ARC, no `RefHeader`, no
reference count.

**`new(T)`** returns `ref T` with an ARC `RefHeader` (reference count
field). ARC tracks and frees it when the refcount drops to zero.
Unsuitable for opaque handles: the only reference lives in C, where ARC
cannot see it, so the object would be freed while the caller still holds
the pointer.

**`create(T)` / `dealloc` are the wrong pair here.** Both are documented
thread-local -- `lib/system/memalloc.nim` says "The allocated memory
belongs to its allocating thread!" of `create` and "The freed memory must
belong to its allocating thread!" of `dealloc`, each pointing at the
`Shared` variant for cross-thread use. The C contract lets a consumer
hand a handle to another thread and free it there, so a handle box cannot
live on the thread-local heap. `createShared` and `deallocShared` carry
no such restriction, and are correct whether or not the build defines
`-d:useMalloc`.

**Rule: whoever allocates, frees.** Provide `_new`/`_free` pairs.

The `T` is always an L5-owned wrapper object, never an L4 type: the L4
handles (`JmapClient`, `Transport`) are `ref`s over objects private to
their defining modules, so `createShared` cannot name them from
`src/jmap_client.nim`.

```nim
let p = createShared(JmapClientHandle)   # zeroed, unmanaged ptr T
p[].client = connected                    # the L4 ref this wrapper owns
```

Before calling `deallocShared`, you MUST call `` `=destroy`(p[]) `` to run
Nim destructors on managed fields (`string` and `seq` payloads).
Deallocation releases only the wrapper's own bytes, so forgetting
`` `=destroy`(p[]) `` leaks every managed field, including the L4 `ref`
whose drop is what closes the transport.


## Opaque Handle Lifecycle

C consumers never see Nim type internals. Every handle is a per-object
`_new`/`_free` pair rather than an arena or a session-wide allocator, so a
consumer frees exactly what it created, in any order.

### New

Fallible construction returns a status and writes the handle through an
out-parameter -- never NULL-as-error, which cannot distinguish "bad
argument" from "network down".

```nim
proc jmapClientNew(sessionUrl, username, password: cstring,
    transport: pointer, outClient: ptr pointer): cint
    {.exportc: "jmap_client_new", dynlib, cdecl, raises: [].} =
  # The guard first: it starts the runtime on the first call, and after
  # jmap_global_cleanup answers misuse without touching anything, since
  # every path below would run against a torn-down runtime.
  guardStarted(cint(ord(jsMisuse)))
  if sessionUrl.isNil or username.isNil or password.isNil or
      outClient.isNil:
    return cint(ord(jsMisuse))
  # NULL transport selects the built-in one -- C has no default
  # arguments, so the two Nim `connect` overloads collapse into one C
  # entry point with an explicit selector. L5 wraps the one-shot; it
  # never re-assembles what `connect` does.
  let connected =
    if transport.isNil:
      connect($sessionUrl, $username, $password)
    else:
      connect($sessionUrl, $username, $password,
              cast[ptr JmapTransportHandle](transport)[].transport)
  if connected.isErr:
    return cint(ord(statusOf(connected.error.kind)))  # no handle yet
  let p = createShared(JmapClientHandle)
  p[].client = connected.get()
  outClient[] = p
  return cint(ord(jsOk))
```

`connect` returns `Result[JmapClient, JmapError]` and fetches nothing:
the session is fetched lazily on first use, which is why
`jmap_client_new` does no network IO and an unreachable server surfaces
on the first operation instead.

### Accessor (Borrowed Pointer)

Per-field getters are total and infallible, so they return the value
directly: a `cstring` borrowing from the object that owns the view,
valid until that object is freed. There is no status to report and
nothing for the caller to free.

```nim
proc jmapMailboxName(view: pointer): cstring
    {.exportc: "jmap_mailbox_name", dynlib, cdecl, raises: [].} =
  ## Borrow into the result object this view belongs to: invalidated by
  ## jmap_mailboxes_free on that result, never freed by the caller.
  if view.isNil: return nil
  let mb = cast[ptr JmapMailboxView](view)
  return mb[].name.cstring
```

### Free

```nim
proc jmapClientFree(handle: pointer)
    {.exportc: "jmap_client_free", dynlib, cdecl, raises: [].} =
  if handle.isNil: return
  let p = cast[ptr JmapClientHandle](handle)
  `=destroy`(p[])    # drops the L4 ref (closing the transport) and
                     # runs destructors for string/seq fields
  deallocShared(handle)
```


## Collection Accessor Pattern

Nim `seq`/`string` are managed types (internal layout: `len` + `ptr payload`).
Never expose directly. Use count + indexed borrow, then per-field
getters on the borrowed view -- **never a JSON string**: `char *json`
parameters and return values are forbidden, because they move the schema
out of the type system into text no compiler checks and force every
consumer to link a JSON parser to read a field.

```nim
proc jmapMailboxesCount(res: pointer): csize_t
    {.exportc: "jmap_mailboxes_count", dynlib, cdecl, raises: [].} =
  if res.isNil: return 0
  let r = cast[ptr JmapMailboxesResult](res)
  return csize_t(r[].items.len)

proc jmapMailboxesAt(res: pointer, idx: csize_t): pointer
    {.exportc: "jmap_mailboxes_at", dynlib, cdecl, raises: [].} =
  ## NULL when out of range -- a bounds miss is never a defect, and the
  ## view it would return is a borrow, so there is no status to report.
  if res.isNil: return nil
  let r = cast[ptr JmapMailboxesResult](res)
  if idx >= csize_t(r[].items.len): return nil
  return addr r[].items[int(idx)]

proc jmapMailboxUnread(view: pointer): uint32
    {.exportc: "jmap_mailbox_unread", dynlib, cdecl, raises: [].} =
  if view.isNil: return 0
  let mb = cast[ptr JmapMailboxView](view)
  return mb[].unreadEmails
```


## Error Handling Pattern

FFI procs pattern-match on `Result` values (not `try/except`) and record
the failure on the handle the call was made on:

```nim
proc jmapDoSomething(client: pointer, ...): cint
    {.exportc: "jmap_do_something", dynlib, cdecl, raises: [].} =
  if client.isNil:
    return cint(ord(jsMisuse))         # no handle -> code-granular only
  let c = cast[ptr JmapClientHandle](client)
  let r = internalOperation(c, ...)
  if r.isErr:
    return recordError(c, r.error)     # stores kind + message, returns status
  # use r.get() ...
  return cint(ord(jsOk))
```

No `clearLastError()` prologue: `recordError` overwrites the slot
unconditionally, so the slot always describes the most recent failing
call on that handle (`sqlite3_errmsg` semantics), and a success leaves a
stale message that the status code already tells the caller to ignore.
This is deliberate -- a clear-then-call protocol is one the caller can
forget, and forgetting it is how a stale diagnostic gets attributed to an
unrelated call.

Failure *before* a handle exists (`jmap_client_new` rejecting its
arguments) reports through the status code alone -- `jmap_strerror`
supplies the text. That is the one place diagnostics are code-granular
rather than message-granular, and it is the price of holding all state on
handles rather than in a global.

`JmapStatus`, `statusOf`, `recordError`, `jmap_errmsg`, and
`jmap_strerror` are in [export-and-types.md](export-and-types.md).


## Library Start-up

There is no init call. The runtime is started by the first call to any
export that starts it, from any thread, once. `NimMain` under ARC calls
`PreMain()` (system init + module `DatInit` functions) then
`NimMainInner()` (module top-level code); it is not thread-safe, and
calling it twice re-runs all module top-level code, corrupting state.
The library therefore never exposes it: the build renames it with
`--nimMainPrefix:jmc`, so a second Nim library in the process cannot
interpose it, and `src/jmap_client/internal/jmc_runtime.c` calls it
once, inside `pthread_once`. The runtime file is C because the allocator
table and the fatal handler must work before any Nim runtime exists.

**Five exports never start the runtime** and touch no Nim runtime state:
`jmap_version`, `jmap_strerror`, `jmap_global_set_allocator`,
`jmap_global_set_fatal_handler` and `jmap_global_cleanup`. They must stay
allocation-free: the allocator hooks go live at a successful set, and an
allocation through libc that is later freed through a hook hands the host
a pointer it never made.

**Every other export begins with the guard**, accessors and `_free`
functions included. It is one of two templates in `src/jmap_client.nim`:

```nim
proc jmapClientNew(...): cint
    {.exportc: "jmap_client_new", dynlib, cdecl, raises: [].} =
  guardStarted(cint(ord(jsMisuse)))   # a status: misuse after cleanup
  ...

proc jmapClientFree(client: ptr JmapClientHandle)
    {.exportc: "jmap_client_free", dynlib, cdecl, raises: [].} =
  guardStartedVoid()                  # returns nothing after cleanup
  ...
```

`guardStarted(absent)` calls `enterLibrary()`, which starts the runtime
if this is the first call and reports whether cleanup has already run;
if it has, the export returns `absent` -- `JMAP_E_MISUSE` for a status,
what the export answers for a NULL handle for an accessor -- before
reading the handle it was given, which points into a torn-down runtime.
`guardStartedVoid()` is the same for an export that returns nothing. H18
(`just lint-c-header`) fails an export that does not begin with one of
them and is not one of the five, and an export the header declares as
returning `jmap_status` whose guard is anything but
`guardStarted(asCint(jsMisuse))`. Do not add a new `{.exportc.}` that
starts with anything else.

**Lifecycle**, process-wide: Unstarted (allocator table open) -> Started
(the initialiser sealed the table, installed the fatal hooks, ran the
renamed `NimMain`) -> Finalised (`jmap_global_cleanup()` ran). The
runtime is never restarted. `jmap_global_cleanup()` is optional, belongs
at process exit, needs every handle freed first and no other thread
inside the library; from Unstarted it finalises without starting, from
Started it runs `NimDestroyGlobals`, and a second call is a no-op.

**The allocator.** `jmap_global_set_allocator` can succeed once, only
before the first starting call, because starting seals the table. A
forced include (`jmc_redirect.h`) rewrites every C `malloc`, `calloc`,
`realloc`, `free` and `strdup` the library compiles to a trampoline that
calls the host's hooks, or libc's if none were set. So:

- Never hand the library a pointer libc allocated and expect it to free
  it, and never free one a libc function allocated for Nim. `realpath`,
  `getline`, `getcwd`, `asprintf` and similar return malloc'ed buffers; a
  `free` of one would reach the host's `free_fn` unseen. H22
  (`just lint-banned-imports`) bans the standard modules that do this.
  When a libc buffer must be released, use `libcFree` from
  `internal/runtime.nim`.
- A buffer a host callback returns (`jmap_send_fn`) is freed with libc's
  `free`, not the table's, and the header says so.
- Fatal conditions -- true out-of-memory and an internal bug check --
  call the host's fatal callback if one was set, then `abort()`. Nim's
  `outOfMemHook` and `unhandledExceptionHook` are installed before
  `NimMain` for that. Release builds never call `exit()` or write to
  stderr; the library owns no signal disposition (`-d:noSignalHandler`).

`NimDestroyGlobals` is emitted only for `--app:lib` and
`--app:staticlib`, so `runtime.nim` binds the runtime file only under
`-d:jmcRuntime`, which the library build passes and which is an error
outside a library build. Without it `runtime.nim` supplies stubs.
`src/jmap_client.nim` is compiled both ways -- as the library, and
unmodified as the plain executable every test module imports -- and a Nim
program that wraps `import jmap_client` in a shared library of its own
must not get the runtime file or the renamed `NimMain`
(`just lint-runtime-define` holds both).

The library is built by `scripts/build_library.sh` (`just build`,
`just build-release`), not by a bare `nim c`: Nim builds `--app:staticlib
--noMain --nimMainPrefix:jmc`, `ld -r` joins the archive into one object,
`objcopy --keep-global-symbols` localises everything but the header's
functions, and both `libjmap_client.a` and the shared library
(`libjmap_client.so.0.2`, version node `JMAP_0.2`) are made from that one
object, into `bin/debug` and `bin/release`.

## Callbacks

Callback types require explicit `{.cdecl, raises: [].}` annotation.
`{.push raises: [].}` does NOT propagate to proc-type parameters.

```nim
type LogCallback* = proc(msg: cstring) {.cdecl, raises: [].}
```

For effect-polymorphic callbacks (where the callback's effects should be
inferred from the caller), use `{.effectsOf: paramName.}` on the wrapping
proc instead of forcing `{.raises: [].}` on all callback types.


## Thread Safety

- **Handle confinement is the contract:** a handle is used by one thread
  at a time; hand it to another thread by ceasing to use it on the old
  one. Concurrent calls from different threads are safe provided each
  thread uses its own handles. A library that claims blanket thread safety
  and cannot deliver it is worse than one that states a confinement rule
  the consumer can honour.
- Per-handle error state rides that contract: the writer (`recordError`)
  and the reader (`jmap_errmsg`) are on the same thread by construction,
  so the slot needs no TLS and no lock.
- `{.threadvar.}` compiles to `NIM_THREADVAR` (compiler-native TLS) and
  does work on foreign C threads under ARC without Nim thread
  registration -- but it is **forbidden for error state** here, and
  nothing else in this library needs it, because the library keeps no
  ambient configuration and no global callbacks.
- The library holds no cross-handle caches and no module-level mutable
  state beyond the process-wide lifecycle and the two set-once hook
  tables of the runtime file: two `jmap_client` handles in one process
  never observe each other. The domain core
  (Layers 1-3) is pure by pragma.


## Defects and `--panics:on`

`{.raises: [].}` does NOT track Defects (`IndexDefect`,
`NilAccessDefect`, `OverflowDefect`, `DivByZeroDefect`, etc.). From the
Nim manual:

> Exceptions inheriting from `system.Defect` are not tracked with the
> `.raises: []` exception tracking mechanism.

With `--panics:on`, a Defect is never caught, and in every build:
- No Nim stack unwinding
- No `finally` blocks
- No `=destroy` for locals

How the process then ends depends on the build:
- **The shipped library** (`-d:jmcRuntime`): the runtime's unhandled
  exception hook sends it to the host's fatal handler with
  `"internal bug check"`, then `abort()`. No stack trace on stderr, no
  `atexit` handlers, no stdio flushing. A NULL from the allocator takes
  the same road with `"out of memory"`.
- **An executable or testament build** (no `-d:jmcRuntime`): Nim prints
  the stack trace and calls `rawQuit(1)`, which is C `exit(1)`, so
  `atexit` handlers and stdio flushing still run.


## Input Validation

Validate all inputs BEFORE operations that could trigger Defects. Every
indexed accessor on the surface takes the same two guards -- a nil
handle and an out-of-range index -- and answers the absent value rather
than the caller's mistake:

```nim
proc jmapEmailsAt(
    handle: ptr JmapEmailsHandle, i: csize_t
): ptr EmailItem {.exportc: "jmap_emails_at", dynlib, cdecl, raises: [].} =
  ## Out-of-range is NULL, not a defect: pure reads never fail. ``i`` is
  ## compared against the count while both are still ``csize_t``
  ## (unsigned), so a caller's ``SIZE_MAX`` answers NULL instead of
  ## narrowing to ``int`` first and raising a RangeDefect across this
  ## ``raises: []`` boundary.
  if handle.isNil or i >= csize_t(handle[].items.len):
    return nil
  addr handle[].items[int(i)]
```

The width of the comparison is the part that is easy to lose. `SIZE_MAX`
is the ordinary result of an `n - 1` underflow in C caller code, and
narrowing it to `int` before the bounds test raises `RangeDefect` before
the test can reject it -- a Defect no `raises: []` annotation tracks and
no C frame can unwind. Compare while both sides are still unsigned, then
narrow only the index that survived.

A read accessor reports absence by returning NULL, because it has no
status to return and a borrow has no sentinel to spare. A call that
returns `jmap_status` reports the same misuse as `jsMisuse`, with the
answer left untouched in its out-parameter.


## Pre-Ship Checklist

- [ ] Every exported proc has all 4 pragmas (`exportc`, `dynlib`, `cdecl`, `raises: []`)
- [ ] No bare Nim `int` in signatures (it is pointer-sized `NI`)
- [ ] No `cstring` returned from local `string`
- [ ] No `*` on any exported proc -- the C surface is not the Nim surface
- [ ] Four pragmas written inline, never bundled into a custom pragma or a
      `{.push.}` the inventory lint cannot read
- [ ] Every `createShared(T)` has a matching free with `=destroy(p[])` +
      `deallocShared` -- never the thread-local `create` / `dealloc` pair
- [ ] All pointer arguments nil-checked
- [ ] All index arguments bounds-checked before use
- [ ] All `Result` values pattern-matched (not `try/except`)
- [ ] Every failure path returns a `jmap_status` -- no NULL-as-error, no sentinels
- [ ] Every `Err` recorded via `recordError(handle, err)` before returning
- [ ] No `{.threadvar.}`, no `jmap_last_error()`, no global error state
- [ ] Every returned `const char*` is backed by handle-owned storage, with its
      invalidation window documented in the header
- [ ] Enums use `{.size: sizeof(cint).}` with explicit ordinals
- [ ] Built through `scripts/build_library.sh`, never a bare `nim c --app:lib`
- [ ] C header has `extern "C"` guards for C++ consumers
- [ ] The export begins with `guardStarted(absent)` or `guardStartedVoid()`,
      unless it is one of the five that never start the runtime (which
      must then allocate nothing and read no Nim global)
- [ ] No libc-allocated buffer is freed by Nim code, and no banned
      standard module is imported (H22)
- [ ] `just lint-c-header`, `just lint-c-header-snapshot`,
      `just lint-c-header-types` and `just test-c` green


## Further Reading

- `docs/design/17-L5-FFI-Principles.md` -- the C ABI binding design
- `docs/design/14-Nim-API-Principles.md` -- library-wide API principles
- `docs/background/nim-c-abi-guide.md` -- general Nim C ABI guide
