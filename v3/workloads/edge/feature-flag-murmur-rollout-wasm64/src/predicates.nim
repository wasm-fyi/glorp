{.push checks: off.}
## Condition predicate tree and user-attribute matching (no heap allocations).

const
  MAX_STR_LEN*   = 32
  MAX_ATTRS*     = 10
  MAX_LIST_ITEM* = 6
  MAX_NODES*     = 192

type
  SmallStr* = object
    len*: uint8
    data*: array[MAX_STR_LEN, uint8]

  AttrKey* = enum
    akUserId = 0
    akCountry = 1
    akPlan = 2
    akAppVersion = 3
    akEmail = 4
    akOrg = 5
    akPlatform = 6
    akBetaOptIn = 7
    akLatencyMs = 8
    akAccountAgeDays = 9

  EvalContext* = object
    attrs*: array[MAX_ATTRS, SmallStr]
    nums*: array[MAX_ATTRS, int64]
    hasAttr*: array[MAX_ATTRS, bool]

  PredKind* = enum
    pkTrue = 0
    pkFalse
    pkAnd
    pkOr
    pkNot
    pkEq
    pkNeq
    pkIn
    pkPrefix
    pkSuffix
    pkContains
    pkSemverGte
    pkSemverLt
    pkNumGte
    pkNumLt

  PredNode* = object
    kind*: PredKind
    attr*: AttrKey
    left*: int16
    right*: int16
    val*: SmallStr
    listCount*: uint8
    listVals*: array[MAX_LIST_ITEM, SmallStr]
    numVal*: int64

  PredPool* = object
    nodes*: array[MAX_NODES, PredNode]
    count*: int

proc makeStr*(s: cstring): SmallStr =
  var i = 0
  while i < MAX_STR_LEN and s[i] != '\0':
    result.data[i] = uint8(s[i])
    inc i
  result.len = uint8(i)

proc makeStrDyn*(buf: openArray[uint8], n: int): SmallStr =
  let c = min(n, MAX_STR_LEN)
  result.len = uint8(c)
  for i in 0 ..< c:
    result.data[i] = buf[i]

proc strEq*(a, b: SmallStr): bool =
  if a.len != b.len:
    return false
  for i in 0 ..< int(a.len):
    if a.data[i] != b.data[i]:
      return false
  return true

proc strStartsWith*(hay, needle: SmallStr): bool =
  if needle.len > hay.len:
    return false
  for i in 0 ..< int(needle.len):
    if hay.data[i] != needle.data[i]:
      return false
  return true

proc strEndsWith*(hay, needle: SmallStr): bool =
  if needle.len > hay.len:
    return false
  let off = int(hay.len) - int(needle.len)
  for i in 0 ..< int(needle.len):
    if hay.data[off + i] != needle.data[i]:
      return false
  return true

proc strContains*(hay, needle: SmallStr): bool =
  if needle.len == 0:
    return true
  if needle.len > hay.len:
    return false
  let limit = int(hay.len) - int(needle.len)
  for start in 0 .. limit:
    var matched = true
    for j in 0 ..< int(needle.len):
      if hay.data[start + j] != needle.data[j]:
        matched = false
        break
    if matched:
      return true
  return false

type Semver = object
  major: int32
  minor: int32
  patch: int32

proc parseSemver(s: SmallStr): Semver =
  var parts: array[3, int32]
  var idx = 0
  var cur: int32 = 0
  for i in 0 ..< int(s.len):
    let ch = s.data[i]
    if ch >= uint8('0') and ch <= uint8('9'):
      cur = cur * 10 + int32(ch - uint8('0'))
    elif ch == uint8('.'):
      if idx < 3:
        parts[idx] = cur
        inc idx
      cur = 0
    else:
      break
  if idx < 3:
    parts[idx] = cur
  result.major = parts[0]
  result.minor = parts[1]
  result.patch = parts[2]

proc cmpSemver*(a, b: SmallStr): int =
  let sa = parseSemver(a)
  let sb = parseSemver(b)
  if sa.major != sb.major:
    return if sa.major < sb.major: -1 else: 1
  if sa.minor != sb.minor:
    return if sa.minor < sb.minor: -1 else: 1
  if sa.patch != sb.patch:
    return if sa.patch < sb.patch: -1 else: 1
  return 0

proc addNode*(pool: var PredPool, node: PredNode): int16 =
  if pool.count >= MAX_NODES:
    return -1
  let idx = int16(pool.count)
  pool.nodes[pool.count] = node
  inc pool.count
  result = idx

proc makeAnd*(pool: var PredPool, l, r: int16): int16 =
  var n: PredNode
  n.kind = pkAnd
  n.left = l
  n.right = r
  addNode(pool, n)

proc makeOr*(pool: var PredPool, l, r: int16): int16 =
  var n: PredNode
  n.kind = pkOr
  n.left = l
  n.right = r
  addNode(pool, n)

proc makeNot*(pool: var PredPool, child: int16): int16 =
  var n: PredNode
  n.kind = pkNot
  n.left = child
  addNode(pool, n)

proc makeCmp*(pool: var PredPool, kind: PredKind, attr: AttrKey, val: SmallStr): int16 =
  var n: PredNode
  n.kind = kind
  n.attr = attr
  n.val = val
  addNode(pool, n)

proc makeNumCmp*(pool: var PredPool, kind: PredKind, attr: AttrKey, v: int64): int16 =
  var n: PredNode
  n.kind = kind
  n.attr = attr
  n.numVal = v
  addNode(pool, n)

proc makeIn*(pool: var PredPool, attr: AttrKey, items: openArray[SmallStr]): int16 =
  var n: PredNode
  n.kind = pkIn
  n.attr = attr
  n.listCount = uint8(min(items.len, MAX_LIST_ITEM))
  for i in 0 ..< int(n.listCount):
    n.listVals[i] = items[i]
  addNode(pool, n)

proc evalPred*(pool: PredPool, nodeIdx: int16, ctx: EvalContext): bool =
  if nodeIdx < 0 or int(nodeIdx) >= pool.count:
    return false
  let n = pool.nodes[int(nodeIdx)]
  case n.kind
  of pkTrue:
    return true
  of pkFalse:
    return false
  of pkAnd:
    return evalPred(pool, n.left, ctx) and evalPred(pool, n.right, ctx)
  of pkOr:
    return evalPred(pool, n.left, ctx) or evalPred(pool, n.right, ctx)
  of pkNot:
    return not evalPred(pool, n.left, ctx)
  of pkEq:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return strEq(ctx.attrs[ord(n.attr)], n.val)
  of pkNeq:
    if not ctx.hasAttr[ord(n.attr)]: return true
    return not strEq(ctx.attrs[ord(n.attr)], n.val)
  of pkIn:
    if not ctx.hasAttr[ord(n.attr)]: return false
    let cur = ctx.attrs[ord(n.attr)]
    for i in 0 ..< int(n.listCount):
      if strEq(cur, n.listVals[i]):
        return true
    return false
  of pkPrefix:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return strStartsWith(ctx.attrs[ord(n.attr)], n.val)
  of pkSuffix:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return strEndsWith(ctx.attrs[ord(n.attr)], n.val)
  of pkContains:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return strContains(ctx.attrs[ord(n.attr)], n.val)
  of pkSemverGte:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return cmpSemver(ctx.attrs[ord(n.attr)], n.val) >= 0
  of pkSemverLt:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return cmpSemver(ctx.attrs[ord(n.attr)], n.val) < 0
  of pkNumGte:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return ctx.nums[ord(n.attr)] >= n.numVal
  of pkNumLt:
    if not ctx.hasAttr[ord(n.attr)]: return false
    return ctx.nums[ord(n.attr)] < n.numVal
