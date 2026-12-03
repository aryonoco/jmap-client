/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * jmap beside a second, unrelated Nim library in one program. Each Nim
 * library carries a whole Nim runtime, and a runtime whose symbols are
 * global collides with the other one: at link time when both are
 * archives (multiple definitions), and at load time when both are
 * shared (one NimMain or hook interposes the other's). The workload
 * runs on both sides of the other library's call, so a runtime the
 * other one replaced or reset is caught too.
 */
#include "jmap_client.h"
#include "workload.h"
#include <assert.h>
#include <stdio.h>

int other_answer(void);

#ifdef OTHER_NEEDS_NIMMAIN
/* The static otherlib is built --noMain, so its runtime starts only
 * when its host calls this; a shared one starts itself on load. */
void NimMain(void);
#endif

int main(void) {
#ifdef OTHER_NEEDS_NIMMAIN
  NimMain();
#endif
  assert(jmap_init() == JMAP_OK); /* removed in Task 4 */
  assert(canned_workload() == 0);
  assert(other_answer() == 7);
  assert(canned_workload() == 0);
  printf("l01 ok\n");
  return 0;
}
