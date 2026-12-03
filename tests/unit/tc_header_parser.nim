# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The C-header parser shared by the H18, H19 and H20 gates must read a
## struct typedef with members, because ``jmap_allocator_t`` is the
## header's first struct with a body.

import ../../scripts/render_c_header

block structTypedefWithMembers:
  let decls = parseHeader(
    """
#ifndef X_H
#define X_H
typedef struct jmap_allocator_t {
  void *(*malloc_fn)(void *userdata, size_t size);
  void (*free_fn)(void *userdata, void *ptr);
  void *userdata;
} jmap_allocator_t;
int after(void);
#endif
"""
  )
  doAssert decls.len == 2
  doAssert decls[0].section == secTypes
  doAssert decls[0].name == "jmap_allocator_t"
  doAssert decls[0].lines ==
    @[
      "typedef struct jmap_allocator_t jmap_allocator_t",
      "  void * (*malloc_fn)(void *, size_t)", "  void (*free_fn)(void *, void *)",
      "  void * userdata",
    ]
  doAssert functionNames(decls) == @["after"]
