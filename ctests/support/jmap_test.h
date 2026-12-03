/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * The extra exports of the test flavour, libjmap_client_test. They exist
 * only there: the shipped library neither defines nor declares them, and
 * jmap_client.h does not include this file.
 */
#ifndef JMAP_TEST_H
#define JMAP_TEST_H

/* How many times the runtime's start has run. Never starts the runtime. */
int jmap_test_init_count(void);

/* Starts the runtime, then indexes past the end of a seq. */
void jmap_test_force_defect(void);

/* Starts the runtime, makes depth nested Nim calls and returns depth. */
int jmap_test_recurse(int depth);

#endif /* JMAP_TEST_H */
