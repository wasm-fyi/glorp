import hmac_sha256, replay_guard

proc glorpHeapReset*() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

const HEX_CHARS = "0123456789abcdef"

proc toHex(d: array[32, byte]): string =
  result = newString(64)
  for i in 0 ..< 32:
    let b = int(d[i])
    result[i * 2] = HEX_CHARS[(b shr 4) and 0xF]
    result[i * 2 + 1] = HEX_CHARS[b and 0xF]

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i in 0 ..< s.len:
    result[i] = byte(ord(s[i]))

proc formatHeader(ts: uint64, dig1: array[32, byte], hasSecond: bool, dig2: array[32, byte]): string =
  result = "t=" & $ts & ",v1=" & toHex(dig1)
  if hasSecond:
    result &= ",v1=" & toHex(dig2)

proc verifyKat(): bool =
  # 1. RFC 4231 Test Case 1: HMAC-SHA256(0x0b*20, "Hi There")
  var key: array[20, byte]
  for i in 0 ..< 20: key[i] = 0x0b'u8
  let msg = toBytes("Hi There")
  let empty: array[0, byte] = []
  let kat = hmacSha256Parts(key, msg, empty, empty)
  if toHex(kat) != "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7":
    return false

  # 2. Webhook verify, replay rejection, tamper rejection, expiry rejection, key rotation
  var g: ReplayGuard
  g.reset()
  let sec1 = toBytes("whsec_primary_edge_key_2026_v1")
  let sec2 = toBytes("whsec_rotated_edge_key_2026_v2")
  let body = toBytes("{\"event\":\"invoice.paid\",\"id\":\"evt_001\"}")
  let ts = 1760000100'u64
  let sigInput = toBytes($ts & ".")
  let d1 = hmacSha256Parts(sec1, sigInput, body, empty)
  let hdr = formatHeader(ts, d1, false, d1)

  if g.verifyWebhook(ts + 5, 300, sec1, sec2, hdr, body) != vsAccepted: return false
  if g.verifyWebhook(ts + 6, 300, sec1, sec2, hdr, body) != vsReplayDetected: return false
  if g.verifyWebhook(ts + 400, 300, sec1, sec2, hdr, body) != vsExpired: return false

  var badBody = body
  badBody[2] = byte(ord('X'))
  if g.verifyWebhook(ts + 10, 300, sec1, sec2, hdr, badBody) != vsBadSignature: return false

  # Rotated key + multi-v1 header check
  let ts2 = ts + 20
  let sigInput2 = toBytes($ts2 & ".")
  let d2 = hmacSha256Parts(sec2, sigInput2, body, empty)
  var dummy: array[32, byte]
  let hdrRot = formatHeader(ts2, dummy, true, d2)
  if g.verifyWebhook(ts2 + 1, 300, sec1, sec2, hdrRot, body) != vsAccepted: return false
  return true

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  if not verifyKat():
    return 0xDEAD0001'u64

  var g: ReplayGuard
  g.reset()

  let primaryKey = toBytes("whsec_live_9f8a7b6c5d4e3f2a1b0c")
  let rotatedKey = toBytes("whsec_prev_1a2b3c4d5e6f7a8b9c0d")
  let empty: array[0, byte] = []

  var rng = 0x9E3779B97F4A7C15'u64
  var nowSec = 1760000000'u64
  var h = 14695981039346656037'u64

  var recentHeaders: array[16, string]
  var recentBodies: array[16, seq[byte]]
  var recentCount = 0

  for step in 0 ..< 360:
    if (step mod 5) == 0:
      nowSec += uint64(3 + (splitmix64(rng) mod 15'u64))

    let mode = splitmix64(rng) mod 10'u64
    var body = newSeq[byte](64 + int(splitmix64(rng) mod 48'u64))
    for k in 0 ..< body.len:
      body[k] = byte(ord('a') + int((splitmix64(rng) + uint64(k)) mod 26'u64))

    var hdr: string
    if mode < 5:
      # Authentic fresh delivery (primary or rotated key)
      let ts = nowSec - (splitmix64(rng) mod 120'u64)
      let prefix = toBytes($ts & ".")
      let keyUsed = if (step and 7) == 0: rotatedKey else: primaryKey
      let dig = hmacSha256Parts(keyUsed, prefix, body, empty)
      var altDig: array[32, byte]
      for k in 0 ..< 32: altDig[k] = byte((k * 13 + step) and 0xFF)
      hdr = formatHeader(ts, dig, (step and 3) == 0, altDig)
      if recentCount < 16:
        recentHeaders[recentCount] = hdr
        recentBodies[recentCount] = body
        inc recentCount
      else:
        let slot = step and 15
        recentHeaders[slot] = hdr
        recentBodies[slot] = body
    elif mode < 7 and recentCount > 0:
      # Replay attack using previously accepted webhook
      let slot = int(splitmix64(rng) mod uint64(recentCount))
      hdr = recentHeaders[slot]
      body = recentBodies[slot]
    elif mode == 7:
      # Expired timestamp
      let ts = nowSec - 450'u64
      let prefix = toBytes($ts & ".")
      let dig = hmacSha256Parts(primaryKey, prefix, body, empty)
      hdr = formatHeader(ts, dig, false, dig)
    elif mode == 8:
      # Tampered payload
      let ts = nowSec - 10'u64
      let prefix = toBytes($ts & ".")
      let dig = hmacSha256Parts(primaryKey, prefix, body, empty)
      hdr = formatHeader(ts, dig, false, dig)
      body[0] = body[0] xor 0xFF'u8
    else:
      # Malformed header
      hdr = "t=invalid,v1=1234"

    let st = g.verifyWebhook(nowSec, 300'i32, primaryKey, rotatedKey, hdr, body)
    h = fnv64(h, uint64(ord(st)))
    h = fnv64(h, g.acceptedCount)
    h = fnv64(h, g.replayCount)
    h = fnv64(h, g.rejectedCount)

  return h
