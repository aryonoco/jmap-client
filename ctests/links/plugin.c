/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The static archive inside a plug-in: a shared object that carries
 * libjmap_client.a and another Nim library's archive, loaded by a host
 * that knows about neither. The archive is compiled -fPIC for this. One
 * without it still links on aarch64, then fails in dlopen for want of
 * room in the static TLS block, because the Nim runtime's thread-local
 * variables are laid out for an executable.
 *
 * The workload runs on four threads at once, so the lazy start is
 * raced from inside a plug-in too, and then the other library's runtime
 * is started and used beside it.
 */
#include "jmap_client.h"
#include "workload.h"
#include <pthread.h>

#define THREADS 4
#define ROUNDS 10

int other_answer(void);
/* The static otherlib is built --noMain, so its runtime starts only
 * when its host calls this. */
void NimMain(void);

static void *run_workloads(void *failed) {
  for (int i = 0; i < ROUNDS; i++) {
    if (canned_workload() != 0) {
      *(int *)failed = 1;
    }
  }
  return NULL;
}

int plugin_run(void);

int plugin_run(void) {
  pthread_t threads[THREADS];
  int failed[THREADS] = {0};
  int started = 0;
  for (; started < THREADS; started++) {
    if (pthread_create(&threads[started], NULL, run_workloads,
                       &failed[started]) != 0) {
      break;
    }
  }
  int result = started == THREADS ? 0 : 1;
  for (int i = 0; i < started; i++) {
    pthread_join(threads[i], NULL);
    result |= failed[i];
  }
  if (result != 0) {
    return result;
  }
  NimMain();
  return other_answer() == 7 ? 0 : 2;
}
