/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The main for the hooks runs of the canned suite. Each ctests/t*.c is
 * compiled with its main renamed to canned_main and linked with this
 * file, so the whole test runs with pointer-tracking hooks installed
 * from the library's first allocation. Every canned test is
 * single-threaded and frees every handle it makes, so after cleanup
 * nothing the library allocated may still be live.
 *
 * A test that calls only functions that never start the library
 * defines canned_never_starts, and is then held to the opposite: not a
 * single allocation. Every other test must show the hooks some.
 */
#include "hooks.h"
#include "jmap_client.h"
#include <assert.h>
#include <stdio.h>

int canned_main(void);
extern const int canned_never_starts __attribute__((weak));

int main(void) {
  if (jmap_global_set_allocator(&hooks_tracking) != JMAP_OK) {
    fprintf(stderr, "hooks: the allocator was refused\n");
    return 1;
  }
  const int rc = canned_main();
  if (rc != 0) {
    return rc;
  }
  jmap_global_cleanup();

  const size_t calls = hooks_calls();
  const size_t foreign = hooks_foreign();
  const size_t outstanding = hooks_outstanding();
  printf("hooks: %zu calls, %zu foreign, %zu outstanding\n", calls, foreign,
         outstanding);
  fflush(stdout);
  if (&canned_never_starts != NULL) {
    assert(calls == 0); /* static reads never start or allocate */
  } else {
    assert(calls > 0); /* the hooks see allocations at all */
  }
  assert(foreign == 0);     /* never a pointer the hooks did not return */
  assert(outstanding == 0); /* hard gate: nothing is left */
  return 0;
}
