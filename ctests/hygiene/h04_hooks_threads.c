/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Pointer-tracking hooks stay sound when many threads allocate through
 * them at once: the library never hands free_fn or realloc_fn a pointer
 * the hooks did not return, including the transport callback's bodies,
 * which belong to libc. Nothing is said about what is still live
 * afterwards: each thread the host created keeps runtime state of its
 * own that only that thread's exit or the process's would release.
 */
#include "hooks.h"
#include "jmap_client.h"
#include "workload.h"
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>

enum { THREADS = 8, ROUNDS = 50 };

static void *run_workloads(void *arg) {
  (void)arg;
  intptr_t failed = 0;
  for (int i = 0; i < ROUNDS; i++) {
    failed += canned_workload();
  }
  return (void *)failed;
}

int main(void) {
  if (jmap_global_set_allocator(&hooks_tracking) != JMAP_OK) {
    fprintf(stderr, "h04_hooks_threads: the allocator was refused\n");
    return 1;
  }
  pthread_t threads[THREADS];
  for (int i = 0; i < THREADS; i++) {
    if (pthread_create(&threads[i], NULL, run_workloads, NULL) != 0) {
      perror("pthread_create");
      return 2;
    }
  }
  intptr_t failed = 0;
  for (int i = 0; i < THREADS; i++) {
    void *rc = NULL;
    if (pthread_join(threads[i], &rc) != 0) {
      perror("pthread_join");
      return 2;
    }
    failed += (intptr_t)rc;
  }
  const size_t calls = hooks_calls();
  const size_t foreign = hooks_foreign();
  printf("h04_hooks_threads: %ld of %d workloads failed; %zu hook calls, "
         "%zu foreign\n",
         (long)failed, THREADS * ROUNDS, calls, foreign);
  return failed == 0 && calls > 0 && foreign == 0 ? 0 : 1;
}
