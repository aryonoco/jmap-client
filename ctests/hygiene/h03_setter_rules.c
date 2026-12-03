/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * When the two process-wide setters may be called, and what they answer
 * otherwise. The allocator can only be chosen before anything has been
 * allocated, so it is refused once the library has started or been
 * cleaned up; the fatal handler has no such constraint. Each is set at
 * most once. Every case runs in a child of its own, because both
 * settings are per process and can never be reset.
 */
#include "child.h"
#include "hooks.h"
#include "jmap_client.h"
#include "workload.h"
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define EXPECT(cond)                                                           \
  do {                                                                         \
    if (!(cond)) {                                                             \
      dprintf(STDERR_FILENO, "%s:%d: expected %s\n", __FILE__, __LINE__,       \
              #cond);                                                          \
      _exit(1);                                                                \
    }                                                                          \
  } while (0)

/* Parent-side check: reports and returns 0 instead of exiting, so one
 * failing case does not hide the others. */
#define CHECK(cond)                                                            \
  do {                                                                         \
    if (!(cond)) {                                                             \
      fprintf(stderr, "%s:%d: expected %s\n", __FILE__, __LINE__, #cond);      \
      return 0;                                                                \
    }                                                                          \
  } while (0)

enum { RACE_ROUNDS = 20 };

/* A case whose child must run to completion: exit 0, nothing on stderr. */
static int clean_child(void (*body)(int marker_fd)) {
  const child_result r = child_run(body);
  CHECK(r.term_signal == 0);
  CHECK(r.exit_code == 0);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

static void quiet_handler(void *userdata, const char *reason) {
  (void)userdata;
  (void)reason;
}

/* ---- the allocator ---- */

static void body_allocator_null(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmap_global_set_allocator(NULL) == JMAP_E_MISUSE);
}
static int allocator_null(void) { return clean_child(body_allocator_null); }

static void body_allocator_null_member(int marker_fd) {
  (void)marker_fd;
  jmap_allocator_t table = hooks_counting;
  table.malloc_fn = NULL;
  EXPECT(jmap_global_set_allocator(&table) == JMAP_E_MISUSE);
  table = hooks_counting;
  table.realloc_fn = NULL;
  EXPECT(jmap_global_set_allocator(&table) == JMAP_E_MISUSE);
  table = hooks_counting;
  table.free_fn = NULL;
  EXPECT(jmap_global_set_allocator(&table) == JMAP_E_MISUSE);
  /* none of the refusals used up the one set */
  EXPECT(jmap_global_set_allocator(&hooks_counting) == JMAP_OK);
}
static int allocator_null_member(void) {
  return clean_child(body_allocator_null_member);
}

static void body_allocator_twice(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmap_global_set_allocator(&hooks_counting) == JMAP_OK);
  EXPECT(jmap_global_set_allocator(&hooks_counting) == JMAP_E_MISUSE);
}
static int allocator_twice(void) { return clean_child(body_allocator_twice); }

static void body_allocator_after_first_use(int marker_fd) {
  (void)marker_fd;
  EXPECT(canned_workload() == 0);
  EXPECT(jmap_global_set_allocator(&hooks_counting) == JMAP_E_MISUSE);
}
static int allocator_after_first_use(void) {
  return clean_child(body_allocator_after_first_use);
}

static void body_allocator_after_cleanup(int marker_fd) {
  (void)marker_fd;
  jmap_global_cleanup();
  EXPECT(jmap_global_set_allocator(&hooks_counting) == JMAP_E_MISUSE);
}
static int allocator_after_cleanup(void) {
  return clean_child(body_allocator_after_cleanup);
}

/* The static reads never start the library, so they leave the table
 * open. */
static void body_allocator_after_static_reads(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmap_version() != NULL);
  EXPECT(jmap_strerror(JMAP_OK) != NULL);
  EXPECT(jmap_global_set_allocator(&hooks_counting) == JMAP_OK);
}
static int allocator_after_static_reads(void) {
  return clean_child(body_allocator_after_static_reads);
}

/* ---- the fatal handler ---- */

static void body_fatal_null(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmap_global_set_fatal_handler(NULL, NULL) == JMAP_E_MISUSE);
}
static int fatal_null(void) { return clean_child(body_fatal_null); }

static void body_fatal_twice(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmap_global_set_fatal_handler(quiet_handler, NULL) == JMAP_OK);
  EXPECT(jmap_global_set_fatal_handler(quiet_handler, NULL) == JMAP_E_MISUSE);
}
static int fatal_twice(void) { return clean_child(body_fatal_twice); }

static void body_fatal_after_first_use(int marker_fd) {
  (void)marker_fd;
  EXPECT(canned_workload() == 0);
  EXPECT(jmap_global_set_fatal_handler(quiet_handler, NULL) == JMAP_OK);
}
static int fatal_after_first_use(void) {
  return clean_child(body_fatal_after_first_use);
}

/* Cleanup closes the allocator table for good, but a fatal handler can
 * still be named afterwards: it has nothing to tear down. */
static void body_fatal_after_cleanup(int marker_fd) {
  (void)marker_fd;
  EXPECT(canned_workload() == 0);
  jmap_global_cleanup();
  EXPECT(jmap_global_set_fatal_handler(quiet_handler, NULL) == JMAP_OK);
  EXPECT(jmap_global_set_fatal_handler(quiet_handler, NULL) == JMAP_E_MISUSE);
}
static int fatal_after_cleanup(void) {
  return clean_child(body_fatal_after_cleanup);
}

/* ---- two threads racing the same setter ---- */

static pthread_barrier_t pair_barrier;

static void *race_set_allocator(void *arg) {
  (void)arg;
  pthread_barrier_wait(&pair_barrier);
  return (void *)(intptr_t)jmap_global_set_allocator(&hooks_counting);
}

static void *race_set_fatal(void *arg) {
  (void)arg;
  pthread_barrier_wait(&pair_barrier);
  return (void *)(intptr_t)jmap_global_set_fatal_handler(quiet_handler, NULL);
}

/* Runs fn on two threads released together; exactly one may win. */
static void race_same_setter(void *(*fn)(void *)) {
  pthread_t threads[2];
  intptr_t answers[2] = {0, 0};
  EXPECT(pthread_barrier_init(&pair_barrier, NULL, 2) == 0);
  for (int i = 0; i < 2; i++) {
    EXPECT(pthread_create(&threads[i], NULL, fn, NULL) == 0);
  }
  for (int i = 0; i < 2; i++) {
    void *rc = NULL;
    EXPECT(pthread_join(threads[i], &rc) == 0);
    answers[i] = (intptr_t)rc;
  }
  pthread_barrier_destroy(&pair_barrier);
  EXPECT((answers[0] == JMAP_OK) != (answers[1] == JMAP_OK));
  EXPECT(answers[0] == JMAP_E_MISUSE || answers[1] == JMAP_E_MISUSE);
}

static void body_setters_race(int marker_fd) {
  (void)marker_fd;
  race_same_setter(race_set_allocator);
  race_same_setter(race_set_fatal);
}
static int setters_race(void) {
  for (int i = 0; i < RACE_ROUNDS; i++) {
    if (!clean_child(body_setters_race)) {
      return 0;
    }
  }
  return 1;
}

typedef struct {
  const char *name;
  int (*run)(void);
} test_case;

#define CASE(fn) {#fn, fn}

int main(void) {
  static const test_case cases[] = {
      CASE(allocator_null),
      CASE(allocator_null_member),
      CASE(allocator_twice),
      CASE(allocator_after_first_use),
      CASE(allocator_after_cleanup),
      CASE(allocator_after_static_reads),
      CASE(fatal_null),
      CASE(fatal_twice),
      CASE(fatal_after_first_use),
      CASE(fatal_after_cleanup),
      CASE(setters_race),
  };
  int failed = 0;
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    const int ok = cases[i].run();
    printf("%s %s\n", ok ? "PASS" : "FAIL", cases[i].name);
    failed += !ok;
  }
  printf("h03_setter_rules: %d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
