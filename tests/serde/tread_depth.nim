# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The depth ceiling holds on the stack: a tree nested to the deepest
## ``maxDepth`` the limits admit decodes in a debug build, whose call-depth
## check would end the process if the reader used more frames than the
## ceiling allows for, and one level deeper is the depth limit.

import std/strutils

import results

import jmap_client/internal/serialisation/serde

import ../mdecode
import ../mtestblock

type Tree = object
  kids*: seq[Tree]

proc readValue(r: var JmapReader, v: var Tree) {.raises: [IOError, JmapReadError].} =
  ## A tree is the JSON array of its kids: two reader frames for every
  ## level of JSON, the most any reader spends.
  readValue(r, v.kids)

func nested(depth: int): string =
  ## ``depth`` lists, each the only kid of the one around it.
  repeat('[', depth) & repeat(']', depth)

func height(t: Tree): int =
  ## Levels from ``t`` down to its deepest leaf, ``t`` included.
  if t.kids.len == 0:
    1
  else:
    1 + height(t.kids[0])

testCase atTheCeiling:
  doAssert maxDepthCeiling == 880
  let limits = parseLimits(maxDepth = maxDepthCeiling).get()
  let tree = Tree.fromWireText(nested(880), limits)
  doAssert tree.isOk
  doAssert tree.get().height == 880

testCase oneDeeper:
  let limits = parseLimits(maxDepth = maxDepthCeiling).get()
  let v = Tree.fromWireText(nested(881), limits).error().violation
  case v.kind
  of svkLimit:
    doAssert v.limit == lkDepth
    doAssert v.configured == 880
  else:
    doAssert false, $v.kind
