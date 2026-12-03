/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Allocator hooks for the tests. hooks_counting forwards to libc and
 * counts what reaches it, so a test can tell which calls the library
 * routed to the host. Each block malloc_fn returns is filled with 0xA5,
 * so a caller that relies on zeroed memory it never zeroed is caught.
 * realloc_fn cannot fill: it does not know where the old contents end.
 *
 * hooks_tracking also forwards to libc, but keeps every pointer it has
 * handed out, with its size, so it can say what is still live and
 * whether the library ever gave back a pointer it did not get from the
 * hooks. Knowing the old size, its realloc_fn fills the new bytes too.
 *
 * hooks_failing is hooks_tracking that can be told to run out of memory:
 * after hooks_fail_after(n), every malloc_fn and realloc_fn call beyond
 * the next n returns NULL; after hooks_fail_realloc_after(n), the same
 * holds for realloc_fn alone.
 */
#ifndef JMC_HOOKS_H
#define JMC_HOOKS_H
#include "jmap_client.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { HOOKS_SIZES_KEPT = 256 };

typedef struct {
  atomic_size_t sized_calls; /* malloc_fn and realloc_fn together */
  atomic_size_t malloc_calls;
  atomic_size_t realloc_calls;
  atomic_size_t free_calls;
  /* the size of each malloc_fn or realloc_fn call, in order, up to
   * HOOKS_SIZES_KEPT; the counts above go on past it */
  size_t sizes[HOOKS_SIZES_KEPT];
} hooks_counts;

static hooks_counts hooks_count;

/* The slot comes from the counter's own increment, so two threads in
 * the hooks at once never write the same slot. */
static inline void hooks_record_size(size_t size) {
  const size_t slot = atomic_fetch_add(&hooks_count.sized_calls, 1);
  if (slot < HOOKS_SIZES_KEPT) {
    hooks_count.sizes[slot] = size;
  }
}

static inline void *hooks_counting_malloc(void *userdata, size_t size) {
  (void)userdata;
  hooks_record_size(size);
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
  hooks_record_size(size);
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

/* ---- hooks_tracking ---- */

enum { HOOKS_BUCKETS = 4096 };

typedef struct hooks_live {
  struct hooks_live *next;
  void *ptr;
  size_t size;
} hooks_live;

typedef struct {
  pthread_mutex_t lock;
  hooks_live *buckets[HOOKS_BUCKETS];
  size_t live;    /* entries in the table */
  size_t calls;   /* every malloc_fn, realloc_fn and free_fn call */
  size_t foreign; /* pointers handed to free_fn or realloc_fn that the
                   * hooks never returned */
} hooks_table;

static hooks_table hooks_tracked = {.lock = PTHREAD_MUTEX_INITIALIZER};

static inline size_t hooks_bucket(const void *ptr) {
  /* malloc's alignment leaves the low bits zero, so they are dropped */
  return ((uintptr_t)ptr >> 4) % HOOKS_BUCKETS;
}

/* Caller holds the lock. A failure to record would make every later
 * count meaningless, so it ends the test. */
static inline void hooks_insert(void *ptr, size_t size) {
  hooks_live *e = malloc(sizeof *e);
  if (e == NULL) {
    abort();
  }
  hooks_live **head = &hooks_tracked.buckets[hooks_bucket(ptr)];
  e->ptr = ptr;
  e->size = size;
  e->next = *head;
  *head = e;
  hooks_tracked.live++;
}

/* Caller holds the lock. Returns 0 and counts a foreign pointer when ptr
 * is not in the table; otherwise removes it and gives back its size. */
static inline int hooks_remove(void *ptr, size_t *size) {
  for (hooks_live **at = &hooks_tracked.buckets[hooks_bucket(ptr)]; *at != NULL;
       at = &(*at)->next) {
    if ((*at)->ptr == ptr) {
      hooks_live *e = *at;
      *at = e->next;
      *size = e->size;
      free(e);
      hooks_tracked.live--;
      return 1;
    }
  }
  hooks_tracked.foreign++;
  return 0;
}

static inline void *hooks_tracking_malloc(void *userdata, size_t size) {
  (void)userdata;
  void *p = malloc(size);
  if (p != NULL) {
    memset(p, 0xA5, size);
  }
  pthread_mutex_lock(&hooks_tracked.lock);
  hooks_tracked.calls++;
  if (p != NULL) {
    hooks_insert(p, size);
  }
  pthread_mutex_unlock(&hooks_tracked.lock);
  return p;
}

/* The pointer leaves the table before libc sees it: once realloc has
 * run, another thread's malloc may be handed the same address. */
static inline void *hooks_tracking_realloc(void *userdata, void *ptr,
                                           size_t size) {
  (void)userdata;
  size_t old_size = 0;
  pthread_mutex_lock(&hooks_tracked.lock);
  hooks_tracked.calls++;
  const int known = hooks_remove(ptr, &old_size);
  pthread_mutex_unlock(&hooks_tracked.lock);
  unsigned char *p = realloc(ptr, size);
  if (p == NULL) {
    /* realloc left the old block in place, so it is live again */
    if (known) {
      pthread_mutex_lock(&hooks_tracked.lock);
      hooks_insert(ptr, old_size);
      pthread_mutex_unlock(&hooks_tracked.lock);
    }
    return NULL;
  }
  if (known && size > old_size) {
    memset(p + old_size, 0xA5, size - old_size);
  }
  pthread_mutex_lock(&hooks_tracked.lock);
  hooks_insert(p, size);
  pthread_mutex_unlock(&hooks_tracked.lock);
  return p;
}

static inline void hooks_tracking_free(void *userdata, void *ptr) {
  (void)userdata;
  size_t size = 0;
  pthread_mutex_lock(&hooks_tracked.lock);
  hooks_tracked.calls++;
  hooks_remove(ptr, &size);
  pthread_mutex_unlock(&hooks_tracked.lock);
  /* A foreign pointer is still released: the tests only ever see libc
   * blocks there, and the count is what fails the test. */
  free(ptr);
}

static inline size_t hooks_tracked_read(const size_t *field) {
  pthread_mutex_lock(&hooks_tracked.lock);
  const size_t v = *field;
  pthread_mutex_unlock(&hooks_tracked.lock);
  return v;
}

static inline size_t hooks_calls(void) {
  return hooks_tracked_read(&hooks_tracked.calls);
}

static inline size_t hooks_foreign(void) {
  return hooks_tracked_read(&hooks_tracked.foreign);
}

static inline size_t hooks_outstanding(void) {
  return hooks_tracked_read(&hooks_tracked.live);
}

static const jmap_allocator_t hooks_tracking = {
    .malloc_fn = hooks_tracking_malloc,
    .realloc_fn = hooks_tracking_realloc,
    .free_fn = hooks_tracking_free,
    .userdata = NULL,
};

/* ---- hooks_failing ---- */

enum { HOOKS_FAIL_NONE, HOOKS_FAIL_BOTH, HOOKS_FAIL_REALLOC };

static atomic_int hooks_fail_mode = HOOKS_FAIL_NONE;
static atomic_long hooks_fail_budget;
static atomic_size_t hooks_realloc_seen;

static inline void hooks_fail_after(long n) {
  atomic_store(&hooks_fail_budget, n);
  atomic_store(&hooks_fail_mode, HOOKS_FAIL_BOTH);
}

static inline void hooks_fail_realloc_after(long n) {
  atomic_store(&hooks_fail_budget, n);
  atomic_store(&hooks_fail_mode, HOOKS_FAIL_REALLOC);
}

/* realloc_fn calls so far, failed ones included */
static inline size_t hooks_reallocs(void) {
  return atomic_load(&hooks_realloc_seen);
}

/* Spends one call of the budget when `mode` is armed; 1 once it is
 * spent. */
static inline int hooks_out_of_memory(int mode) {
  const int armed = atomic_load(&hooks_fail_mode);
  return (armed == HOOKS_FAIL_BOTH || armed == mode) &&
         atomic_fetch_sub(&hooks_fail_budget, 1) <= 0;
}

static inline void *hooks_failing_malloc(void *userdata, size_t size) {
  return hooks_out_of_memory(HOOKS_FAIL_BOTH)
             ? NULL
             : hooks_tracking_malloc(userdata, size);
}

static inline void *hooks_failing_realloc(void *userdata, void *ptr,
                                          size_t size) {
  atomic_fetch_add(&hooks_realloc_seen, 1);
  return hooks_out_of_memory(HOOKS_FAIL_REALLOC)
             ? NULL
             : hooks_tracking_realloc(userdata, ptr, size);
}

static const jmap_allocator_t hooks_failing = {
    .malloc_fn = hooks_failing_malloc,
    .realloc_fn = hooks_failing_realloc,
    .free_fn = hooks_tracking_free,
    .userdata = NULL,
};

#endif
