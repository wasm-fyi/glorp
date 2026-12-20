const
  CORPUS_LEN* = 4096

proc splitmix(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc fillProseLogs*(dst: var openArray[uint8], n: uint32) =
  const msg = "INFO  worker=04 status=OK latency_ms=12 cache=HIT region=us-west-2\n"
  var pos = 0'u32
  var seqNo = 0'u32
  while pos < n:
    for i in 0 ..< msg.len:
      if pos >= n:
        break
      var ch = uint8(ord(msg[i]))
      if i == 13:
        ch = uint8(ord('0') + int(seqNo and 7'u32))
      elif i == 37:
        ch = uint8(ord('0') + int((seqNo * 3'u32) mod 10'u32))
      elif i == 38:
        ch = uint8(ord('0') + int((seqNo * 7'u32) mod 10'u32))
      dst[pos] = ch
      inc pos
    inc seqNo

proc fillSkewedTelemetry*(dst: var openArray[uint8], n: uint32) =
  # Zipf-like skewed byte distribution exercising deep tree rebalancing
  var rng = 0x243F_6A88_85A3_08D3'u64
  for i in 0'u32 ..< n:
    let r = splitmix(rng)
    let bucket = r and 0xFF'u64
    var sym: uint8
    if bucket < 96'u64:
      sym = uint8(0x20'u64 + (r shr 8) mod 4'u64)
    elif bucket < 180'u64:
      sym = uint8(0x30'u64 + (r shr 12) mod 10'u64)
    elif bucket < 235'u64:
      sym = uint8(0x61'u64 + (r shr 16) mod 16'u64)
    else:
      sym = uint8((r shr 24) and 0xFF'u64)
    dst[i] = sym

proc fillShiftingPhase*(dst: var openArray[uint8], n: uint32) =
  # Non-stationary phase shift: tests Vitter's single-pass adaptation across regime changes
  var rng = 0xB7E1_5162_8AED_2A6A'u64
  let quarter = n shr 2
  for i in 0'u32 ..< n:
    let r = splitmix(rng)
    if i < quarter:
      dst[i] = uint8(ord('A') + int(r mod 5'u64))
    elif i < quarter * 2'u32:
      dst[i] = uint8(ord('0') + int(r mod 4'u64))
    elif i < quarter * 3'u32:
      dst[i] = uint8(0x80'u64 + (r mod 12'u64))
    else:
      dst[i] = uint8(0x00'u64 + (r mod 256'u64))
