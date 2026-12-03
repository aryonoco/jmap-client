# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The structural scanner (Layer 2). It delimits one JSON value inside a body
## without parsing it: no allocation, no recursion and no library underneath.
## The reader uses it to skip unknown members, to size strings and lists
## before it allocates, and to record the span of each method result and
## entity for decoding later.
##
## It follows only string boundaries, backslashes, comments and one bracket
## depth counter. It does not check escapes, numbers or literals and does not
## match bracket kinds, and that is deliberate: whatever it delimits is either
## decoded by the real lexer, which checks everything, or not decoded at all.
## It fails only when the input ends inside a value, or holds none.

{.push raises: [], noSideEffect.}
{.experimental: "strictCaseObjects".}

import results

import ../types/span

type
  Mode = enum
    ## The scan's state. ``mLead`` is before the value begins and ``mCode``
    ## inside a container; a comment hands back to whichever holds.
    mLead
    mCode
    mSlash
    mScalar
    mString
    mEscape
    mLine
    mBlock
    mBlockStar

  ValueKind = enum
    vkString
    vkContainer
    vkScalar

  ItemState = enum
    ## Whether a comma has been seen since the last element began, so that a
    ## trailing comma adds nothing to the count.
    isBetween
    isWithin

  Verdict = enum
    ## What one octet did to the scan.
    vMore
    vEndsBefore ## The value ended one octet earlier; this octet is not part of it.
    vEndsAfter ## This octet is the last of the value.
    vNoValue ## This octet cannot begin a value.

type Cursor = object
  ## Where the scan stands: the mode, the bracket depth, the offset of the
  ## value's first octet and the running element count.
  mode*: Mode
  kind*: ValueKind
  depth*: int
  first*: int
  items*: int
  item*: ItemState

type Delimited = object
  ## One scanned value: its octets ``[a, b)``, its kind and, for a
  ## container, its element count.
  a*, b*: int
  kind*: ValueKind
  items*: int

func isSpace(c: char): bool =
  ## The four octets the grammar accepts between tokens.
  c == ' ' or c == '\t' or c == '\n' or c == '\r'

func isCloser(c: char): bool =
  ## Either bracket closes; the scanner does not tell the kinds apart.
  c == ']' or c == '}'

func isOpener(c: char): bool =
  ## Either bracket opens a container.
  c == '[' or c == '{'

func endsScalar(c: char): bool =
  ## Octets a bare token cannot contain, so the token stops before them.
  c.isSpace or c.isCloser or c.isOpener or c == ',' or c == ':' or c == '"' or c == '/'

func resting(cur: Cursor): Mode =
  ## The mode a comment returns to: before the value begins, or inside it.
  if cur.depth == 0: mLead else: mCode

func beginItem(cur: var Cursor) =
  ## Counts an element of the container itself, never of one nested in it.
  if cur.depth == 1 and cur.item == isBetween:
    inc cur.items
    cur.item = isWithin

func openValue(cur: var Cursor, c: char, i: int) =
  ## The first octet of the value decides its kind.
  cur.first = i
  if c == '"':
    cur.mode = mString
    cur.kind = vkString
  elif c.isOpener:
    cur.mode = mCode
    cur.kind = vkContainer
    cur.depth = 1
  else:
    cur.mode = mScalar
    cur.kind = vkScalar

func leadStep(cur: var Cursor, c: char, i: int): Verdict =
  ## Before the value: skip space, open a comment, or begin the value.
  if c.isSpace:
    vMore
  elif c == '/':
    cur.mode = mSlash
    vMore
  elif c.isCloser or c == ',' or c == ':':
    vNoValue
  else:
    cur.openValue(c, i)
    vMore

func closeBracket(cur: var Cursor): Verdict =
  ## Any closer lowers the depth; the kind is not matched, by design.
  dec cur.depth
  if cur.depth == 0: vEndsAfter else: vMore

func codeStep(cur: var Cursor, c: char): Verdict =
  ## Inside a container: track depth, and begin strings and comments.
  if c.isSpace:
    vMore
  elif c == '/':
    cur.mode = mSlash
    vMore
  elif c.isCloser:
    cur.closeBracket()
  elif c == ',':
    if cur.depth == 1:
      cur.item = isBetween
    vMore
  else:
    cur.beginItem()
    if c == '"':
      cur.mode = mString
    elif c.isOpener:
      inc cur.depth
    vMore

func slashStep(cur: var Cursor, c: char, i: int): Verdict =
  ## After ``/``. Anything but a second ``/`` or a ``*`` is a stray octet the
  ## real lexer will refuse, so it is handled as if the slash were not there.
  if c == '/':
    cur.mode = mLine
    vMore
  elif c == '*':
    cur.mode = mBlock
    vMore
  elif cur.depth == 0:
    cur.mode = mLead
    cur.leadStep(c, i)
  else:
    cur.mode = mCode
    cur.codeStep(c)

func stringStep(cur: var Cursor, c: char): Verdict =
  ## Inside a string: only a backslash and the closing quote matter.
  if c == '\\':
    cur.mode = mEscape
    vMore
  elif c == '"':
    if cur.depth == 0:
      vEndsAfter
    else:
      cur.mode = mCode
      vMore
  else:
    vMore

func commentStep(cur: var Cursor, c: char): Verdict =
  ## Inside a line or block comment; neither hides anything but its own end.
  case cur.mode
  of mLine:
    if c == '\n' or c == '\r':
      cur.mode = cur.resting()
  of mBlock:
    if c == '*':
      cur.mode = mBlockStar
  of mBlockStar:
    if c == '/':
      cur.mode = cur.resting()
    elif c != '*':
      cur.mode = mBlock
  of mLead, mCode, mSlash, mScalar, mString, mEscape:
    discard
  vMore

func step(cur: var Cursor, c: char, i: int): Verdict =
  ## Advances the scan by the octet ``c`` at offset ``i``.
  case cur.mode
  of mLead:
    cur.leadStep(c, i)
  of mCode:
    cur.codeStep(c)
  of mSlash:
    cur.slashStep(c, i)
  of mScalar:
    if c.endsScalar: vEndsBefore else: vMore
  of mString:
    cur.stringStep(c)
  of mEscape:
    cur.mode = mString
    vMore
  of mLine, mBlock, mBlockStar:
    cur.commentStep(c)

func delimit(s: openArray[char], start: int): Opt[Delimited] =
  ## The one scan every question rides on. A bare token has no closing octet,
  ## so the end of the input completes it; everything else must close.
  if start < 0:
    return Opt.none(Delimited)
  var cur = Cursor(mode: mLead, item: isBetween)
  for i in start ..< s.len:
    case cur.step(s[i], i)
    of vMore:
      discard
    of vEndsBefore:
      return Opt.some(Delimited(a: cur.first, b: i, kind: cur.kind, items: cur.items))
    of vEndsAfter:
      return
        Opt.some(Delimited(a: cur.first, b: i + 1, kind: cur.kind, items: cur.items))
    of vNoValue:
      return Opt.none(Delimited)
  case cur.mode
  of mScalar:
    Opt.some(Delimited(a: cur.first, b: s.len, kind: cur.kind, items: cur.items))
  of mLead, mCode, mSlash, mString, mEscape, mLine, mBlock, mBlockStar:
    Opt.none(Delimited)

func valueEnd*(s: openArray[char], start: int): Opt[int] =
  ## One past the last octet of the value that starts at or after ``start``
  ## (white space and comments before it are skipped). None when the input
  ## ends inside the value, or holds no value.
  for d in delimit(s, start):
    return Opt.some(d.b)
  Opt.none(int)

func valueSpan*(s: openArray[char], start: int): Opt[Span] =
  ## The same value as ``[a, b)``, with ``a`` at its first octet.
  for d in delimit(s, start):
    return Opt.some(Span(a: d.a, b: d.b))
  Opt.none(Span)

func countItems*(s: openArray[char], start: int): Opt[int] =
  ## Elements of the array, or members of the object, at ``start``. None for
  ## any other kind of value.
  for d in delimit(s, start):
    case d.kind
    of vkContainer:
      return Opt.some(d.items)
    of vkString, vkScalar:
      return Opt.none(int)
  Opt.none(int)

func stringLen*(s: openArray[char], start: int): Opt[int] =
  ## Octets between the quotes of the string at ``start``, escapes uncounted.
  for d in delimit(s, start):
    case d.kind
    of vkString:
      return Opt.some(d.b - d.a - 2)
    of vkContainer, vkScalar:
      return Opt.none(int)
  Opt.none(int)

func opensComment(s: openArray[char], i: int, second: char): bool =
  ## Whether a comment opened by ``/`` and ``second`` starts at ``i``.
  let next = i + 1
  next < s.len and s[i] == '/' and s[next] == second

func lineCommentEnd(s: openArray[char], start: int): int =
  ## One past the line comment at ``start``: at its line break, or the end.
  var i = start + 2
  while i < s.len and s[i] != '\n' and s[i] != '\r':
    inc i
  i

func blockCommentEnd(s: openArray[char], start: int): int =
  ## One past the ``*/`` closing the block comment at ``start``, or the end.
  var i = start + 2
  var next = i + 1
  while next < s.len:
    if s[i] == '*' and s[next] == '/':
      return next + 1
    i = next
    inc next
  s.len

func blankEnd(s: openArray[char], start: int): int =
  ## The first offset at or after ``start`` that is neither white space nor
  ## inside a comment; ``s.len`` when there is none.
  var i = max(start, 0)
  while i < s.len:
    if s[i].isSpace:
      inc i
    elif opensComment(s, i, '/'):
      i = lineCommentEnd(s, i)
    elif opensComment(s, i, '*'):
      i = blockCommentEnd(s, i)
    else:
      return i
  s.len

func isNamed(s: openArray[char], key: Span, name: string): bool =
  ## Whether the string token at ``key`` holds ``name``, octet for octet.
  if key.b - key.a - 2 != name.len or s[key.a] != '"':
    return false
  for i, c in name:
    let at = key.a + 1 + i
    if s[at] != c:
      return false
  true

func memberNamed*(s: openArray[char], start: int, name: string): bool =
  ## Whether the object at ``start`` has a member called ``name``, compared
  ## as sent. Only the object's own members are looked at. A malformed object
  ## answers false; the real lexer reports it when it reads the object.
  let whole = valueSpan(s, start).valueOr:
    return false
  if s[whole.a] != '{':
    return false
  var i = whole.a + 1
  while i < whole.b:
    i = blankEnd(s, i)
    if i >= whole.b or s[i] == '}':
      return false
    if s[i] == ',':
      inc i
      continue
    let key = valueSpan(s, i).valueOr:
      return false
    let colon = blankEnd(s, key.b)
    if colon >= whole.b or s[colon] != ':':
      return false
    let value = valueSpan(s, colon + 1).valueOr:
      return false
    if isNamed(s, key, name):
      return true
    i = value.b
  false
