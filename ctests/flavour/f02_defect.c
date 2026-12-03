/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * A Defect inside the library is a bug in it, and the process cannot go
 * on: it must end in the host's fatal handler and abort(), never in
 * Nim's own exit(1) with a stack trace on stderr. Every case dies, so
 * each runs in a child of its own; the handler writes its reason to the
 * marker pipe for the parent to read.
 */
#include "child.h"
#include "hooks.h"
#include "jmap_client.h"
#include "jmap_test.h"
#include "workload.h"
#include <pthread.h>
#include <signal.h>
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

/* Parent-side check on a child_result r: reports it and returns 0
 * instead of exiting, so one failing case does not hide the others. */
#define CHECK(cond)                                                            \
  do {                                                                         \
    if (!(cond)) {                                                             \
      fprintf(stderr,                                                          \
              "%s:%d: expected %s (exit %d, signal %d, marker [%s], %zu "      \
              "stderr bytes)\n",                                               \
              __FILE__, __LINE__, #cond, r.exit_code, r.term_signal, r.marker, \
              r.stderr_bytes);                                                 \
      return 0;                                                                \
    }                                                                          \
  } while (0)

static void marker_handler(void *userdata, const char *reason) {
  const int fd = (int)(intptr_t)userdata;
  if (write(fd, reason, strlen(reason)) < 0) {
    _exit(4);
  }
}

static void set_marker_handler(int marker_fd) {
  EXPECT(jmap_global_set_fatal_handler(marker_handler,
                                       (void *)(intptr_t)marker_fd) == JMAP_OK);
}

/* The child must have died from abort() after writing `marker`, which
 * is empty when no handler ran, and must have written nothing else. */
static int aborted_with(void (*body)(int marker_fd), const char *marker) {
  const child_result r = child_run(body);
  CHECK(r.term_signal == SIGABRT);
  CHECK(strcmp(r.marker, marker) == 0);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

static void body_defect(int marker_fd) {
  set_marker_handler(marker_fd);
  jmap_test_force_defect();
}
static int defect_calls_handler_then_aborts(void) {
  return aborted_with(body_defect, "internal bug check");
}

static void *force_defect(void *arg) {
  (void)arg;
  jmap_test_force_defect();
  return NULL;
}

static void body_defect_on_host_thread(int marker_fd) {
  set_marker_handler(marker_fd);
  EXPECT(canned_workload() == 0);
  pthread_t thread;
  EXPECT(pthread_create(&thread, NULL, force_defect, NULL) == 0);
  EXPECT(pthread_join(thread, NULL) == 0);
}
static int defect_on_host_thread(void) {
  return aborted_with(body_defect_on_host_thread, "internal bug check");
}

static void body_defect_without_handler(int marker_fd) {
  (void)marker_fd;
  jmap_test_force_defect();
}
static int defect_without_handler(void) {
  return aborted_with(body_defect_without_handler, "");
}

static void reentrant_handler(void *userdata, const char *reason) {
  const int fd = (int)(intptr_t)userdata;
  if (write(fd, reason, 1) < 0) {
    _exit(4);
  }
  jmap_test_force_defect();
}

static void body_fatal_inside_handler(int marker_fd) {
  EXPECT(jmap_global_set_fatal_handler(reentrant_handler,
                                       (void *)(intptr_t)marker_fd) == JMAP_OK);
  jmap_test_force_defect();
}
static int fatal_inside_handler(void) {
  const child_result r = child_run(body_fatal_inside_handler);
  CHECK(r.term_signal == SIGABRT);
  CHECK(strlen(r.marker) == 1);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

/* The Defect's own object and message are the first allocations to
 * fail, so the reason is out of memory: the runtime cannot even build
 * the report of the bug. */
static void body_defect_during_oom(int marker_fd) {
  EXPECT(jmap_global_set_allocator(&hooks_failing) == JMAP_OK);
  set_marker_handler(marker_fd);
  EXPECT(canned_workload() == 0);
  hooks_fail_after(0);
  jmap_test_force_defect();
}
static int defect_during_oom(void) {
  return aborted_with(body_defect_during_oom, "out of memory");
}

typedef struct {
  const char *name;
  int (*run)(void);
} test_case;

#define CASE(fn) {#fn, fn}

int main(void) {
  static const test_case cases[] = {
      CASE(defect_calls_handler_then_aborts),
      CASE(defect_on_host_thread),
      CASE(defect_without_handler),
      CASE(fatal_inside_handler),
      CASE(defect_during_oom),
  };
  int failed = 0;
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    const int ok = cases[i].run();
    printf("%s %s\n", ok ? "PASS" : "FAIL", cases[i].name);
    failed += !ok;
  }
  printf("f02_defect: %d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
