# Serialisation Patterns

Encoders are pure `func toJson` over `std/json`, for what the client
sends. Decoders are `readValue` overloads on `JmapReader`, in reader
modules, reached through the decode doors. No `std/json` tree exists on
the receive path.

---

# Encoding (send side)

`{.push raises: [], noSideEffect.}` is on every `serde_*.nim` module.

## Object toJson

```nim
func toJson*(c: Comparator): JsonNode =
  ## RFC 8620 §5.5. ``isAscending`` follows ``direction``.
  var node = %*{"property": $c.property}
  emitSortDirection(node, c.direction)
  for col in c.collation:
    node["collation"] = %($col)
  return node
```

**Distinct types**: render with `$id` (or unwrap with `string(id)`) before
passing to `%`; the `%` operator does not unwrap distinct types.

## Enum serialisation

For string-backed enums, `$` returns the **backing string**, not the
symbol name, so `%` (which calls `$`) already gives the wire value:

```nim
type MethodErrorType = enum
  metServerFail = "serverFail"
  metInvalidArguments = "invalidArguments"

# $metServerFail == "serverFail"; %metServerFail == JString("serverFail")
```

`symbolName()` (from `std/enumutils`) returns the Nim identifier
(`"metServerFail"`). Do not confuse the two. Open enums keep the raw
string beside the kind (`rawType`, `rawName`) and emit that, so an
unknown value round-trips.

## Invocation as a 3-element JSON array

RFC 8620 §3.2: an invocation is an array, not an object. The request side
keeps `JsonNode` arguments; that is the send side.

```nim
func toJson*(inv: Invocation): JsonNode =
  ## ``rawName`` keeps an unknown method name as sent.
  return %*[inv.rawName, inv.arguments, $inv.methodCallId]
```

The response side is a different type, `ResponseInvocation`: name, call
id, and the **span** of the arguments in the body, decoded only when a
handle's result is asked for.

## Optional fields (encoding)

Emit a member only when present; `Opt`'s `items` yields 0 or 1 values:

```nim
for createdIds in r.createdIds:
  var ids = newJObject()
  for k, v in createdIds:
    ids[$k] = %($v)
  node["createdIds"] = ids
```

## Referencable fields (`#` prefix)

Result references use `#`-prefixed member names (RFC 8620 §3.7):

```nim
func referencableKey*[T](fieldName: string, r: Referencable[T]): string =
  for _ in r.asReference:
    return "#" & fieldName
  return fieldName
```

---

# Decoding (receive side)

A reader module starts with:

```nim
{.push raises: [].}
{.experimental: "strictCaseObjects".}

import ../serialisation/read_core
import ../serialisation/read_primitives

{.pragma: rd, raises: [IOError, JmapReadError].}
```

It is imported only by another reader module or by a door
(`serialisation/decode.nim`, `protocol/decode_methods.nim`,
`mail/decode_mail.nim`). H23 (`just lint-reader-modules`) holds that, and
that no reader holds a cast or imports `std/json`.

## Entering: the doors

```nim
# pure, in a func:
let decoded = ?decodeBody[Session](body, limits)        # Decoded[Session]
let session = decoded.value
# a method result from its slice of the body:
let got = decodeMethod(GetResponse[Email], body, span, limits)
```

A door returns `Result[Decoded[T], DecodeError]`; `DecodeError` holds a
`SerdeViolation` with its JSON Pointer path and the octet offset in the
whole body. `toJmapError` lifts it: `svkLimit` becomes `jeLimit`, the rest
`jeProtocol`. Inside a door, bind with `let` before `ok(…)`, never
`ok(decode(…))` (Nim #26094).

## Record reader

A plain record whose member names are its wire names reads through
`readRecord`: `Opt` members are optional, every other member required,
unknown members skipped, a repeated member's last value kept. Read the
wire pieces into a private wire object, then call the smart constructor:

```nim
type ThreadWire = object ## the members as sent
  id*: Id
  emailIds*: seq[Id]

proc readValue*(r: var JmapReader, v: var thread.Thread) {.rd.} =
  let before = r.heldOctets
  var wire = default(ThreadWire)
  r.readRecord(wire)
  let wireOctets = r.heldOctets - before
  r.charge(wireOctets)                  # the constructor copies: charge first
  var outcome = parseThread(wire.id, wire.emailIds)
  case outcome.isOk
  of true:
    v = move(outcome.unsafeValue)       # through the var, never `result`
  of false:
    r.failInner(move(outcome.unsafeError))  # a violation at this path
  r.refund(wireOctets)

template expectedKind*(T: type thread.Thread): JsonKind =
  discard $T
  jkObject
```

Every type that can sit in an `Opt` needs an `expectedKind` template.

## String-backed types

One line gives the reader, the map-key reader and the expected kind,
through the lenient server-side parser:

```nim
defineStringReader(Id, parseIdFromServer)
```

## Walking an object

A type with its own wire shape walks it. `forMembers` checks the kind,
gives the member name as `key` (valid only until the body reads a value)
and needs the body to read or `skipValue` every value. `forElements` does
the same for arrays with an `index`. Count first, charge, allocate once:

```nim
proc readTrueSet*[T](r: var JmapReader, label: string, v: var WireSet[T]) {.rd.} =
  mixin readKey
  r.expectKind(jkObject)
  let count = r.countAhead()            # the scanner counts; nothing allocated
  r.charge(wireSetOctets(T, count))     # the items and the index, before either
  var items = newSeqOfCap[T](count)
  r.forMembers(wireKey):
    if items.len >= count:
      r.failWith(SerdeViolation(
        kind: svkSyntax, syntaxDetail: "more items than the scanner counted"))
    var item = default(T)
    r.withMember(wireKey):              # the path, for any violation inside
      readKey(r, wireKey, item)
      r.readTrue(label)
    items.add move(item)
  v = wireSetFromOwned(move(items))
```

A case object is read the same way: read the members into a wire object
(or collect them by name), then build the arm from a literal
discriminator per branch. An unknown value of an open enum lands in its
catch-all arm with the raw string.

## The optional rule

An `Opt[T]` member that is absent, `null` or of the wrong JSON kind reads
as none, silently; the wrong-kind value is skipped unread. A member the
wire may omit that the type holds with a default reads as its default.
Only the JSON kind is forgiven: a string that is not a date, or a list
with a bad element, is a violation. Where RFC 8620 or RFC 8621 give
`null` a meaning, the type is `FieldEcho[T]` (absent, `null`, value); a
wrong kind there reads as absent.

```nim
proc readValue*[T](r: var JmapReader, v: var Opt[T]) {.rd.} =
  mixin readValue, expectedKind
  let k = r.kind()
  if k == jkNull:
    r.readNull()
    v = Opt.none(T)
  elif k != expectedKind(T):
    r.skipValue()
    v = Opt.none(T)
  else:
    var item = default(T)
    readValue(r, item)
    v = Opt.some(move(item))
```

## Charging

The memory budget is an upper bound on the octets one decode call
requests from the allocator, so every allocation is charged **by
capacity, before** it is made:

- strings: the scanner measures between the quotes (`stringOctets`);
- lists: `countAhead`, then `seqOctets`, then `newSeqOfCap`;
- maps and sets: `wireMapOctets` / `wireSetOctets`, then
  `wireMapFromOwned` / `wireSetFromOwned`;
- whatever a smart constructor copies, its refusal included, before the
  call; `refund` what is freed.

Never let a container grow, and never use `std/tables` or `std/sets` for
what the decoder fills.

## Numbers

Integers are read from the lexer's token by the reader itself: a number
with a fraction or an exponent is the wrong kind for an integer target,
and one outside the 64-bit range is refused. Range types (`UnsignedInt`,
`Int`) go through their smart constructors. There is no float reader.

## Scope

A generic finds a reader where it is instantiated, and Nim reuses an
instance made earlier in another module. A reader module imports and
`export`s every reader module whose readers it reaches only through a
generic, or it compiles only in some import orders.

## In tests

`tests/mdecode.nim`: `fromWire(T, %*{…})` renders the literal to text and
decodes through a door; `fromWireText(T, text)` takes text. Captured
fixtures feed their text straight in.
