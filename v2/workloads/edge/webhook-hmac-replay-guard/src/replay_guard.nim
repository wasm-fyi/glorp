import hmac_sha256

{.compile: "ct_simd.c".}
proc ctCompare32Simd*(a: ptr byte, b: ptr byte): int32 {.importc: "ct_compare_32_simd", header: "ct_simd.h".}
proc ctSelectI32*(cond: int32, a: int32, b: int32): int32 {.importc: "ct_select_i32", header: "ct_simd.h".}

type
  VerifyStatus* = enum
    vsAccepted = 0
    vsReplayDetected = 1
    vsBadSignature = 2
    vsExpired = 3
    vsMalformed = 4

const
  NUM_BUCKETS* = 8
  BUCKET_CAP* = 64
  BUCKET_SECS* = 60'u64

type
  NonceBucket* = object
    epoch*: uint64
    active*: bool
    count*: int
    slots*: array[BUCKET_CAP, uint64]
    used*: array[BUCKET_CAP, bool]

  ReplayGuard* = object
    buckets*: array[NUM_BUCKETS, NonceBucket]
    acceptedCount*: uint64
    replayCount*: uint64
    rejectedCount*: uint64

proc reset*(g: var ReplayGuard) =
  for i in 0 ..< NUM_BUCKETS:
    g.buckets[i].epoch = 0
    g.buckets[i].active = false
    g.buckets[i].count = 0
    for j in 0 ..< BUCKET_CAP:
      g.buckets[i].slots[j] = 0
      g.buckets[i].used[j] = false
  g.acceptedCount = 0
  g.replayCount = 0
  g.rejectedCount = 0

proc advanceWindow*(g: var ReplayGuard, nowSec: uint64) =
  let curEpoch = nowSec div BUCKET_SECS
  let minEpoch = if curEpoch >= uint64(NUM_BUCKETS - 1): curEpoch - uint64(NUM_BUCKETS - 1) else: 0'u64
  for i in 0 ..< NUM_BUCKETS:
    if g.buckets[i].active and g.buckets[i].epoch < minEpoch:
      g.buckets[i].active = false
      g.buckets[i].count = 0
      for j in 0 ..< BUCKET_CAP:
        g.buckets[i].used[j] = false
        g.buckets[i].slots[j] = 0

proc checkAndInsertNonce*(g: var ReplayGuard, ts: uint64, nonceKey: uint64): bool =
  let epoch = ts div BUCKET_SECS
  let ringIdx = int(epoch mod uint64(NUM_BUCKETS))
  if not g.buckets[ringIdx].active or g.buckets[ringIdx].epoch != epoch:
    g.buckets[ringIdx].active = true
    g.buckets[ringIdx].epoch = epoch
    g.buckets[ringIdx].count = 0
    for j in 0 ..< BUCKET_CAP:
      g.buckets[ringIdx].used[j] = false
      g.buckets[ringIdx].slots[j] = 0

  var idx = int(nonceKey and uint64(BUCKET_CAP - 1))
  for probe in 0 ..< BUCKET_CAP:
    if not g.buckets[ringIdx].used[idx]:
      g.buckets[ringIdx].used[idx] = true
      g.buckets[ringIdx].slots[idx] = nonceKey
      inc g.buckets[ringIdx].count
      return true
    if g.buckets[ringIdx].slots[idx] == nonceKey:
      return false
    idx = (idx + 1) and (BUCKET_CAP - 1)

  # Bucket full: evict oldest slot deterministically and insert
  let evictIdx = int((nonceKey shr 8) and uint64(BUCKET_CAP - 1))
  g.buckets[ringIdx].slots[evictIdx] = nonceKey
  return true

proc hexNibble(c: char): int32 =
  if c >= '0' and c <= '9': return int32(ord(c) - ord('0'))
  if c >= 'a' and c <= 'f': return int32(ord(c) - ord('a') + 10)
  if c >= 'A' and c <= 'F': return int32(ord(c) - ord('A') + 10)
  return -1

proc parseHex32(s: string, start: int, lenBytes: int, outArr: var array[32, byte]): bool =
  if lenBytes != 64 or start + 64 > s.len:
    return false
  var err: int32 = 0
  for i in 0 ..< 32:
    let hi = hexNibble(s[start + i * 2])
    let lo = hexNibble(s[start + i * 2 + 1])
    err = err or (hi shr 31) or (lo shr 31)
    outArr[i] = byte(((hi and 0xF) shl 4) or (lo and 0xF))
  return err == 0

proc parseSigHeader*(header: string, tsOut: var uint64, tsStr: var string,
                     sigs: var array[4, array[32, byte]], sigCount: var int): bool =
  var hasTs = false
  sigCount = 0
  var i = 0
  let n = header.len
  while i < n:
    var endIdx = i
    while endIdx < n and header[endIdx] != ',':
      inc endIdx
    # Trim leading spaces
    var s = i
    while s < endIdx and header[s] == ' ':
      inc s
    if s + 2 <= endIdx and header[s] == 't' and header[s + 1] == '=':
      let valStart = s + 2
      let valLen = endIdx - valStart
      if valLen > 0:
        var ts: uint64 = 0
        var ok = true
        for k in valStart ..< endIdx:
          let c = header[k]
          if c < '0' or c > '9':
            ok = false
            break
          ts = ts * 10'u64 + uint64(ord(c) - ord('0'))
        if not ok:
          return false
        tsOut = ts
        tsStr = header[valStart ..< endIdx]
        hasTs = true
    elif s + 3 <= endIdx and header[s] == 'v' and header[s + 1] == '1' and header[s + 2] == '=':
      if sigCount < 4:
        var tmp: array[32, byte]
        if parseHex32(header, s + 3, endIdx - (s + 3), tmp):
          sigs[sigCount] = tmp
          inc sigCount
    i = endIdx + 1
  return hasTs and sigCount > 0

proc verifyWebhook*(g: var ReplayGuard, nowSec: uint64, toleranceSec: int32,
                    primarySecret: openArray[byte], rotatedSecret: openArray[byte],
                    header: string, body: openArray[byte]): VerifyStatus =
  g.advanceWindow(nowSec)

  var ts: uint64 = 0
  var tsStr = ""
  var sigs: array[4, array[32, byte]]
  var sigCount = 0
  if not parseSigHeader(header, ts, tsStr, sigs, sigCount):
    inc g.rejectedCount
    return vsMalformed

  # Sign-extended signed delta tolerance check
  let delta: int64 = int64(nowSec) - int64(ts)
  let tol: int64 = int64(toleranceSec)
  if delta > tol or delta < -tol:
    inc g.rejectedCount
    return vsExpired

  var tsBytes = newSeq[byte](tsStr.len)
  for i in 0 ..< tsStr.len:
    tsBytes[i] = byte(ord(tsStr[i]))
  var dotByte: array[1, byte] = [byte(ord('.'))]

  let expPrimary = hmacSha256Parts(primarySecret, tsBytes, dotByte, body)
  let expRotated = hmacSha256Parts(rotatedSecret, tsBytes, dotByte, body)

  # Constant-time check across all provided v1 signatures against both primary & rotated keys
  var matched: int32 = 0
  var matchedIdx: int32 = 0
  for i in 0 ..< sigCount:
    let m1 = ctCompare32Simd(unsafeAddr sigs[i][0], unsafeAddr expPrimary[0])
    let m2 = ctCompare32Simd(unsafeAddr sigs[i][0], unsafeAddr expRotated[0])
    let hit = m1 or m2
    matchedIdx = ctSelectI32(hit and (1 xor matched), int32(i), matchedIdx)
    matched = matched or hit

  if matched == 0:
    inc g.rejectedCount
    return vsBadSignature

  # Extract 64-bit nonce key from matched digest for replay tracking
  var nonceKey: uint64 = 0
  for b in 0 ..< 8:
    nonceKey = nonceKey or (uint64(sigs[matchedIdx][b]) shl (b * 8))

  if not g.checkAndInsertNonce(ts, nonceKey):
    inc g.replayCount
    return vsReplayDetected

  inc g.acceptedCount
  return vsAccepted
