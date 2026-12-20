{.push checks: off.}

import varint

const
  SeqLen = 1024
  MaxBuf = 12288

var
  gInput: array[SeqLen, int64]
  gDecoded: array[SeqLen, int64]
  gStream: array[MaxBuf, uint8]

proc mix64(hIn: uint64, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h = h * 0x100000001b3'u64
  h = h xor (h shr 33)
  h = h * 0xff51afd7ed558ccd'u64
  h = h xor (h shr 33)
  result = h

proc nextRng(s: var uint32): uint32 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  s = x
  result = x

proc benchmark*(): uint64 {.exportc.} =
  var digest = 0xcbf29ce484222325'u64

  # 1. Exact 32-bit and 64-bit ZigZag + ULEB128 / SLEB128 boundary vectors
  let edge32: array[10, int32] = [
    0'i32, -1'i32, 1'i32, -2'i32, 2'i32,
    63'i32, -64'i32, 8191'i32, low(int32), high(int32)
  ]
  for i in 0 ..< edge32.len:
    let zz = zigzagEncode32(edge32[i])
    let back = zigzagDecode32(zz)
    if back != edge32[i]:
      return 0xDEAD000100000000'u64 or uint64(i)
    digest = mix64(digest, uint64(zz))

  let edge64: array[14, int64] = [
    0'i64, -1'i64, 1'i64, -2'i64, 63'i64, -64'i64, 64'i64, -65'i64,
    8192'i64, -8193'i64, 1_000_000_000'i64, -1_000_000_000'i64,
    low(int64), high(int64)
  ]

  var sPos = 0
  for i in 0 ..< edge64.len:
    sPos = encodeSLEB128_64(edge64[i], gStream, sPos)
    if sPos < 0:
      return 0xDEAD000200000000'u64
  digest = mix64(digest, uint64(sPos))

  var dPos = 0
  for i in 0 ..< edge64.len:
    var v = 0'i64
    if not decodeSLEB128_64(gStream, sPos, dPos, v) or v != edge64[i]:
      return 0xDEAD000300000000'u64 or uint64(i)
    digest = mix64(digest, cast[uint64](v))
  if dPos != sPos:
    return 0xDEAD000400000000'u64

  # 2. Unsigned 64-bit max ULEB128 check (10 bytes)
  var uPos = encodeULEB128_64(high(uint64), gStream, 0)
  if uPos != 10:
    return 0xDEAD000500000000'u64 or uint64(uPos)
  var uReadPos = 0
  var uMax = 0'u64
  if not decodeULEB128_64(gStream, uPos, uReadPos, uMax) or uMax != high(uint64):
    return 0xDEAD000600000000'u64
  digest = mix64(digest, uMax)

  # 3. Direct ZigZag-LEB128 over mixed signed integers
  var rng = 0x31415926'u32
  for i in 0 ..< SeqLen:
    let r = nextRng(rng)
    let mag =
      if (r and 7'u32) == 0'u32: int64(r and 0xFFFFFF'u32)
      elif (r and 3'u32) == 0'u32: int64(r and 0xFFFF'u32)
      else: int64(r and 0x3F'u32)
    gInput[i] = if ((r shr 31) and 1'u32) != 0'u32: -mag else: mag

  var wPos = 0
  for i in 0 ..< SeqLen:
    wPos = encodeULEB128_64(zigzagEncode64(gInput[i]), gStream, wPos)
    if wPos < 0:
      return 0xDEAD000700000000'u64
  if wPos >= SeqLen * 8:
    return 0xDEAD000800000000'u64 or uint64(wPos)
  digest = mix64(digest, uint64(wPos))
  for i in 0 ..< wPos:
    digest = mix64(digest, uint64(gStream[i]))

  var rPos = 0
  for i in 0 ..< SeqLen:
    var zz = 0'u64
    if not decodeULEB128_64(gStream, wPos, rPos, zz):
      return 0xDEAD000900000000'u64 or uint64(i)
    let val = zigzagDecode64(zz)
    if val != gInput[i]:
      return 0xDEAD000A00000000'u64 or uint64(i)
    digest = mix64(digest, cast[uint64](val))

  # 4. Delta + ZigZag + LEB128 columnar timestamp series
  var ts = 1_700_000_000_000'i64
  for i in 0 ..< SeqLen:
    let r = nextRng(rng)
    let jitter = int64(r and 127'u32) - 48'i64
    ts += 1000'i64 + jitter
    gInput[i] = ts

  let encLen = encodeDeltaZigZag(gInput, SeqLen, gStream)
  if encLen <= 0 or encLen >= SeqLen * 4:
    return 0xDEAD000B00000000'u64 or uint64(encLen)
  digest = mix64(digest, uint64(encLen))
  for i in 0 ..< encLen:
    digest = mix64(digest, uint64(gStream[i]))

  if not decodeDeltaZigZag(gStream, encLen, gDecoded, SeqLen):
    return 0xDEAD000C00000000'u64
  for i in 0 ..< SeqLen:
    if gDecoded[i] != gInput[i]:
      return 0xDEAD000D00000000'u64 or uint64(i)
    digest = mix64(digest, cast[uint64](gDecoded[i]))

  result = digest

{.pop.}
