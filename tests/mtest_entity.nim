# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Complete reference test entity demonstrating the full entity module pattern.
## Exercises entity registration, filter conditions, serialisation, and the
## builder/dispatch pipeline. NOT a real JMAP entity — test-only.
##
## Entity module checklist (Layer 3 design §4.6):
## 1. Entity type definition
## 2. methodEntity overload
## 3. capabilityUri overload
## 4. filterType template (queryable)
## 5. toJson on the filter condition type
## 6. registerJmapEntity at module scope
## 7. registerQueryableEntity at module scope
## 8. toJson/fromJson for the entity type

{.push raises: [].}
{.push ruleOff: "hasDoc".}
{.push ruleOff: "objects".}
{.push ruleOff: "params".}

import std/json

import jmap_client
import jmap_client/internal/serialisation/serde
import jmap_client/internal/serialisation/serde_diagnostics
import jmap_client/internal/serialisation/serde_helpers
import jmap_client/internal/serialisation/serde_primitives
import jmap_client/internal/protocol/entity
import jmap_client/internal/serialisation/read_core
import jmap_client/internal/serialisation/read_primitives

# The record reader finds ``Id``'s reader where it is instantiated.
export read_core, read_primitives

# =============================================================================
# Entity type
# =============================================================================

type TestWidget* = object ## A minimal entity with typed fields for integration testing.
  id*: Id
  name*: string

# =============================================================================
# Filter condition type
# =============================================================================

type TestWidgetFilter* = object ## Filter condition for TestWidget/query.
  name*: Opt[string]

# =============================================================================
# Entity framework overloads
# =============================================================================

func methodEntity*(T: typedesc[TestWidget]): MethodEntity =
  meTest

func capabilityUri*(T: typedesc[TestWidget]): CapabilityUri =
  # synthesised test URN, always parses Ok
  parseCapabilityUri("urn:test:widget").get()

func getMethodName*(T: typedesc[TestWidget]): MethodName =
  mnMailboxGet

func changesMethodName*(T: typedesc[TestWidget]): MethodName =
  mnMailboxChanges

func setMethodName*(T: typedesc[TestWidget]): MethodName =
  mnMailboxSet

func queryMethodName*(T: typedesc[TestWidget]): MethodName =
  mnEmailQuery

func queryChangesMethodName*(T: typedesc[TestWidget]): MethodName =
  mnEmailQueryChanges

func copyMethodName*(T: typedesc[TestWidget]): MethodName =
  mnEmailCopy

template filterType*(T: typedesc[TestWidget]): typedesc =
  TestWidgetFilter

func toJson*(f: TestWidgetFilter): JsonNode {.raises: [].} =
  result = newJObject()
  for n in f.name:
    result["name"] = %n

registerJmapEntity(TestWidget)
registerQueryableEntity(TestWidget)

# =============================================================================
# Serialisation
# =============================================================================

func toJson*(w: TestWidget): JsonNode =
  result = newJObject()
  result["id"] = w.id.toJson()
  result["name"] = %w.name

func fromJson*(
    R: typedesc[TestWidget], node: JsonNode, path: JsonPath = emptyJsonPath()
): Result[TestWidget, SerdeViolation] =
  discard $R # consumed for nimalyzer params rule
  ?expectKind(node, JObject, path)
  let idNode = ?fieldJString(node, "id", path)
  let id = ?wrapInner(parseIdFromServer(idNode.getStr("")), path / "id")
  let nameNode = ?fieldJString(node, "name", path)
  ok(TestWidget(id: id, name: nameNode.getStr("")))

proc readValue*(
    r: var JmapReader, v: var TestWidget
) {.raises: [IOError, JmapReadError].} =
  r.readRecord(v)

template expectedKind*(T: type TestWidget): JsonKind =
  discard $T
  jkObject

{.pop.} # params
{.pop.} # objects
{.pop.} # hasDoc
