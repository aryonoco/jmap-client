/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Allocator hooks for the tests. hooks_counting forwards to libc and
 * counts what reaches it, so a test can tell which calls the library
 * routed to the host. Each block malloc_fn returns is filled with 0xA5,
 * so a caller that relies on zeroed memory it never zeroed is caught.
 * realloc_fn cannot fill: it does not know where the old contents end.
 */
#ifndef JMC_HOOKS_H
#define JMC_HOOKS_H
#include "jmap_client.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { HOOKS_SIZES_KEPT = 256 };

typedef struct {
  atomic_size_t malloc_calls;
  atomic_size_t realloc_calls;
  atomic_size_t free_calls;
  /* the size of each malloc_fn or realloc_fn call, in order, up to
   * HOOKS_SIZES_KEPT; the counts above go on past it */
  size_t sizes[HOOKS_SIZES_KEPT];
} hooks_counts;

static hooks_counts hooks_count;

static inline void hooks_record_size(size_t calls_before, size_t size) {
  if (calls_before < HOOKS_SIZES_KEPT) {
    hooks_count.sizes[calls_before] = size;
  }
}

static inline size_t hooks_size_calls(void) {
  return atomic_load(&hooks_count.malloc_calls) +
         atomic_load(&hooks_count.realloc_calls);
}

static inline void *hooks_counting_malloc(void *userdata, size_t size) {
  (void)userdata;
  hooks_record_size(hooks_size_calls(), size);
  atomic_fetch_add(&hooks_count.malloc_calls, 1);
  void *p = malloc(size);
  if (p != NULL) {
    memset(p, 0xA5, size);
  }
  return p;
}

static inline void *hooks_counting_realloc(void *userdata, void *ptr,
                                           size_t size) {
  (void)userdata;
  hooks_record_size(hooks_size_calls(), size);
  atomic_fetch_add(&hooks_count.realloc_calls, 1);
  return realloc(ptr, size);
}

static inline void hooks_counting_free(void *userdata, void *ptr) {
  (void)userdata;
  atomic_fetch_add(&hooks_count.free_calls, 1);
  free(ptr);
}

static const jmap_allocator_t hooks_counting = {
    .malloc_fn = hooks_counting_malloc,
    .realloc_fn = hooks_counting_realloc,
    .free_fn = hooks_counting_free,
    .userdata = NULL,
};

#endif
