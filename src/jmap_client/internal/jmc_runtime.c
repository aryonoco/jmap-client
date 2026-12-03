/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Everything that must work before the Nim runtime has started: the
 * allocator table and the five trampolines, the fatal handler and the
 * one call to abort(), and the once-only start with the lifecycle state.
 * Nothing here allocates through Nim, so all of it is safe to call
 * before NimMain.
 */
#ifndef JMC_RUNTIME_FILE
/* The forced include is processed before any line of this file, so a
 * #define here would come too late to keep the macros out. */
#error "jmc_runtime.c must be compiled with -DJMC_RUNTIME_FILE"
#endif

#include "jmc_runtime.h"
#include "jmc_redirect.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* ---- the allocator table ----
 *
 * One state word decides both whether hooks exist and whether they can
 * still change, so a reader can never see the one without the other.
 * The table is written only while the state is INSTALLING, by the one
 * thread that won the compare-and-swap into it, and never once sealed.
 *
 * The hooks are live from a successful set, before the seal, on the
 * assumption that nothing allocates before jmc_enter: an allocation
 * through libc then freed through a hook would hand the host a pointer
 * it never made. The exports that never start the runtime must
 * therefore stay allocation-free.
 */
enum {
  ALLOC_OPEN,          /* no hooks; a set may still succeed */
  ALLOC_INSTALLING,    /* a set is copying the table */
  ALLOC_INSTALLED,     /* hooks in use; no further set can succeed */
  ALLOC_SEALED_LIBC,   /* sealed with no hooks: libc for good */
  ALLOC_SEALED_HOOKED, /* sealed with hooks */
};
static atomic_int alloc_state = ALLOC_OPEN;
static jmap_allocator_t alloc_hooks;

static const jmap_allocator_t *installed_hooks(void) {
  const int s = atomic_load_explicit(&alloc_state, memory_order_acquire);
  return s == ALLOC_INSTALLED || s == ALLOC_SEALED_HOOKED ? &alloc_hooks : NULL;
}

jmap_status jmc_set_allocator(const jmap_allocator_t *allocator) {
  if (allocator == NULL || allocator->malloc_fn == NULL ||
      allocator->realloc_fn == NULL || allocator->free_fn == NULL) {
    return JMAP_E_MISUSE;
  }
  int expected = ALLOC_OPEN;
  if (!atomic_compare_exchange_strong(&alloc_state, &expected,
                                      ALLOC_INSTALLING)) {
    return JMAP_E_MISUSE; /* a second set, or the table is sealed */
  }
  alloc_hooks = *allocator;
  atomic_store_explicit(&alloc_state, ALLOC_INSTALLED, memory_order_release);
  return JMAP_OK;
}

/* Closes the table for good. A set racing this either finished its
 * copy first, and its hooks are sealed in, or never got in. The loop
 * spins only across a concurrent set's copy of four words. */
static void seal_allocator(void) {
  for (;;) {
    int s = atomic_load(&alloc_state);
    switch (s) {
    case ALLOC_OPEN:
      if (atomic_compare_exchange_strong(&alloc_state, &s, ALLOC_SEALED_LIBC)) {
        return;
      }
      break;
    case ALLOC_INSTALLED:
      if (atomic_compare_exchange_strong(&alloc_state, &s,
                                         ALLOC_SEALED_HOOKED)) {
        return;
      }
      break;
    case ALLOC_INSTALLING:
      break;
    default:
      return;
    }
  }
}

/* ---- the trampolines ----
 *
 * Hooks never see a zero size or a NULL pointer, so a host allocator
 * need not decide what either means. With no hooks, libc is called
 * unchanged.
 */

void *jmc_malloc(size_t size) {
  const jmap_allocator_t *h = installed_hooks();
  if (h == NULL) {
    return malloc(size);
  }
  return h->malloc_fn(h->userdata, size == 0 ? 1 : size);
}

void *jmc_calloc(size_t count, size_t size) {
  const jmap_allocator_t *h = installed_hooks();
  if (h == NULL) {
    return calloc(count, size);
  }
  if (size != 0 && count > SIZE_MAX / size) {
    return NULL;
  }
  const size_t bytes = count * size;
  void *p = h->malloc_fn(h->userdata, bytes == 0 ? 1 : bytes);
  if (p != NULL) {
    memset(p, 0, bytes);
  }
  return p;
}

void *jmc_realloc(void *ptr, size_t size) {
  const jmap_allocator_t *h = installed_hooks();
  if (h == NULL) {
    return realloc(ptr, size);
  }
  if (ptr == NULL) {
    return jmc_malloc(size);
  }
  if (size == 0) {
    /* glibc's answer, and the one Nim's reallocImpl expects */
    h->free_fn(h->userdata, ptr);
    return NULL;
  }
  return h->realloc_fn(h->userdata, ptr, size);
}

void jmc_free(void *ptr) {
  const jmap_allocator_t *h = installed_hooks();
  if (h == NULL) {
    free(ptr);
  } else if (ptr != NULL) {
    h->free_fn(h->userdata, ptr);
  }
}

char *jmc_strdup(const char *s) {
  if (installed_hooks() == NULL) {
    return strdup(s);
  }
  const size_t bytes = strlen(s) + 1;
  char *copy = jmc_malloc(bytes);
  if (copy != NULL) {
    memcpy(copy, s, bytes);
  }
  return copy;
}

/* A buffer the host allocated with libc and handed to the library, such
 * as a transport callback's response body, belongs to libc whatever
 * hooks are installed. */
void jmc_libc_free(void *ptr) { free(ptr); }

/* ---- the fatal handler ---- */

enum { FATAL_UNSET, FATAL_SETTING, FATAL_SET };
static atomic_int fatal_state = FATAL_UNSET;
static jmap_fatal_fn_t fatal_fn;
static void *fatal_userdata;
static atomic_flag fatal_entered = ATOMIC_FLAG_INIT;

jmap_status jmc_set_fatal_handler(jmap_fatal_fn_t handler, void *userdata) {
  if (handler == NULL) {
    return JMAP_E_MISUSE;
  }
  int expected = FATAL_UNSET;
  if (!atomic_compare_exchange_strong(&fatal_state, &expected, FATAL_SETTING)) {
    return JMAP_E_MISUSE;
  }
  fatal_fn = handler;
  fatal_userdata = userdata;
  /* publishes the handler and its userdata together */
  atomic_store_explicit(&fatal_state, FATAL_SET, memory_order_release);
  return JMAP_OK;
}

/* A second fatal, from inside the handler or from a racing thread,
 * skips the handler, so it can neither recurse nor run twice. */
_Noreturn void jmc_fatal(const char *reason) {
  if (!atomic_flag_test_and_set(&fatal_entered) &&
      atomic_load_explicit(&fatal_state, memory_order_acquire) == FATAL_SET) {
    fatal_fn(fatal_userdata, reason);
  }
  abort();
}

/* ---- the lifecycle ---- */

enum { LIFE_UNSTARTED, LIFE_STARTED, LIFE_FINALISED };
static atomic_int life_state = LIFE_UNSTARTED;
static atomic_int init_runs;
/* pthread_once passes its function nothing, so the installer reaches the
 * initialiser through here. Any number of first calls may race to store
 * it; one wins, and since every caller passes the same pointer, which
 * one does not matter. */
static _Atomic(jmc_installer_fn) fatal_installer;

static void run_initialiser(void) {
  /* sealed before NimMain, which allocates, so the table never changes
   * once anything has been allocated through it */
  seal_allocator();
  const jmc_installer_fn install = atomic_load(&fatal_installer);
  if (install == NULL) {
    jmc_fatal("internal bug check");
  }
  /* before NimMain, whose allocations can already fail */
  install();
  jmcNimMain();
  atomic_store(&life_state, LIFE_STARTED);
  atomic_fetch_add(&init_runs, 1);
}

/* The one place that knows how the platform runs a function once; a
 * port to another thread library replaces this function alone. */
static void run_once(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  if (pthread_once(&once, run_initialiser) != 0) {
    jmc_fatal("internal bug check");
  }
}

int jmc_enter(jmc_installer_fn install_fatal_hooks) {
  if (atomic_load(&life_state) == LIFE_FINALISED) {
    return 0;
  }
  /* once one is stored, later calls skip the write to a shared line */
  if (atomic_load_explicit(&fatal_installer, memory_order_relaxed) == NULL) {
    jmc_installer_fn none = NULL;
    atomic_compare_exchange_strong(&fatal_installer, &none,
                                   install_fatal_hooks);
  }
  run_once();
  return 1;
}

/* No other thread may be inside the library: a cleanup racing the
 * first jmc_enter could read Unstarted, finalise, and then have the
 * initialiser store Started over Finalised. The header makes this the
 * caller's rule. */
void jmc_global_cleanup(void) {
  switch (atomic_load(&life_state)) {
  case LIFE_UNSTARTED:
    seal_allocator();
    atomic_store(&life_state, LIFE_FINALISED);
    break;
  case LIFE_STARTED:
    jmcNimDestroyGlobals();
    atomic_store(&life_state, LIFE_FINALISED);
    break;
  default:
    break;
  }
}

int jmc_init_count(void) { return atomic_load(&init_runs); }
