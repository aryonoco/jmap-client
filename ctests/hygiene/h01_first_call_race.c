/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Many threads make the library's first call at the same moment. The
 * runtime must start exactly once underneath them, and every thread's
 * work must come back right: a thread that ran ahead of a half-started
 * runtime, or a second start that reset the first, shows up as a
 * failed workload or a sanitizer report.
 */
#include "jmap_client.h"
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
  printf("h01_first_call_race: %d of %d workloads failed\n", failed, RACERS);
  return failed == 0 ? 0 : 1;
}
