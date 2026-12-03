/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */

/* One libFuzzer harness for every target in fuzz/targets.nim. The target
 * is chosen when the harness is compiled, with -DFUZZ_ENTRY=fuzz_<name>,
 * so each binary drives exactly one decoder and its corpus stays its own.
 */
#include <stddef.h>
#include <stdint.h>

#ifndef FUZZ_ENTRY
#error "compile with -DFUZZ_ENTRY=fuzz_<name>"
#endif

extern void fuzz_install_hooks(void);
extern void fuzzNimMain(void);
extern int FUZZ_ENTRY(const uint8_t *data, size_t size);

int LLVMFuzzerInitialize(int *argc, char ***argv) {
  (void)argc;
  (void)argv;
  /* The hooks go in first: starting the Nim runtime may already allocate,
   * and a Defect there must end in abort() like any other. */
  fuzz_install_hooks();
  fuzzNimMain();
  return 0;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  (void)FUZZ_ENTRY(data, size);
  /* libFuzzer reserves every other return value. */
  return 0;
}
