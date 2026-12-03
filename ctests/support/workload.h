/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * A small canned workload for the tests that care about what the
 * library does to the process, not about any one function's answer: a
 * client on a canned transport, one lazy session fetch, everything
 * freed. Each step reports failure through the return value instead of
 * an assert, so a caller can run it in a child and read the outcome.
 */
#ifndef JMC_WORKLOAD_H
#define JMC_WORKLOAD_H
#include "canned.h"
#include "jmap_client.h"
#include <stdlib.h>
#include <string.h>

static const char *const WORKLOAD_SESSION_JSON =
    "{\"username\":\"test@example.com\",\"apiUrl\":\"https://jmap.example.com/"
    "api/\",\"downloadUrl\":\"https://jmap.example.com/download/{accountId}/"
    "{blobId}/{name}?accept={type}\",\"uploadUrl\":\"https://jmap.example.com/"
    "upload/{accountId}/\",\"eventSourceUrl\":\"https://jmap.example.com/"
    "eventsource/"
    "?types={types}&closeafter={closeafter}&ping={ping}\",\"state\":\"s1\","
    "\"capabilities\":{\"urn:ietf:params:jmap:core\":{\"maxSizeUpload\":"
    "50000000,\"maxConcurrentUpload\":4,\"maxSizeRequest\":10000000,"
    "\"maxConcurrentRequests\":8,\"maxCallsInRequest\":32,\"maxObjectsInGet\":"
    "1000,\"maxObjectsInSet\":500,\"collationAlgorithms\":[\"i;ascii-casemap\","
    "\"i;unicode-casemap\"]}},\"accounts\":{\"A1\":{\"name\":\"test\","
    "\"isPersonal\":true,\"isReadOnly\":false,\"accountCapabilities\":{\"urn:"
    "ietf:params:jmap:mail\":{\"maxMailboxesPerEmail\":100,"
    "\"maxSizeMailboxName\":490,\"maxSizeAttachmentsPerEmail\":50000000,"
    "\"emailQuerySortOptions\":[\"receivedAt\",\"from\"],"
    "\"mayCreateTopLevelMailbox\":true}}}},"
    "\"primaryAccounts\":{\"urn:ietf:params:jmap:mail\":\"A1\"}}";

/* 0 when the primary account reads back as "A1", 1 otherwise. */
static inline int canned_workload(void) {
  const char *bodies[] = {WORKLOAD_SESSION_JSON};
  canned_state st = {bodies, 1, 0, NULL, NULL, 0};
  jmap_transport *t = canned_make_transport(&st);
  if (t == NULL)
    return 1;
  jmap_client *c = NULL;
  const jmap_status made =
      jmap_client_new("https://canned.invalid/jmap", "u", "p", t, &c);
  jmap_transport_free(t);
  int failed = made != JMAP_OK;
  if (!failed) {
    const char *primary = NULL;
    failed = jmap_client_primary_account(c, &primary) != JMAP_OK ||
             primary == NULL || strcmp(primary, "A1") != 0;
  }
  jmap_client_free(c);
  free(st.last_request);
  free(st.last_url);
  return failed;
}
#endif /* JMC_WORKLOAD_H */
