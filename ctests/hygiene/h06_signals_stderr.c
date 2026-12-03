/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The library leaves the process as it found it: no signal disposition
 * changes across a workload, and nothing is written to stderr. Both are
 * checks that pass trivially if the harness is blind, so two controls
 * are built from this file, each as its own program:
 *
 *   CONTROL_OTHER_NIM  the child also starts a second Nim library built
 *                      with Nim's own signal handlers, which install
 *                      handlers for exactly six signals
 *   CONTROL_STDERR     the child writes 16 bytes to stderr itself
 *
 * The masks are compared signal by signal with sigismember: glibc fills
 * only the part of sigset_t the kernel uses, so a memcmp of the whole
 * struct would report every mask as changed.
 */
/* NSIG is not POSIX; glibc declares it under the default feature set,
 * which the build's _POSIX_C_SOURCE switches off. */
#define _DEFAULT_SOURCE
#include "child.h"
#include "jmap_client.h"
#include "workload.h"
#include <signal.h>
#include <stdio.h>
#include <string.h>

#ifdef CONTROL_OTHER_NIM
/* The static otherlib is built --noMain, so its runtime, and with it
 * Nim's signal handlers, starts only when its host calls this. */
void NimMain(void);
#endif

#define CHECK(cond)                                                            \
  do {                                                                         \
    if (!(cond)) {                                                             \
      fprintf(stderr, "%s:%d: expected %s\n", __FILE__, __LINE__, #cond);      \
      return 1;                                                                \
    }                                                                          \
  } while (0)

typedef struct {
  int known; /* sigaction accepted the number */
  struct sigaction action;
} disposition;

static disposition before[NSIG];
static disposition after[NSIG];

static int snapshot_skips(int sig) { return sig == SIGKILL || sig == SIGSTOP; }

static void snapshot(disposition *into) {
  for (int sig = 1; sig < NSIG; sig++) {
    into[sig].known =
        !snapshot_skips(sig) && sigaction(sig, NULL, &into[sig].action) == 0;
  }
}

static int same_mask(const sigset_t *a, const sigset_t *b) {
  for (int sig = 1; sig < NSIG; sig++) {
    if (sigismember(a, sig) != sigismember(b, sig)) {
      return 0;
    }
  }
  return 1;
}

static int same_disposition(const disposition *a, const disposition *b) {
  return a->known == b->known &&
         (!a->known || (a->action.sa_handler == b->action.sa_handler &&
                        a->action.sa_flags == b->action.sa_flags &&
                        same_mask(&a->action.sa_mask, &b->action.sa_mask)));
}

/* Writes the changed signal numbers, space-separated, as the marker. */
static void body(int marker_fd) {
  snapshot(before);
#ifdef CONTROL_OTHER_NIM
  NimMain();
#endif
  if (canned_workload() != 0 || canned_workload() != 0) {
    _exit(5);
  }
#ifdef CONTROL_STDERR
  static const char noise[] = "h06 control 16B\n";
  _Static_assert(sizeof noise - 1 == 16, "the control writes 16 bytes");
  if (write(STDERR_FILENO, noise, sizeof noise - 1) < 0) {
    _exit(4);
  }
#endif
  snapshot(after);
  char changed[256] = "";
  size_t len = 0;
  for (int sig = 1; sig < NSIG; sig++) {
    if (!same_disposition(&before[sig], &after[sig])) {
      len += (size_t)snprintf(changed + len, sizeof changed - len, "%s%d",
                              len == 0 ? "" : " ", sig);
    }
  }
  if (len > 0 && write(marker_fd, changed, len) < 0) {
    _exit(4);
  }
}

int main(void) {
  const child_result r = child_run(body);
  printf("h06: exit %d, signal %d, changed signals [%s], %zu stderr bytes\n",
         r.exit_code, r.term_signal, r.marker, r.stderr_bytes);
  CHECK(r.exit_code == 0);
#if defined(CONTROL_OTHER_NIM)
  CHECK(strcmp(r.marker, "2 4 6 8 11 13") == 0);
  CHECK(r.stderr_bytes == 0);
#elif defined(CONTROL_STDERR)
  /* the signal comparison is the other control's subject */
  CHECK(r.stderr_bytes == 16);
#else
  CHECK(r.marker[0] == '\0');
  CHECK(r.stderr_bytes == 0);
#endif
  return 0;
}
