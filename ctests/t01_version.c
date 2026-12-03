/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
#include "jmap_client.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

/* The status ordinals are the ABI. Pre-1.0 they are not frozen, so
 * these assertions exist to make a renumber a deliberate act: the
 * value beside each name has to be edited here too. */
_Static_assert(JMAP_OK == 0, "ordinal locked");
_Static_assert(JMAP_E_VALIDATION == 1, "ordinal locked");
_Static_assert(JMAP_E_TRANSPORT == 2, "ordinal locked");
_Static_assert(JMAP_E_REQUEST == 3, "ordinal locked");
_Static_assert(JMAP_E_SESSION == 4, "ordinal locked");
_Static_assert(JMAP_E_MISUSE == 5, "ordinal locked");
_Static_assert(JMAP_E_PROTOCOL == 6, "ordinal locked");
_Static_assert(JMAP_E_METHOD == 7, "ordinal locked");
_Static_assert(JMAP_E_SET == 8, "ordinal locked");
_Static_assert(JMAP_E_LIMIT == 9, "ordinal locked");
_Static_assert(JMAP_CLIENT_VERSION_MAJOR == 0, "version macro");
_Static_assert(JMAP_CLIENT_VERSION_MINOR == 2, "version macro");
_Static_assert(JMAP_CLIENT_VERSION_PATCH == 0, "version macro");

/* The macros and jmap_version() are two statements of one version, and
 * a literal on each side holds neither to the other: bump the macros
 * and both assertions still pass while the header and the library
 * disagree. Building the expected string from the macros makes the
 * runtime string answer to them. */
#define JMAP_STRINGIFY_(x) #x
#define JMAP_STRINGIFY(x) JMAP_STRINGIFY_(x)
#define JMAP_EXPECTED_VERSION                                                  \
  JMAP_STRINGIFY(JMAP_CLIENT_VERSION_MAJOR)                                    \
  "." JMAP_STRINGIFY(JMAP_CLIENT_VERSION_MINOR) "." JMAP_STRINGIFY(            \
      JMAP_CLIENT_VERSION_PATCH)

/* Read by the hooks run: this test calls only functions that never
 * start the library, so it must not make a single allocation. */
const int canned_never_starts = 1;

int main(void) {
  for (int c = 0; c <= 9; c++) {
    const char *m = jmap_strerror((jmap_status)c);
    assert(m != NULL && strlen(m) > 0);
  }
  assert(JMAP_E_LIMIT == 9);
  assert(strcmp(jmap_strerror(JMAP_E_LIMIT), "limit exceeded") == 0);
  assert(strcmp(jmap_strerror((jmap_status)999), "unknown status code") == 0);
  assert(strcmp(jmap_version(), JMAP_EXPECTED_VERSION) == 0);
  printf("t01 ok\n");
  return 0;
}
