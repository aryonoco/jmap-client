/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The part of the library that must work before the Nim runtime exists:
 * the allocator table, the fatal handler and the once-only start.
 */
#ifndef JMC_RUNTIME_H
#define JMC_RUNTIME_H
#include "jmap_client.h"

/* Sets the language runtime's fatal hooks. Called once, inside the
 * start, before anything can allocate. */
typedef void (*jmc_installer_fn)(void);

/* 1: started, starting on the first call; 0: finalised. Every caller
 * passes the same installer, which the first start calls. */
int jmc_enter(jmc_installer_fn install_fatal_hooks);
void jmc_global_cleanup(void);
/* times the initialiser ran; never starts the runtime */
int jmc_init_count(void);
jmap_status jmc_set_allocator(const jmap_allocator_t *allocator);
jmap_status jmc_set_fatal_handler(jmap_fatal_fn_t handler, void *userdata);
_Noreturn void jmc_fatal(const char *reason);
/* libc's real free, whatever is installed */
void jmc_libc_free(void *ptr);

/* from the Nim build, renamed by --nimMainPrefix:jmc */
extern void jmcNimMain(void);
extern void jmcNimDestroyGlobals(void);

#endif
