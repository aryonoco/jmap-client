/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The host's allocator running out of memory, wherever it happens: the
 * library's very first allocation, the start, a later call, a realloc.
 * Each must end in the host's fatal handler with "out of memory" and
 * then abort(), with nothing on stderr; never in Nim's own exit(1), and
 * never in a NULL dereference. Every case dies, so each runs in a child
 * of its own.
 */
#include "child.h"
#include "hooks.h"
#include "jmap_client.h"
#include "workload.h"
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

/* The failing hooks, and the marker handler unless marker_fd is -1. */
static void prepare(int marker_fd) {
  EXPECT(jmap_global_set_allocator(&hooks_failing) == JMAP_OK);
  if (marker_fd >= 0) {
    EXPECT(jmap_global_set_fatal_handler(
               marker_handler, (void *)(intptr_t)marker_fd) == JMAP_OK);
  }
}

static int aborted_with(void (*body)(int marker_fd), const char *marker) {
  const child_result r = child_run(body);
  CHECK(r.term_signal == SIGABRT);
  CHECK(strcmp(r.marker, marker) == 0);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

static void body_oom_first_allocation(int marker_fd) {
  prepare(marker_fd);
  hooks_fail_after(0);
  canned_workload();
}
static int oom_first_allocation(void) {
  return aborted_with(body_oom_first_allocation, "out of memory");
}

/* The start alone allocates more than 50 times. */
static void body_oom_during_start(int marker_fd) {
  prepare(marker_fd);
  hooks_fail_after(50);
  canned_workload();
}
static int oom_during_start(void) {
  return aborted_with(body_oom_during_start, "out of memory");
}

static void body_oom_after_start(int marker_fd) {
  prepare(marker_fd);
  EXPECT(canned_workload() == 0);
  hooks_fail_after(0);
  canned_workload();
}
static int oom_after_start(void) {
  return aborted_with(body_oom_after_start, "out of memory");
}

static void body_oom_without_handler(int marker_fd) {
  (void)marker_fd;
  prepare(-1);
  hooks_fail_after(0);
  canned_workload();
}
static int oom_without_handler(void) {
  return aborted_with(body_oom_without_handler, "");
}

enum { REALLOC_ROUNDS = 20 };

/* Nothing but realloc_fn fails, so the NULL can only come back through
 * the library's handling of a failed realloc. If the workload never
 * reallocated, the case would prove nothing, so the child then exits
 * with a message instead of aborting. */
static void body_oom_from_realloc(int marker_fd) {
  prepare(marker_fd);
  EXPECT(canned_workload() == 0);
  hooks_fail_realloc_after(0);
  for (int i = 0; i < REALLOC_ROUNDS; i++) {
    canned_workload();
  }
  dprintf(STDERR_FILENO, "%d workloads made %zu realloc_fn calls\n",
          REALLOC_ROUNDS, hooks_reallocs());
  _exit(1);
}
static int oom_from_realloc(void) {
  return aborted_with(body_oom_from_realloc, "out of memory");
}

typedef struct {
  const char *name;
  int (*run)(void);
} test_case;

#define CASE(fn) {#fn, fn}

int main(void) {
  static const test_case cases[] = {
      CASE(oom_first_allocation), CASE(oom_during_start), CASE(oom_after_start),
      CASE(oom_without_handler),  CASE(oom_from_realloc),
  };
  int failed = 0;
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    const int ok = cases[i].run();
    printf("%s %s\n", ok ? "PASS" : "FAIL", cases[i].name);
    failed += !ok;
  }
  printf("h05_oom: %d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
