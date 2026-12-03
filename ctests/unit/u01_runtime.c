/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The runtime file on its own, before any Nim build uses it. The two
 * Nim entry points are stubs here, so the lifecycle can be watched from
 * outside: how often the runtime would have started and been torn
 * down. Every case runs in a fresh child, because the state under test
 * is per process and cannot be reset.
 */
#include "child.h"
#include "hooks.h"
#include "jmc_redirect.h"
#include "jmc_runtime.h"
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static atomic_int nim_main_calls;
static atomic_int nim_destroy_calls;
static atomic_int installer_calls;

/* The start's steps take numbers from one counter, in the order they
 * run; 0 means the step never ran. */
static atomic_int steps_taken;
static atomic_int installer_step;
static atomic_int nim_main_step;

static void take_step(atomic_int *step) {
  int unset = 0;
  atomic_compare_exchange_strong(step, &unset,
                                 atomic_fetch_add(&steps_taken, 1) + 1);
}

/* NimMain does real work, so the stub takes a little time too: an
 * initialiser that is not run under a once primitive then shows itself
 * by running more than once while other threads arrive. */
void jmcNimMain(void) {
  take_step(&nim_main_step);
  const struct timespec pause = {.tv_sec = 0, .tv_nsec = 2000000};
  nanosleep(&pause, NULL);
  atomic_fetch_add(&nim_main_calls, 1);
}

/* Stands in for the Nim build's installer of its fatal hooks. */
static void install_stub(void) {
  take_step(&installer_step);
  atomic_fetch_add(&installer_calls, 1);
}

void jmcNimDestroyGlobals(void) { atomic_fetch_add(&nim_destroy_calls, 1); }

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

static void *other_malloc(void *userdata, size_t size) {
  (void)userdata;
  return malloc(size);
}
static void *other_realloc(void *userdata, void *ptr, size_t size) {
  (void)userdata;
  return realloc(ptr, size);
}
static void other_free(void *userdata, void *ptr) {
  (void)userdata;
  free(ptr);
}
static const jmap_allocator_t other_table = {
    .malloc_fn = other_malloc,
    .realloc_fn = other_realloc,
    .free_fn = other_free,
    .userdata = &nim_main_calls, /* any non-NULL value */
};

/* A case whose child must run to completion: exit 0, nothing on stderr. */
static int clean_child(void (*body)(int marker_fd)) {
  const child_result r = child_run(body);
  CHECK(r.term_signal == 0);
  CHECK(r.exit_code == 0);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

/* ---- trampolines ---- */

static void body_no_hooks_is_libc(int marker_fd) {
  (void)marker_fd;
  void *p = jmc_malloc(0);
  EXPECT(p != NULL);
  jmc_free(p);
  jmc_free(NULL);
  char *s = jmc_strdup("abc");
  EXPECT(s != NULL && strcmp(s, "abc") == 0);
  jmc_free(s);
}
static int no_hooks_is_libc(void) { return clean_child(body_no_hooks_is_libc); }

static void body_malloc_zero_asks_for_one(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_OK);
  void *p = jmc_malloc(0);
  EXPECT(p != NULL);
  EXPECT(atomic_load(&hooks_count.malloc_calls) == 1);
  EXPECT(hooks_count.sizes[0] == 1);
  jmc_free(p);
}
static int malloc_zero_asks_for_one(void) {
  return clean_child(body_malloc_zero_asks_for_one);
}

static void body_calloc_overflow(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_OK);
  EXPECT(jmc_calloc(SIZE_MAX / 2, 4) == NULL);
  EXPECT(atomic_load(&hooks_count.malloc_calls) == 0);
}
static int calloc_overflow(void) { return clean_child(body_calloc_overflow); }

static void body_calloc_zeroes(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_OK);
  unsigned char *p = jmc_calloc(16, 8);
  EXPECT(p != NULL);
  EXPECT(atomic_load(&hooks_count.malloc_calls) == 1);
  EXPECT(hooks_count.sizes[0] == 128);
  for (size_t i = 0; i < 128; i++) {
    EXPECT(p[i] == 0);
  }
  jmc_free(p);
}
static int calloc_zeroes(void) { return clean_child(body_calloc_zeroes); }

static void body_calloc_zero_count(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_OK);
  void *p = jmc_calloc(0, 8);
  EXPECT(p != NULL);
  EXPECT(atomic_load(&hooks_count.malloc_calls) == 1);
  EXPECT(hooks_count.sizes[0] == 1);
  jmc_free(p);
}
static int calloc_zero_count(void) {
  return clean_child(body_calloc_zero_count);
}

static void body_realloc_edges(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_OK);
  void *p = jmc_realloc(NULL, 32);
  EXPECT(p != NULL);
  EXPECT(atomic_load(&hooks_count.malloc_calls) == 1);
  EXPECT(atomic_load(&hooks_count.realloc_calls) == 0);
  EXPECT(jmc_realloc(p, 0) == NULL);
  EXPECT(atomic_load(&hooks_count.free_calls) == 1);
  EXPECT(atomic_load(&hooks_count.realloc_calls) == 0);
}
static int realloc_edges(void) { return clean_child(body_realloc_edges); }

static void body_free_null_skips_hook(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_OK);
  jmc_free(NULL);
  EXPECT(atomic_load(&hooks_count.free_calls) == 0);
}
static int free_null_skips_hook(void) {
  return clean_child(body_free_null_skips_hook);
}

/* ---- allocator setter ---- */

static void body_allocator_set_once(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_allocator(NULL) == JMAP_E_MISUSE);
  jmap_allocator_t partial = hooks_counting;
  partial.malloc_fn = NULL;
  EXPECT(jmc_set_allocator(&partial) == JMAP_E_MISUSE);
  partial = hooks_counting;
  partial.realloc_fn = NULL;
  EXPECT(jmc_set_allocator(&partial) == JMAP_E_MISUSE);
  partial = hooks_counting;
  partial.free_fn = NULL;
  EXPECT(jmc_set_allocator(&partial) == JMAP_E_MISUSE);

  jmap_allocator_t first = hooks_counting;
  first.userdata = NULL;
  EXPECT(jmc_set_allocator(&first) == JMAP_OK);
  /* the table was copied: changing the caller's copy changes nothing */
  first.malloc_fn = NULL;
  EXPECT(jmc_set_allocator(&other_table) == JMAP_E_MISUSE);
  void *p = jmc_malloc(8);
  EXPECT(p != NULL);
  EXPECT(atomic_load(&hooks_count.malloc_calls) == 1);
  jmc_free(p);
}
static int allocator_set_once(void) {
  return clean_child(body_allocator_set_once);
}

static void body_allocator_after_start(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_enter(install_stub) == 1);
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_E_MISUSE);
}
static int allocator_after_start(void) {
  return clean_child(body_allocator_after_start);
}

/* ---- lifecycle ---- */

static void body_enter_starts_once(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_init_count() == 0);
  EXPECT(jmc_enter(install_stub) == 1);
  EXPECT(jmc_enter(install_stub) == 1);
  EXPECT(jmc_init_count() == 1);
  EXPECT(atomic_load(&nim_main_calls) == 1);
}
static int enter_starts_once(void) {
  return clean_child(body_enter_starts_once);
}

enum { RACERS = 64 };
static pthread_barrier_t race_barrier;

static void *race_enter(void *arg) {
  (void)arg;
  pthread_barrier_wait(&race_barrier);
  return (void *)(intptr_t)jmc_enter(install_stub);
}

static void body_enter_once_under_race(int marker_fd) {
  (void)marker_fd;
  pthread_t threads[RACERS];
  EXPECT(pthread_barrier_init(&race_barrier, NULL, RACERS) == 0);
  for (int i = 0; i < RACERS; i++) {
    EXPECT(pthread_create(&threads[i], NULL, race_enter, NULL) == 0);
  }
  int started = 0;
  for (int i = 0; i < RACERS; i++) {
    void *rc = NULL;
    EXPECT(pthread_join(threads[i], &rc) == 0);
    started += (int)(intptr_t)rc;
  }
  pthread_barrier_destroy(&race_barrier);
  EXPECT(started == RACERS);
  EXPECT(jmc_init_count() == 1);
}
static int enter_once_under_race(void) {
  return clean_child(body_enter_once_under_race);
}

static void body_installer_runs_once_before_nimmain(int marker_fd) {
  (void)marker_fd;
  pthread_t threads[RACERS];
  EXPECT(pthread_barrier_init(&race_barrier, NULL, RACERS) == 0);
  for (int i = 0; i < RACERS; i++) {
    EXPECT(pthread_create(&threads[i], NULL, race_enter, NULL) == 0);
  }
  for (int i = 0; i < RACERS; i++) {
    EXPECT(pthread_join(threads[i], NULL) == 0);
  }
  pthread_barrier_destroy(&race_barrier);
  EXPECT(atomic_load(&installer_calls) == 1);
  EXPECT(atomic_load(&installer_step) == 1);
  EXPECT(atomic_load(&nim_main_step) == 2);
}
static int installer_runs_once_before_nimmain(void) {
  return clean_child(body_installer_runs_once_before_nimmain);
}

static void body_cleanup_from_unstarted(int marker_fd) {
  (void)marker_fd;
  jmc_global_cleanup();
  EXPECT(jmc_enter(install_stub) == 0);
  EXPECT(atomic_load(&nim_main_calls) == 0);
  EXPECT(atomic_load(&installer_calls) == 0);
  EXPECT(atomic_load(&nim_destroy_calls) == 0);
  EXPECT(jmc_set_allocator(&hooks_counting) == JMAP_E_MISUSE);
}
static int cleanup_from_unstarted(void) {
  return clean_child(body_cleanup_from_unstarted);
}

static void body_cleanup_from_started(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_enter(install_stub) == 1);
  jmc_global_cleanup();
  jmc_global_cleanup();
  EXPECT(atomic_load(&nim_destroy_calls) == 1);
  EXPECT(jmc_enter(install_stub) == 0);
  EXPECT(atomic_load(&nim_main_calls) == 1);
}
static int cleanup_from_started(void) {
  return clean_child(body_cleanup_from_started);
}

/* ---- fatal handler ---- */

static void marker_handler(void *userdata, const char *reason) {
  const int fd = (int)(intptr_t)userdata;
  if (write(fd, reason, strlen(reason)) < 0) {
    _exit(4);
  }
}

static void other_handler(void *userdata, const char *reason) {
  (void)userdata;
  (void)reason;
}

static void body_fatal_set_once(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_set_fatal_handler(NULL, NULL) == JMAP_E_MISUSE);
  EXPECT(jmc_set_fatal_handler(other_handler, NULL) == JMAP_OK);
  EXPECT(jmc_set_fatal_handler(other_handler, NULL) == JMAP_E_MISUSE);
}

static void body_fatal_set_after_start(int marker_fd) {
  (void)marker_fd;
  EXPECT(jmc_enter(install_stub) == 1);
  EXPECT(jmc_set_fatal_handler(other_handler, NULL) == JMAP_OK);
}

static int fatal_set_once(void) {
  return clean_child(body_fatal_set_once) &&
         clean_child(body_fatal_set_after_start);
}

static void body_fatal_calls_handler(int marker_fd) {
  EXPECT(jmc_set_fatal_handler(marker_handler, (void *)(intptr_t)marker_fd) ==
         JMAP_OK);
  jmc_fatal("out of memory");
}
static int fatal_calls_handler_then_aborts(void) {
  const child_result r = child_run(body_fatal_calls_handler);
  CHECK(r.term_signal == SIGABRT);
  CHECK(strcmp(r.marker, "out of memory") == 0);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

static void body_fatal_without_handler(int marker_fd) {
  (void)marker_fd;
  jmc_fatal("out of memory");
}
static int fatal_without_handler(void) {
  const child_result r = child_run(body_fatal_without_handler);
  CHECK(r.term_signal == SIGABRT);
  CHECK(r.marker[0] == '\0');
  CHECK(r.stderr_bytes == 0);
  return 1;
}

static void reentrant_handler(void *userdata, const char *reason) {
  const int fd = (int)(intptr_t)userdata;
  if (write(fd, reason, 1) < 0) {
    _exit(4);
  }
  jmc_fatal("internal bug check");
}

static void body_fatal_inside_handler(int marker_fd) {
  EXPECT(jmc_set_fatal_handler(reentrant_handler,
                               (void *)(intptr_t)marker_fd) == JMAP_OK);
  jmc_fatal("out of memory");
}
static int fatal_inside_handler(void) {
  const child_result r = child_run(body_fatal_inside_handler);
  CHECK(r.term_signal == SIGABRT);
  CHECK(strlen(r.marker) == 1);
  CHECK(r.stderr_bytes == 0);
  return 1;
}

/* ---- races on the setters ---- */

enum { RACE_ROUNDS = 50 };
static pthread_barrier_t pair_barrier;

static void *race_set_allocator(void *arg) {
  pthread_barrier_wait(&pair_barrier);
  return (void *)(intptr_t)jmc_set_allocator(arg);
}

static void *race_set_fatal(void *arg) {
  (void)arg;
  pthread_barrier_wait(&pair_barrier);
  return (void *)(intptr_t)jmc_set_fatal_handler(other_handler, NULL);
}

static void *race_first_enter(void *arg) {
  (void)arg;
  pthread_barrier_wait(&pair_barrier);
  return (void *)(intptr_t)jmc_enter(install_stub);
}

/* Runs two threads released together and returns their results. */
static void race_pair(void *(*a)(void *), void *a_arg, void *(*b)(void *),
                      void *b_arg, intptr_t *a_rc, intptr_t *b_rc) {
  pthread_t ta;
  pthread_t tb;
  EXPECT(pthread_barrier_init(&pair_barrier, NULL, 2) == 0);
  EXPECT(pthread_create(&ta, NULL, a, a_arg) == 0);
  EXPECT(pthread_create(&tb, NULL, b, b_arg) == 0);
  void *ra = NULL;
  void *rb = NULL;
  EXPECT(pthread_join(ta, &ra) == 0);
  EXPECT(pthread_join(tb, &rb) == 0);
  pthread_barrier_destroy(&pair_barrier);
  *a_rc = (intptr_t)ra;
  *b_rc = (intptr_t)rb;
}

static void body_setter_races(int marker_fd) {
  (void)marker_fd;
  intptr_t a = 0;
  intptr_t b = 0;
  race_pair(race_set_allocator, (void *)&hooks_counting, race_set_allocator,
            (void *)&other_table, &a, &b);
  EXPECT((a == JMAP_OK) != (b == JMAP_OK));
  EXPECT(a == JMAP_E_MISUSE || b == JMAP_E_MISUSE);
  race_pair(race_set_fatal, NULL, race_set_fatal, NULL, &a, &b);
  EXPECT((a == JMAP_OK) != (b == JMAP_OK));
  EXPECT(a == JMAP_E_MISUSE || b == JMAP_E_MISUSE);
}
static int setter_races(void) {
  for (int i = 0; i < RACE_ROUNDS; i++) {
    if (!clean_child(body_setter_races)) {
      return 0;
    }
  }
  return 1;
}

static void body_set_races_first_enter(int marker_fd) {
  (void)marker_fd;
  intptr_t set = 0;
  intptr_t entered = 0;
  race_pair(race_set_allocator, (void *)&hooks_counting, race_first_enter, NULL,
            &set, &entered);
  EXPECT(entered == 1);
  EXPECT(set == JMAP_OK || set == JMAP_E_MISUSE);
  void *p = jmc_malloc(8);
  EXPECT(p != NULL);
  EXPECT((atomic_load(&hooks_count.malloc_calls) == 1) == (set == JMAP_OK));
  jmc_free(p);
}
static int set_races_first_enter(void) {
  for (int i = 0; i < RACE_ROUNDS; i++) {
    if (!clean_child(body_set_races_first_enter)) {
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
      CASE(no_hooks_is_libc),       CASE(malloc_zero_asks_for_one),
      CASE(calloc_overflow),        CASE(calloc_zeroes),
      CASE(calloc_zero_count),      CASE(realloc_edges),
      CASE(free_null_skips_hook),   CASE(allocator_set_once),
      CASE(allocator_after_start),  CASE(enter_starts_once),
      CASE(enter_once_under_race),  CASE(installer_runs_once_before_nimmain),
      CASE(cleanup_from_unstarted), CASE(cleanup_from_started),
      CASE(fatal_set_once),         CASE(fatal_calls_handler_then_aborts),
      CASE(fatal_without_handler),  CASE(fatal_inside_handler),
      CASE(setter_races),           CASE(set_races_first_enter),
  };
  int failed = 0;
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    const int ok = cases[i].run();
    printf("%s %s\n", ok ? "PASS" : "FAIL", cases[i].name);
    failed += !ok;
  }
  printf("u01_runtime: %d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
