---
name: nim-json-serde
description: "JSON serialisation and deserialisation in this project — encoders are toJson over std/json (send side only: object, case object, enum, Opt[T], Invocation as a JSON array, #-prefixed references); decoders are readValue(r: var JmapReader, v: var T) overloads in read_*.nim reader modules reached through three pure doors (readRecord, forMembers/forElements, the optional rule, charging capacity before allocating, returning through var, WireMap/WireSet, RawJson). Use when writing or reviewing serialisation or decoding code in Nim."
user-invocable: false
---

# JSON Serialisation Reference

This skill complements `.claude/rules/nim-conventions.md` ("Serde
Conventions" and "Readers"). It gives the patterns for both directions.

## Approach

The two directions use different machinery.

- **Encoding (what the client sends).** Pure `func toJson` over
  `std/json`, in the `serde_*.nim` modules (L2) and the builders (L3),
  under `{.push raises: [], noSideEffect.}`. Requests are small, bounded
  and ours. No encoder under `src/` parses JSON text, so the received
  types that hold raw JSON text (the three error types, `/set` and
  `/copy` results, capabilities, `Account`, `Session`) have their
  encoders in test support (`tests/mwire_encode.nim`).
- **Decoding (what the server sends).** No `std/json` tree exists on the
  receive path: `parseJson` and tree `fromJson` appear nowhere under
  `src/` (H23). Each type has a `readValue(r: var JmapReader, v: var T)`
  overload in the `read_*.nim` reader module beside its `serde_*.nim`.
  Readers are `proc` under `{.push raises: [].}`, the one exception to
  L1–L3 purity, because faststreams' stream procs are not `noSideEffect`.
  They are reached only through the pure doors `serialisation/decode.nim`
  (`decodeBody`, `decodeSlice`, `decodeResponse`),
  `protocol/decode_methods.nim` (`decodeMethod`) and
  `mail/decode_mail.nim`, which return `Result[…, DecodeError]`.

## References

- [Patterns for this project](serde-patterns.md): encoders and readers
- [std/json accessor reference](accessor-reference.md): for encoders and
  test support only
- `src/jmap_client/internal/serialisation/read_core.nim`: the reader, its
  charging, and the readers of built-in shapes
- `.nim-reference/lib/pure/json.nim`: authoritative stdlib source for the
  encode side

## Decision Tree

| Question | Action |
|----------|--------|
| How to write toJson for an object? | See "Object toJson" in [serde-patterns.md](serde-patterns.md) |
| How to serialise an enum? | See "Enum serialisation" |
| How to emit Opt[T] fields, or `#`-prefixed references? | See "Optional fields (encoding)" and "Referencable fields" |
| How to decode a record whose member names are its wire names? | `readRecord` into a wire object, then the smart constructor. See "Record reader" |
| How to decode a string-backed distinct type? | `defineStringReader(T, parseTFromServer)`. See "String-backed types" |
| How to decode a type with its own wire shape (case object, map, set)? | `forMembers` / `forElements`. See "Walking an object" |
| How do optional members behave? | Absent, `null` or wrong kind read as none. See "The optional rule" |
| How to stay inside the memory budget? | Count, charge, then allocate once. See "Charging" |
| How to keep a value the library does not model? | `RawJson`, read by `read_core`. Never `JsonNode` |
| How to decode in a test? | `tests/mdecode.nim`: `fromWire` renders a `%*` literal to text and decodes through a door; `fromWireText` takes text |
| How to parse a raw JSON string in `src/`? | You don't. Call a door |
