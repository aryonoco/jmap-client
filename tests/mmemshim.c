/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */

/*
 * A counting allocator for the memory tests, put in front of libc by the
 * linker's --wrap: every malloc, calloc, realloc and free the program's
 * own objects call reaches these first. No LD_PRELOAD, so nothing outside
 * the test binary is affected.
 *
 * Each block carries the size it was asked for in a prefix, so what is
 * counted is the octets the program requested, whatever libc rounds them
 * to: the figure the decoder's budget claims to bound. The prefix is
 * sixteen octets so the block handed out keeps malloc's alignment.
 *
 * A realloc is counted as a copying one, old and new both live for a
 * moment, because that is the worst a host allocator may do.
 *
 * Blocks libc allocates for itself are freed by libc itself, so they never
 * reach the wrapper; a test must not free here what libc allocated.
 *
 * The tests run on one thread, so the counters are plain.
 */
#include <stddef.h>
#include <stdint.h>

void *__real_malloc(size_t);
void *__real_calloc(size_t, size_t);
void *__real_realloc(void *, size_t);
void __real_free(void *);

void *__wrap_malloc(size_t);
void *__wrap_calloc(size_t, size_t);
void *__wrap_realloc(void *, size_t);
void __wrap_free(void *);

long shim_live(void);
long shim_peak(void);
long shim_calls(void);
void shim_mark(void);

enum { PREFIX = 16 };

static long live;  /* octets requested and not yet freed */
static long peak;  /* the most `live` has been since the last mark */
static long calls; /* allocations and reallocations, ever */

static void grow(long octets) {
  live += octets;
  if (live > peak)
    peak = live;
}

static void *tag(void *raw, size_t n) {
  if (raw == NULL)
    return NULL;
  *(size_t *)raw = n;
  return (char *)raw + PREFIX;
}

static size_t sizeOf(void *p) { return *(size_t *)((char *)p - PREFIX); }

void *__wrap_malloc(size_t n) {
  if (n > SIZE_MAX - PREFIX)
    return NULL;
  void *p = tag(__real_malloc(n + PREFIX), n);
  if (p != NULL) {
    calls++;
    grow((long)n);
  }
  return p;
}

void *__wrap_calloc(size_t count, size_t each) {
  if (each != 0 && count > (SIZE_MAX - PREFIX) / each)
    return NULL;
  size_t n = count * each;
  void *p = tag(__real_calloc(1, n + PREFIX), n);
  if (p != NULL) {
    calls++;
    grow((long)n);
  }
  return p;
}

void *__wrap_realloc(void *old, size_t n) {
  if (old == NULL)
    return __wrap_malloc(n);
  if (n > SIZE_MAX - PREFIX)
    return NULL;
  size_t was = sizeOf(old);
  /* The copying model: the new block exists before the old one goes. */
  if (live + (long)n > peak)
    peak = live + (long)n;
  void *p = tag(__real_realloc((char *)old - PREFIX, n + PREFIX), n);
  if (p != NULL) {
    calls++;
    grow((long)n - (long)was);
  }
  return p;
}

void __wrap_free(void *old) {
  if (old == NULL)
    return;
  live -= (long)sizeOf(old);
  __real_free((char *)old - PREFIX);
}

long shim_live(void) { return live; }
long shim_peak(void) { return peak; }
long shim_calls(void) { return calls; }
void shim_mark(void) { peak = live; }
