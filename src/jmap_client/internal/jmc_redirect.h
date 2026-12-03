/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Forced into every translation unit of the library build, so every
 * allocation the Nim runtime and jmap's code make reaches the host's
 * hooks once they are installed. The runtime file is the one place that
 * must call libc itself, and defines JMC_RUNTIME_FILE to opt out.
 */
#ifndef JMC_REDIRECT_H
#define JMC_REDIRECT_H
/* System prototypes first: the macros below are function-like, so they
 * never rewrite a declaration that is already in place. */
#include <stdlib.h>
#include <string.h>

void *jmc_malloc(size_t size);
void *jmc_calloc(size_t count, size_t size);
void *jmc_realloc(void *ptr, size_t size);
void jmc_free(void *ptr);
char *jmc_strdup(const char *s);

#ifndef JMC_RUNTIME_FILE
#define malloc(size) jmc_malloc(size)
#define calloc(count, size) jmc_calloc(count, size)
#define realloc(ptr, size) jmc_realloc(ptr, size)
#define free(ptr) jmc_free(ptr)
#define strdup(s) jmc_strdup(s)
#endif

#endif
