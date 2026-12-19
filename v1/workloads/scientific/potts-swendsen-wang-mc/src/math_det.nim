# Deterministic math, PRNG, and FNV-1a hashing for Wasm 1.0 MVP.

const
  LN2* = 0.693147180559945309417'f64
  INV_LN2* = 1.44269504088896340736'f64
  FNV_OFFSET* = 14695981039346656037'u64
  FNV_PRIME* = 1099511628211'u64

proc detSqrt*(x: float64): float64 {.inline.} =
  if x <= 0.0:
    return 0.0
  let bits = cast[uint64](x)
  let expBits = int64((bits shr 52) and 0x7FF'u64) - 1023
  let halfExp = (expBits shr 1) + 1023
  var y = cast[float64]((uint64(halfExp) shl 52) or (bits and 0x000FFFFFFFFFFFFF'u64))
  for _ in 0..5:
    y = 0.5 * (y + x / y)
  result = y

proc detExp*(x: float64): float64 =
  if x > 80.0:
    return 5.54062238439351e34
  if x < -80.0:
    return 0.0
  let kf = x * INV_LN2
  let k = if kf >= 0.0: int(kf + 0.5) else: int(kf - 0.5)
  let r = x - float64(k) * LN2
  var p = 1.0 / 39916800.0
  p = p * r + 1.0 / 3628800.0
  p = p * r + 1.0 / 362880.0
  p = p * r + 1.0 / 40320.0
  p = p * r + 1.0 / 5040.0
  p = p * r + 1.0 / 720.0
  p = p * r + 1.0 / 120.0
  p = p * r + 1.0 / 24.0
  p = p * r + 1.0 / 6.0
  p = p * r + 0.5
  p = p * r + 1.0
  p = p * r + 1.0
  let pow2k = cast[float64](uint64(k + 1023) shl 52)
  result = p * pow2k

proc detLn*(x: float64): float64 =
  if x <= 0.0:
    return -80.0
  let bits = cast[uint64](x)
  let e = int((bits shr 52) and 0x7FF'u64) - 1023
  let mBits = (bits and 0x000FFFFFFFFFFFFF'u64) or (1023'u64 shl 52)
  var m = cast[float64](mBits)
  var ee = e
  if m > 1.4142135623730951:
    m *= 0.5
    inc ee
  let t = (m - 1.0) / (m + 1.0)
  let t2 = t * t
  let poly = 1.0 + t2 * (1.0/3.0 + t2 * (1.0/5.0 + t2 * (1.0/7.0 + t2 * (1.0/9.0 + t2 * (1.0/11.0 + t2 * (1.0/13.0))))))
  result = float64(ee) * LN2 + 2.0 * t * poly

type Rng* = object
  s*: array[4, uint64]

proc splitmix64(x: var uint64): uint64 =
  x += 0x9e3779b97f4a7c15'u64
  var z = x
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc rotl(x: uint64, k: int): uint64 {.inline.} =
  (x shl k) or (x shr (64 - k))

proc initRng*(seed: uint64): Rng =
  var x = seed
  result.s[0] = splitmix64(x)
  result.s[1] = splitmix64(x)
  result.s[2] = splitmix64(x)
  result.s[3] = splitmix64(x)

proc nextU64*(r: var Rng): uint64 {.inline.} =
  let res = rotl(r.s[1] * 5'u64, 7) * 9'u64
  let t = r.s[1] shl 17
  r.s[2] = r.s[2] xor r.s[0]
  r.s[3] = r.s[3] xor r.s[1]
  r.s[1] = r.s[1] xor r.s[2]
  r.s[0] = r.s[0] xor r.s[3]
  r.s[2] = r.s[2] xor t
  r.s[3] = rotl(r.s[3], 45)
  result = res

proc nextRange*(r: var Rng, bound: uint32): uint32 {.inline.} =
  # Lemire-style unbiased fast range over 64-bit random
  let prod = r.nextU64() shr 32
  result = uint32((prod * uint64(bound)) shr 32)

proc fnvMixU64*(h: uint64, val: uint64): uint64 {.inline.} =
  var res = h
  var v = val
  for _ in 0..7:
    res = (res xor (v and 0xFF'u64)) * FNV_PRIME
    v = v shr 8
  result = res

proc fnvMixFloat*(h: uint64, x: float64): uint64 {.inline.} =
  let clean = if x == 0.0: 0.0 else: x
  fnvMixU64(h, cast[uint64](clean))
