/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * A host that knows nothing about Nim or jmap: it loads the plug-in
 * named on its command line, privately, and runs it. It is the shape of
 * the real use, such as a mail client's plug-in directory, and is built
 * without the sanitizers because a sanitized shared object loaded by an
 * unsanitized host fails for reasons of its own.
 */
#include <dlfcn.h>
#include <stdio.h>

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s <plug-in.so>\n", argv[0]);
    return 1;
  }
  void *plugin = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (plugin == NULL) {
    fprintf(stderr, "dlopen: %s\n", dlerror());
    return 1;
  }
  int (*run)(void);
  /* dlsym returns void *; POSIX requires this cast to be representable,
   * which -std=c11 -Wpedantic would flag but the build does not enable. */
  *(void **)(&run) = dlsym(plugin, "plugin_run");
  if (run == NULL) {
    fprintf(stderr, "dlsym: %s\n", dlerror());
    return 1;
  }
  const int result = run();
  printf("plugin_run: %d\n", result);
  return result;
}
