/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * An entity the library could not decode must not vanish from a C
 * result: the C surface has nowhere to hand an item failure, so the
 * call that met one fails as a whole and says where.
 */
#include "canned.h"
#include "jmap_client.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static const char *SESSION_JSON =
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

/*
 * The second email's id is empty. "id": 5 would not do: an email's id
 * is optional, and an optional member of the wrong JSON kind reads as
 * absent, so that email would decode without an id. An empty string is
 * of the right kind but no Id, so that email alone cannot be decoded.
 */
static const char *EMAIL_GET_ONE_BAD =
    "{\"methodResponses\":[[\"Email/get\",{\"accountId\":\"A1\","
    "\"state\":\"es1\",\"list\":[{\"id\":\"em-1\"},{\"id\":\"\"},"
    "{\"id\":\"em-3\"}],\"notFound\":[]},\"c0\"]],\"sessionState\":\"s1\"}";

static const char *EMAIL_GET_ALL_SOUND =
    "{\"methodResponses\":[[\"Email/get\",{\"accountId\":\"A1\","
    "\"state\":\"es1\",\"list\":[{\"id\":\"em-1\"},{\"id\":\"em-2\"},"
    "{\"id\":\"em-3\"}],\"notFound\":[]},\"c0\"]],\"sessionState\":\"s1\"}";

int main(void) {
  const char *bodies[] = {SESSION_JSON, EMAIL_GET_ONE_BAD, EMAIL_GET_ALL_SOUND};
  canned_state st = {bodies, 3, 0, NULL, NULL, 0};
  jmap_transport *t = canned_make_transport(&st);
  assert(t != NULL);
  jmap_client *c = NULL;
  assert(jmap_client_new("https://canned.invalid/jmap", "u", "p", t, &c) ==
         JMAP_OK);
  jmap_transport_free(t);
  const char *acct = NULL;
  assert(jmap_client_primary_account(c, &acct) == JMAP_OK);

  const char *ids[] = {"em-1", "em-2", "em-3"};

  /* One undecodable email fails the call; the out parameter is not
   * written, so the two sound emails are not passed off as the whole. */
  jmap_emails *out = NULL;
  assert(jmap_get_emails(c, acct, ids, 3, &out) == JMAP_E_PROTOCOL);
  assert(out == NULL);
  assert(strstr(jmap_errmsg(c), "1 item(s) could not be decoded") != NULL);
  assert(strstr(jmap_errmsg(c), "/list/1") != NULL);
  assert(jmap_errtype(c) == NULL);

  /* The same answer with every email sound succeeds with all three. */
  assert(jmap_get_emails(c, acct, ids, 3, &out) == JMAP_OK);
  assert(out != NULL);
  assert(jmap_emails_count(out) == 3);

  jmap_emails_free(out);
  jmap_client_free(c);
  free(st.last_request);
  free(st.last_url);
  printf("t15 ok\n");
  return 0;
}
