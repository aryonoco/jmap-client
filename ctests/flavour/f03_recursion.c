/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * flavours: release
 *
 * Deep recursion inside the library returns. A build with Nim's stack
 * traces on counts every call and, at a depth of 2,000, writes a trace
 * to stderr and calls exit(1), with no hook consulted. Release builds
 * leave that check out; debug builds keep it by decision, which is why
 * this test is for the release flavour only.
 */
#include "child.h"
#include "jmap_test.h"
#include <stdio.h>

enum { DEPTH = 3000 };

static void body(int marker_fd) {
  (void)marker_fd;
  if (jmap_test_recurse(DEPTH) != DEPTH) {
    _exit(5);
  }
}

int main(void) {
  const child_result r = child_run(body);
  printf("f03_recursion: depth %d, exit %d, signal %d, %zu stderr bytes\n",
         DEPTH, r.exit_code, r.term_signal, r.stderr_bytes);
  return r.exit_code == 0 && r.stderr_bytes == 0 ? 0 : 1;
}
