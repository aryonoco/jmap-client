# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## Parser-only replay test for the captured ``Email/get`` response
## with a multipart/alternative MIME tree
## (``tests/testdata/captured/email-multipart-alternative-stalwart.json``).
## Verifies that a partial Email body shape (``properties = [id,
## textBody, htmlBody, bodyValues]``) parses field-by-field via
## ``EmailBodyPart.fromJson`` / ``EmailBodyValue.fromJson``.

{.push raises: [].}

import jmap_client
import jmap_client/internal/types/envelope
import ./mloader
import ../../mtestblock
import ../../mwire_shims

testCase tcapturedEmailMultipartAlternative:
  forEachCapturedServer("email-multipart-alternative", j):
    let resp = envelope.Response.fromWire(j).expect("envelope.Response.fromJson")
    doAssert resp.methodResponses.len == 1
    let inv = resp.methodResponses[0]
    doAssert inv.rawName == "Email/get"

    let getResp = GetResponse[Email].fromWire(resp.argumentsNode(0)).expect(
        "GetResponse[Email].fromJson"
      )
    doAssert getResp.list.len == 1, "Email/get list must carry exactly one entity"

    let email = getResp.list[0]
    doAssert email.textBody.len == 1, "alternative tree exposes one text/plain leaf"
    doAssert email.textBody[0].contentType == "text/plain"
    doAssert email.htmlBody.len == 1, "alternative tree exposes one text/html leaf"
    doAssert email.htmlBody[0].contentType == "text/html"
    doAssert email.bodyValues.len == 2,
      "bvsTextAndHtml must yield two bodyValues entries"
    let textValue = email.bodyValues[email.textBody[0].partId]
    doAssert textValue.value.len > 0, "text bodyValue must carry decoded content"
    let htmlValue = email.bodyValues[email.htmlBody[0].partId]
    doAssert htmlValue.value.len > 0, "html bodyValue must carry decoded content"
