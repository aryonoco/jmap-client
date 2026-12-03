/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The runtime's initialiser runs exactly once however many threads make
 * the first call at the same moment. h01 shows the workloads come back
 * right; this counts the starts, which a second start that happens to
 * be harmless would hide.
 */
#include "jmap_client.h"
#include "jmap_test.h"
#include "workload.h"
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>

enum { RACERS = 64 };

static pthread_barrier_t start_line;

static void *first_call(void *arg) {
  (void)arg;
  pthread_barrier_wait(&start_line);
  return (void *)(intptr_t)canned_workload();
}

int main(void) {
  /* Reading the count is not a call into the library proper: it must
   * not start the runtime, or the zero below proves nothing. */
  const int before = jmap_test_init_count();
  if (before != 0) {
    fprintf(stderr, "f01: count is %d before any call\n", before);
    return 1;
  }
  pthread_t threads[RACERS];
  if (pthread_barrier_init(&start_line, NULL, RACERS) != 0) {
    perror("pthread_barrier_init");
    return 2;
  }
  for (int i = 0; i < RACERS; i++) {
    if (pthread_create(&threads[i], NULL, first_call, NULL) != 0) {
      perror("pthread_create");
      return 2;
    }
  }
  int failed = 0;
  for (int i = 0; i < RACERS; i++) {
    void *rc = NULL;
    if (pthread_join(threads[i], &rc) != 0) {
      perror("pthread_join");
      return 2;
    }
    failed += rc != NULL;
  }
  pthread_barrier_destroy(&start_line);
  const int after = jmap_test_init_count();
  printf("f01_init_once: %d of %d workloads failed, %d initialiser runs\n",
         failed, RACERS, after);
  if (failed != 0)
    return 1;
  if (after != 1) {
    fprintf(stderr, "f01: count is %d after the race, wanted 1\n", after);
    return 1;
  }
  return 0;
}
