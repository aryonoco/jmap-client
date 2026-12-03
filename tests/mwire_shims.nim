# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Test support: the ``std/tables`` and ``std/sets`` spellings tests already
## use, over ``WireMap`` and ``WireSet``. The library gives those containers
## only total operations; a test may index a key it knows is there, and a
## missing one fails the test loudly.

{.push raises: [].}

import std/sets
import std/tables

import jmap_client/internal/types/validation
import jmap_client/internal/types/wire_containers

export wire_containers

func toWireMap*[K, V](t: Table[K, V] | OrderedTable[K, V]): WireMap[K, V] =
  ## A table a test built, as the decoder's map; order is the table's.
  var entries: seq[(K, V)] = @[]
  for k, v in t.pairs:
    entries.add((k, v))
  toWireMap(entries)

func toWireSet*[T](s: HashSet[T]): WireSet[T] =
  ## A set a test built, as the decoder's set.
  var items: seq[T] = @[]
  for item in s.items:
    items.add(item)
  toWireSet(items)

template `[]`*[K, V](m: WireMap[K, V], key: K): V =
  ## The value under ``key``; a missing key fails the test.
  let found = m.get(key)
  doAssert found.isSome, "key not in WireMap: " & $key
  found.get()

template hasKey*[K, V](m: WireMap[K, V], key: K): bool =
  ## Whether ``key`` is present.
  m.contains(key)

template getOrDefault*[K, V](m: WireMap[K, V], key: K): V =
  ## The value under ``key``, or ``default(V)``.
  m.get(key).valueOr:
    default(V)

template getOrDefault*[K, V](m: WireMap[K, V], key: K, fallback: V): V =
  ## The value under ``key``, or ``fallback``.
  m.get(key).valueOr:
    fallback

template withValue*[K, V](m: WireMap[K, V], key: K, value, body1, body2: untyped) =
  ## Runs ``body1`` with ``value`` bound to the value under ``key``, else
  ## ``body2``.
  let found = m.get(key)
  if found.isSome:
    let value {.inject.} = found.get()
    body1
  else:
    body2

template withValue*[K, V](m: WireMap[K, V], key: K, value, body: untyped) =
  ## Runs ``body`` with ``value`` bound to the value under ``key``, if any.
  withValue(m, key, value, body):
    discard

template card*[T](s: WireSet[T]): int =
  ## The number of items, as ``std/sets`` spells it.
  s.len
