import fsst_table
import fsst_codec

proc glorp_heap_reset() {.importc.}
proc fsst_simd_memeq(a, b: ptr uint8, len: uint32): int32 {.importc.}
proc fsst_simd_fnv64(h: uint64, data: ptr uint8, len: uint32): uint64 {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc xorshift64(s: var uint64): uint64 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  s = x
  x

proc pushAscii(dst: var seq[uint8], s: string) =
  for ch in s:
    dst.add(uint8(ord(ch)))

proc pushDec(dst: var seq[uint8], v: uint64) =
  if v == 0'u64:
    dst.add(uint8(ord('0')))
    return
  var tmp: array[24, uint8]
  var n = 0
  var x = v
  while x > 0'u64:
    tmp[n] = uint8(ord('0') + int(x mod 10'u64))
    x = x div 10'u64
    inc n
  for i in countdown(n - 1, 0):
    dst.add(tmp[i])

proc buildStringCorpus(n: int): seq[seq[uint8]] =
  result = newSeq[seq[uint8]](n)
  var rng = 0x9E3779B97F4A7C15'u64
  let regions = ["us-east-1", "us-west-2", "eu-central-1", "ap-northeast-1"]
  let services = ["auth-gateway", "checkout-api", "ledger-worker", "search-index"]
  let statuses = ["shipped", "pending", "settled", "refunded"]
  let tables = ["ledger_entries", "order_items", "customer_sessions", "audit_events"]

  for i in 0 ..< n:
    rng = xorshift64(rng)
    var s = newSeqOfCap[uint8](128)
    let kind = i and 3
    if kind == 0:
      pushAscii(s, "https://api.acme-db.internal/v2/tenants/")
      pushDec(s, 1000'u64 + (rng and 0x3FF'u64))
      pushAscii(s, "/orders?status=")
      pushAscii(s, statuses[int((rng shr 10) and 3'u64)])
      pushAscii(s, "&region=")
      pushAscii(s, regions[int((rng shr 12) and 3'u64)])
      pushAscii(s, "&limit=100")
    elif kind == 1:
      pushAscii(s, "{\"ts\":17660")
      pushDec(s, 10000'u64 + (rng and 0x7FFF'u64))
      pushAscii(s, ",\"svc\":\"")
      pushAscii(s, services[int((rng shr 8) and 3'u64)])
      pushAscii(s, "\",\"region\":\"")
      pushAscii(s, regions[int((rng shr 10) and 3'u64)])
      pushAscii(s, "\",\"ok\":true,\"lat_us\":")
      pushDec(s, 120'u64 + (rng and 0xFFF'u64))
      pushAscii(s, "}")
    elif kind == 2:
      pushAscii(s, "s3://lakehouse-prod/year=2026/month=12/region=")
      pushAscii(s, regions[int((rng shr 4) and 3'u64)])
      pushAscii(s, "/part-00")
      pushDec(s, 100'u64 + (rng and 0xFF'u64))
      pushAscii(s, ".parquet")
    else:
      pushAscii(s, "SELECT tenant_id, SUM(amount_cents) FROM ")
      pushAscii(s, tables[int((rng shr 6) and 3'u64)])
      pushAscii(s, " WHERE region = '")
      pushAscii(s, regions[int((rng shr 8) and 3'u64)])
      pushAscii(s, "' AND status = '")
      pushAscii(s, statuses[int((rng shr 10) and 3'u64)])
      pushAscii(s, "' AND acct_id = ")
      pushDec(s, 50000'u64 + (rng and 0xFFFF'u64))
    result[i] = s

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let corpus = buildStringCorpus(1024)
  var trainSet: seq[seq[uint8]] = @[]
  for i in countup(0, corpus.len - 1, 5):
    trainSet.add(corpus[i])

  let tbl = trainFsstTable(trainSet)
  let col = compressColumn(tbl, corpus)

  var rawTotal = 0'u64
  for s in corpus:
    rawTotal += uint64(s.len)
  let compTotal = uint64(col.payload.len)

  # Ensure meaningful FSST compression (> 1.4x)
  if compTotal * 14'u64 > rawTotal * 10'u64:
    return 0xDEAD0001'u64

  var h = 14695981039346656037'u64
  h = fnv64(h, rawTotal)
  h = fnv64(h, compTotal)
  h = fnv64(h, uint64(tbl.nSymbols))
  for i in 0 ..< tbl.nSymbols:
    h = fnv64(h, tbl.symbols[i].word)
    h = fnv64(h, uint64(tbl.symbols[i].len))

  var decBuf = newSeq[uint8](256)

  # 1. Sequential decompression + SIMD128 equality verification across all 1024 strings
  for i in 0 ..< corpus.len:
    let dlen = decompressOne(tbl, col, i, decBuf)
    if dlen != corpus[i].len:
      return 0xDEAD1000'u64 or uint64(i)
    let eq = fsst_simd_memeq(addr decBuf[0], unsafeAddr corpus[i][0], uint32(dlen))
    if eq == 0:
      return 0xDEAD2000'u64 or uint64(i)
    h = fsst_simd_fnv64(h, addr decBuf[0], uint32(dlen))

  # 2. Random-access single-string decompression benchmark (512 pseudo-random lookups)
  var rng = 0xCAFEBABE12345678'u64
  for q in 0 ..< 512:
    rng = xorshift64(rng)
    let idx = int(rng and 1023'u64)
    let dlen = decompressOne(tbl, col, idx, decBuf)
    if dlen != corpus[idx].len:
      return 0xDEAD3000'u64 or uint64(q)
    if fsst_simd_memeq(addr decBuf[0], unsafeAddr corpus[idx][0], uint32(dlen)) == 0:
      return 0xDEAD4000'u64 or uint64(q)
    h = fnv64(h, uint64(dlen))

  h
