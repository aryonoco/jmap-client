/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * jmap_global_cleanup() and what the library does after it. The header
 * forbids any call after cleanup, but a host that breaks the rule must
 * still get a predictable answer, not a read of torn-down state. Each
 * case runs in a child of its own, because cleanup is once per process
 * and cannot be undone.
 */
#include "child.h"
#include "jmap_client.h"
#include "workload.h"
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

/* A case whose child must run to completion: exit 0, nothing on stderr. */
static int clean_child(void (*body)(int marker_fd)) {
  const child_result r = child_run(body);
  CHECK(r.term_signal == 0);
  CHECK(r.exit_code == 0);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

static void body_cleanup_twice(int marker_fd) {
  (void)marker_fd;
  EXPECT(canned_workload() == 0);
  jmap_global_cleanup();
  jmap_global_cleanup();
}
static int cleanup_twice(void) { return clean_child(body_cleanup_twice); }

static void body_cleanup_before_use(int marker_fd) {
  (void)marker_fd;
  jmap_global_cleanup();
  canned_state st = {NULL, 0, 0, NULL, NULL, 0};
  jmap_transport *t = NULL;
  EXPECT(jmap_transport_new(canned_send, canned_close, &st, &t) ==
         JMAP_E_MISUSE);
  EXPECT(t == NULL);
}
static int cleanup_before_use(void) {
  return clean_child(body_cleanup_before_use);
}

static void body_status_call_after_cleanup(int marker_fd) {
  (void)marker_fd;
  EXPECT(canned_workload() == 0);
  jmap_global_cleanup();
  jmap_client *c = NULL;
  EXPECT(jmap_client_new("https://example.invalid/jmap", "u", "p", NULL, &c) ==
         JMAP_E_MISUSE);
  EXPECT(c == NULL);
}
static int status_call_after_cleanup(void) {
  return clean_child(body_status_call_after_cleanup);
}

static void body_static_reads_after_cleanup(int marker_fd) {
  (void)marker_fd;
  EXPECT(canned_workload() == 0);
  jmap_global_cleanup();
  EXPECT(strcmp(jmap_version(), "0.2.0") == 0);
  EXPECT(strcmp(jmap_strerror(JMAP_OK), "no error") == 0);
}
static int static_reads_after_cleanup(void) {
  return clean_child(body_static_reads_after_cleanup);
}

/* The handle outlives the runtime that made it. An accessor must answer
 * as it does for NULL without reading the handle, and a free must do
 * nothing: both would otherwise touch memory the runtime owned. */
static void body_live_handle_after_cleanup(int marker_fd) {
  (void)marker_fd;
  jmap_client *c = NULL;
  EXPECT(jmap_client_new("https://example.invalid/jmap", "u", "p", NULL, &c) ==
         JMAP_OK);
  EXPECT(c != NULL);
  jmap_global_cleanup();
  EXPECT(strcmp(jmap_errmsg(c), jmap_errmsg(NULL)) == 0);
  jmap_client_free(c);
}
static int live_handle_after_cleanup(void) {
  return clean_child(body_live_handle_after_cleanup);
}

typedef struct {
  const char *name;
  int (*run)(void);
} test_case;

#define CASE(fn) {#fn, fn}

int main(void) {
  static const test_case cases[] = {
      CASE(cleanup_twice),
      CASE(cleanup_before_use),
      CASE(status_call_after_cleanup),
      CASE(static_reads_after_cleanup),
      CASE(live_handle_after_cleanup),
  };
  int failed = 0;
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    const int ok = cases[i].run();
    printf("%s %s\n", ok ? "PASS" : "FAIL", cases[i].name);
    failed += !ok;
  }
  printf("h02_cleanup: %d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
