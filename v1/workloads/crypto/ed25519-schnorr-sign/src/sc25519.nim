{.push checks: off.}

# Scalar arithmetic modulo L = 2^252 + 27742317777372353535851937790883648493 (ref10).

const
  LOrderBytes: array[32, uint8] = [
    0xed'u8, 0xd3'u8, 0xf5'u8, 0x5c'u8, 0x1a'u8, 0x63'u8, 0x12'u8, 0x58'u8,
    0xd6'u8, 0x9c'u8, 0xf7'u8, 0xa2'u8, 0xde'u8, 0xf9'u8, 0xde'u8, 0x14'u8,
    0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
    0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x10'u8
  ]

proc scIsCanonical*(s: openArray[uint8]): bool =
  ## Check 0 <= s < L (little-endian 256-bit comparison).
  if (s[31] and 0xe0'u8) != 0'u8:
    return false
  for i in countdown(31, 0):
    if s[i] < LOrderBytes[i]:
      return true
    if s[i] > LOrderBytes[i]:
      return false
  false # equal to L is not canonical

proc load3(p: openArray[uint8], off: int): int64 {.inline.} =
  int64(p[off]) or (int64(p[off + 1]) shl 8) or (int64(p[off + 2]) shl 16)

proc load4(p: openArray[uint8], off: int): int64 {.inline.} =
  int64(p[off]) or (int64(p[off + 1]) shl 8) or
  (int64(p[off + 2]) shl 16) or (int64(p[off + 3]) shl 24)

proc scReduce*(s: var array[64, uint8]) =
  ## Reduce 64-byte little-endian integer modulo L, writing canonical 32-byte result to s[0..31].
  var s0 = 2097151'i64 and load3(s, 0)
  var s1 = 2097151'i64 and (load4(s, 2) shr 5)
  var s2 = 2097151'i64 and (load3(s, 5) shr 2)
  var s3 = 2097151'i64 and (load4(s, 7) shr 7)
  var s4 = 2097151'i64 and (load4(s, 10) shr 4)
  var s5 = 2097151'i64 and (load3(s, 13) shr 1)
  var s6 = 2097151'i64 and (load4(s, 15) shr 6)
  var s7 = 2097151'i64 and (load3(s, 18) shr 3)
  var s8 = 2097151'i64 and load3(s, 21)
  var s9 = 2097151'i64 and (load4(s, 23) shr 5)
  var s10 = 2097151'i64 and (load3(s, 26) shr 2)
  var s11 = 2097151'i64 and (load4(s, 28) shr 7)
  var s12 = 2097151'i64 and (load4(s, 31) shr 4)
  var s13 = 2097151'i64 and (load3(s, 34) shr 1)
  var s14 = 2097151'i64 and (load4(s, 36) shr 6)
  var s15 = 2097151'i64 and (load3(s, 39) shr 3)
  var s16 = 2097151'i64 and load3(s, 42)
  var s17 = 2097151'i64 and (load4(s, 44) shr 5)
  var s18 = 2097151'i64 and (load3(s, 47) shr 2)
  var s19 = 2097151'i64 and (load4(s, 49) shr 7)
  var s20 = 2097151'i64 and (load4(s, 52) shr 4)
  var s21 = 2097151'i64 and (load3(s, 55) shr 1)
  var s22 = 2097151'i64 and (load4(s, 57) shr 6)
  var s23 = load4(s, 60) shr 3

  var c: int64
  s11 += s23 * 666643; s12 += s23 * 470296; s13 += s23 * 654183; s14 -= s23 * 997805; s15 += s23 * 136657; s16 -= s23 * 683901; s23 = 0
  s10 += s22 * 666643; s11 += s22 * 470296; s12 += s22 * 654183; s13 -= s22 * 997805; s14 += s22 * 136657; s15 -= s22 * 683901; s22 = 0
  s9  += s21 * 666643; s10 += s21 * 470296; s11 += s21 * 654183; s12 -= s21 * 997805; s13 += s21 * 136657; s14 -= s21 * 683901; s21 = 0
  s8  += s20 * 666643; s9  += s20 * 470296; s10 += s20 * 654183; s11 -= s20 * 997805; s12 += s20 * 136657; s13 -= s20 * 683901; s20 = 0
  s7  += s19 * 666643; s8  += s19 * 470296; s9  += s19 * 654183; s10 -= s19 * 997805; s11 += s19 * 136657; s12 -= s19 * 683901; s19 = 0
  s6  += s18 * 666643; s7  += s18 * 470296; s8  += s18 * 654183; s9  -= s18 * 997805; s10 += s18 * 136657; s11 -= s18 * 683901; s18 = 0

  c = (s6 + (1'i64 shl 20)) shr 21; s7 += c; s6 -= c shl 21
  c = (s7 + (1'i64 shl 20)) shr 21; s8 += c; s7 -= c shl 21
  c = (s8 + (1'i64 shl 20)) shr 21; s9 += c; s8 -= c shl 21
  c = (s9 + (1'i64 shl 20)) shr 21; s10 += c; s9 -= c shl 21
  c = (s10 + (1'i64 shl 20)) shr 21; s11 += c; s10 -= c shl 21
  c = (s11 + (1'i64 shl 20)) shr 21; s12 += c; s11 -= c shl 21
  c = (s12 + (1'i64 shl 20)) shr 21; s13 += c; s12 -= c shl 21
  c = (s13 + (1'i64 shl 20)) shr 21; s14 += c; s13 -= c shl 21
  c = (s14 + (1'i64 shl 20)) shr 21; s15 += c; s14 -= c shl 21
  c = (s15 + (1'i64 shl 20)) shr 21; s16 += c; s15 -= c shl 21
  c = (s16 + (1'i64 shl 20)) shr 21; s17 += c; s16 -= c shl 21

  s5 += s17 * 666643; s6 += s17 * 470296; s7 += s17 * 654183; s8 -= s17 * 997805; s9 += s17 * 136657; s10 -= s17 * 683901; s17 = 0
  s4 += s16 * 666643; s5 += s16 * 470296; s6 += s16 * 654183; s7 -= s16 * 997805; s8 += s16 * 136657; s9 -= s16 * 683901; s16 = 0
  s3 += s15 * 666643; s4 += s15 * 470296; s5 += s15 * 654183; s6 -= s15 * 997805; s7 += s15 * 136657; s8 -= s15 * 683901; s15 = 0
  s2 += s14 * 666643; s3 += s14 * 470296; s4 += s14 * 654183; s5 -= s14 * 997805; s6 += s14 * 136657; s7 -= s14 * 683901; s14 = 0
  s1 += s13 * 666643; s2 += s13 * 470296; s3 += s13 * 654183; s4 -= s13 * 997805; s5 += s13 * 136657; s6 -= s13 * 683901; s13 = 0
  s0 += s12 * 666643; s1 += s12 * 470296; s2 += s12 * 654183; s3 -= s12 * 997805; s4 += s12 * 136657; s5 -= s12 * 683901; s12 = 0

  c = (s0 + (1'i64 shl 20)) shr 21; s1 += c; s0 -= c shl 21
  c = (s1 + (1'i64 shl 20)) shr 21; s2 += c; s1 -= c shl 21
  c = (s2 + (1'i64 shl 20)) shr 21; s3 += c; s2 -= c shl 21
  c = (s3 + (1'i64 shl 20)) shr 21; s4 += c; s3 -= c shl 21
  c = (s4 + (1'i64 shl 20)) shr 21; s5 += c; s4 -= c shl 21
  c = (s5 + (1'i64 shl 20)) shr 21; s6 += c; s5 -= c shl 21
  c = (s6 + (1'i64 shl 20)) shr 21; s7 += c; s6 -= c shl 21
  c = (s7 + (1'i64 shl 20)) shr 21; s8 += c; s7 -= c shl 21
  c = (s8 + (1'i64 shl 20)) shr 21; s9 += c; s8 -= c shl 21
  c = (s9 + (1'i64 shl 20)) shr 21; s10 += c; s9 -= c shl 21
  c = (s10 + (1'i64 shl 20)) shr 21; s11 += c; s10 -= c shl 21
  c = (s11 + (1'i64 shl 20)) shr 21; s12 += c; s11 -= c shl 21

  s0 += s12 * 666643; s1 += s12 * 470296; s2 += s12 * 654183; s3 -= s12 * 997805; s4 += s12 * 136657; s5 -= s12 * 683901; s12 = 0

  c = s0 shr 21; s1 += c; s0 -= c shl 21
  c = s1 shr 21; s2 += c; s1 -= c shl 21
  c = s2 shr 21; s3 += c; s2 -= c shl 21
  c = s3 shr 21; s4 += c; s3 -= c shl 21
  c = s4 shr 21; s5 += c; s4 -= c shl 21
  c = s5 shr 21; s6 += c; s5 -= c shl 21
  c = s6 shr 21; s7 += c; s6 -= c shl 21
  c = s7 shr 21; s8 += c; s7 -= c shl 21
  c = s8 shr 21; s9 += c; s8 -= c shl 21
  c = s9 shr 21; s10 += c; s9 -= c shl 21
  c = s10 shr 21; s11 += c; s10 -= c shl 21
  c = s11 shr 21; s12 += c; s11 -= c shl 21

  s0 += s12 * 666643; s1 += s12 * 470296; s2 += s12 * 654183; s3 -= s12 * 997805; s4 += s12 * 136657; s5 -= s12 * 683901; s12 = 0
  # Make sure all limbs are non-negative and < 2^21
  c = s0 shr 21; s1 += c; s0 -= c shl 21
  c = s1 shr 21; s2 += c; s1 -= c shl 21
  c = s2 shr 21; s3 += c; s2 -= c shl 21
  c = s3 shr 21; s4 += c; s3 -= c shl 21
  c = s4 shr 21; s5 += c; s4 -= c shl 21
  c = s5 shr 21; s6 += c; s5 -= c shl 21
  c = s6 shr 21; s7 += c; s6 -= c shl 21
  c = s7 shr 21; s8 += c; s7 -= c shl 21
  c = s8 shr 21; s9 += c; s8 -= c shl 21
  c = s9 shr 21; s10 += c; s9 -= c shl 21
  c = s10 shr 21; s11 += c; s10 -= c shl 21

  s[0]  = uint8(s0 and 0xff); s[1]  = uint8((s0 shr 8) and 0xff); s[2]  = uint8(((s0 shr 16) or (s1 shl 5)) and 0xff)
  s[3]  = uint8((s1 shr 3) and 0xff); s[4]  = uint8((s1 shr 11) and 0xff); s[5]  = uint8(((s1 shr 19) or (s2 shl 2)) and 0xff)
  s[6]  = uint8((s2 shr 6) and 0xff); s[7]  = uint8(((s2 shr 14) or (s3 shl 7)) and 0xff)
  s[8]  = uint8((s3 shr 1) and 0xff); s[9]  = uint8((s3 shr 9) and 0xff); s[10] = uint8(((s3 shr 17) or (s4 shl 4)) and 0xff)
  s[11] = uint8((s4 shr 4) and 0xff); s[12] = uint8((s4 shr 12) and 0xff); s[13] = uint8(((s4 shr 20) or (s5 shl 1)) and 0xff)
  s[14] = uint8((s5 shr 7) and 0xff); s[15] = uint8(((s5 shr 15) or (s6 shl 6)) and 0xff)
  s[16] = uint8((s6 shr 2) and 0xff); s[17] = uint8((s6 shr 10) and 0xff); s[18] = uint8(((s6 shr 18) or (s7 shl 3)) and 0xff)
  s[19] = uint8((s7 shr 5) and 0xff); s[20] = uint8((s7 shr 13) and 0xff)
  s[21] = uint8(s8 and 0xff); s[22] = uint8((s8 shr 8) and 0xff); s[23] = uint8(((s8 shr 16) or (s9 shl 5)) and 0xff)
  s[24] = uint8((s9 shr 3) and 0xff); s[25] = uint8((s9 shr 11) and 0xff); s[26] = uint8(((s9 shr 19) or (s10 shl 2)) and 0xff)
  s[27] = uint8((s10 shr 6) and 0xff); s[28] = uint8(((s10 shr 14) or (s11 shl 7)) and 0xff)
  s[29] = uint8((s11 shr 1) and 0xff); s[30] = uint8((s11 shr 9) and 0xff); s[31] = uint8((s11 shr 17) and 0xff)

proc scMulAdd*(s: var array[32, uint8], a, b, c: openArray[uint8]) =
  ## Compute s = (a * b + c) mod L where a, b, c are 32-byte little-endian scalars.
  let a0 = 2097151'i64 and load3(a, 0)
  let a1 = 2097151'i64 and (load4(a, 2) shr 5)
  let a2 = 2097151'i64 and (load3(a, 5) shr 2)
  let a3 = 2097151'i64 and (load4(a, 7) shr 7)
  let a4 = 2097151'i64 and (load4(a, 10) shr 4)
  let a5 = 2097151'i64 and (load3(a, 13) shr 1)
  let a6 = 2097151'i64 and (load4(a, 15) shr 6)
  let a7 = 2097151'i64 and (load3(a, 18) shr 3)
  let a8 = 2097151'i64 and load3(a, 21)
  let a9 = 2097151'i64 and (load4(a, 23) shr 5)
  let a10 = 2097151'i64 and (load3(a, 26) shr 2)
  let a11 = load4(a, 28) shr 7

  let b0 = 2097151'i64 and load3(b, 0)
  let b1 = 2097151'i64 and (load4(b, 2) shr 5)
  let b2 = 2097151'i64 and (load3(b, 5) shr 2)
  let b3 = 2097151'i64 and (load4(b, 7) shr 7)
  let b4 = 2097151'i64 and (load4(b, 10) shr 4)
  let b5 = 2097151'i64 and (load3(b, 13) shr 1)
  let b6 = 2097151'i64 and (load4(b, 15) shr 6)
  let b7 = 2097151'i64 and (load3(b, 18) shr 3)
  let b8 = 2097151'i64 and load3(b, 21)
  let b9 = 2097151'i64 and (load4(b, 23) shr 5)
  let b10 = 2097151'i64 and (load3(b, 26) shr 2)
  let b11 = load4(b, 28) shr 7

  let c0 = 2097151'i64 and load3(c, 0)
  let c1 = 2097151'i64 and (load4(c, 2) shr 5)
  let c2 = 2097151'i64 and (load3(c, 5) shr 2)
  let c3 = 2097151'i64 and (load4(c, 7) shr 7)
  let c4 = 2097151'i64 and (load4(c, 10) shr 4)
  let c5 = 2097151'i64 and (load3(c, 13) shr 1)
  let c6 = 2097151'i64 and (load4(c, 15) shr 6)
  let c7 = 2097151'i64 and (load3(c, 18) shr 3)
  let c8 = 2097151'i64 and load3(c, 21)
  let c9 = 2097151'i64 and (load4(c, 23) shr 5)
  let c10 = 2097151'i64 and (load3(c, 26) shr 2)
  let c11 = load4(c, 28) shr 7

  var s0 = c0 + a0*b0
  var s1 = c1 + a0*b1 + a1*b0
  var s2 = c2 + a0*b2 + a1*b1 + a2*b0
  var s3 = c3 + a0*b3 + a1*b2 + a2*b1 + a3*b0
  var s4 = c4 + a0*b4 + a1*b3 + a2*b2 + a3*b1 + a4*b0
  var s5 = c5 + a0*b5 + a1*b4 + a2*b3 + a3*b2 + a4*b1 + a5*b0
  var s6 = c6 + a0*b6 + a1*b5 + a2*b4 + a3*b3 + a4*b2 + a5*b1 + a6*b0
  var s7 = c7 + a0*b7 + a1*b6 + a2*b5 + a3*b4 + a4*b3 + a5*b2 + a6*b1 + a7*b0
  var s8 = c8 + a0*b8 + a1*b7 + a2*b6 + a3*b5 + a4*b4 + a5*b3 + a6*b2 + a7*b1 + a8*b0
  var s9 = c9 + a0*b9 + a1*b8 + a2*b7 + a3*b6 + a4*b5 + a5*b4 + a6*b3 + a7*b2 + a8*b1 + a9*b0
  var s10 = c10 + a0*b10 + a1*b9 + a2*b8 + a3*b7 + a4*b6 + a5*b5 + a6*b4 + a7*b3 + a8*b2 + a9*b1 + a10*b0
  var s11 = c11 + a0*b11 + a1*b10 + a2*b9 + a3*b8 + a4*b7 + a5*b6 + a6*b5 + a7*b4 + a8*b3 + a9*b2 + a10*b1 + a11*b0
  var s12 = a1*b11 + a2*b10 + a3*b9 + a4*b8 + a5*b7 + a6*b6 + a7*b5 + a8*b4 + a9*b3 + a10*b2 + a11*b1
  var s13 = a2*b11 + a3*b10 + a4*b9 + a5*b8 + a6*b7 + a7*b6 + a8*b5 + a9*b4 + a10*b3 + a11*b2
  var s14 = a3*b11 + a4*b10 + a5*b9 + a6*b8 + a7*b7 + a8*b6 + a9*b5 + a10*b4 + a11*b3
  var s15 = a4*b11 + a5*b10 + a6*b9 + a7*b8 + a8*b7 + a9*b6 + a10*b5 + a11*b4
  var s16 = a5*b11 + a6*b10 + a7*b9 + a8*b8 + a9*b7 + a10*b6 + a11*b5
  var s17 = a6*b11 + a7*b10 + a8*b9 + a9*b8 + a10*b7 + a11*b6
  var s18 = a7*b11 + a8*b10 + a9*b9 + a10*b8 + a11*b7
  var s19 = a8*b11 + a9*b10 + a10*b9 + a11*b8
  var s20 = a9*b11 + a10*b10 + a11*b9
  var s21 = a10*b11 + a11*b10
  var s22 = a11*b11
  var s23 = 0'i64

  var carry: int64
  carry = (s0 + (1'i64 shl 20)) shr 21; s1 += carry; s0 -= carry shl 21
  carry = (s1 + (1'i64 shl 20)) shr 21; s2 += carry; s1 -= carry shl 21
  carry = (s2 + (1'i64 shl 20)) shr 21; s3 += carry; s2 -= carry shl 21
  carry = (s3 + (1'i64 shl 20)) shr 21; s4 += carry; s3 -= carry shl 21
  carry = (s4 + (1'i64 shl 20)) shr 21; s5 += carry; s4 -= carry shl 21
  carry = (s5 + (1'i64 shl 20)) shr 21; s6 += carry; s5 -= carry shl 21
  carry = (s6 + (1'i64 shl 20)) shr 21; s7 += carry; s6 -= carry shl 21
  carry = (s7 + (1'i64 shl 20)) shr 21; s8 += carry; s7 -= carry shl 21
  carry = (s8 + (1'i64 shl 20)) shr 21; s9 += carry; s8 -= carry shl 21
  carry = (s9 + (1'i64 shl 20)) shr 21; s10 += carry; s9 -= carry shl 21
  carry = (s10 + (1'i64 shl 20)) shr 21; s11 += carry; s10 -= carry shl 21
  carry = (s11 + (1'i64 shl 20)) shr 21; s12 += carry; s11 -= carry shl 21
  carry = (s12 + (1'i64 shl 20)) shr 21; s13 += carry; s12 -= carry shl 21
  carry = (s13 + (1'i64 shl 20)) shr 21; s14 += carry; s13 -= carry shl 21
  carry = (s14 + (1'i64 shl 20)) shr 21; s15 += carry; s14 -= carry shl 21
  carry = (s15 + (1'i64 shl 20)) shr 21; s16 += carry; s15 -= carry shl 21
  carry = (s16 + (1'i64 shl 20)) shr 21; s17 += carry; s16 -= carry shl 21
  carry = (s17 + (1'i64 shl 20)) shr 21; s18 += carry; s17 -= carry shl 21
  carry = (s18 + (1'i64 shl 20)) shr 21; s19 += carry; s18 -= carry shl 21
  carry = (s19 + (1'i64 shl 20)) shr 21; s20 += carry; s19 -= carry shl 21
  carry = (s20 + (1'i64 shl 20)) shr 21; s21 += carry; s20 -= carry shl 21
  carry = (s21 + (1'i64 shl 20)) shr 21; s22 += carry; s21 -= carry shl 21
  carry = (s22 + (1'i64 shl 20)) shr 21; s23 += carry; s22 -= carry shl 21

  s11 += s23 * 666643; s12 += s23 * 470296; s13 += s23 * 654183; s14 -= s23 * 997805; s15 += s23 * 136657; s16 -= s23 * 683901; s23 = 0
  s10 += s22 * 666643; s11 += s22 * 470296; s12 += s22 * 654183; s13 -= s22 * 997805; s14 += s22 * 136657; s15 -= s22 * 683901; s22 = 0
  s9  += s21 * 666643; s10 += s21 * 470296; s11 += s21 * 654183; s12 -= s21 * 997805; s13 += s21 * 136657; s14 -= s21 * 683901; s21 = 0
  s8  += s20 * 666643; s9  += s20 * 470296; s10 += s20 * 654183; s11 -= s20 * 997805; s12 += s20 * 136657; s13 -= s20 * 683901; s20 = 0
  s7  += s19 * 666643; s8  += s19 * 470296; s9  += s19 * 654183; s10 -= s19 * 997805; s11 += s19 * 136657; s12 -= s19 * 683901; s19 = 0
  s6  += s18 * 666643; s7  += s18 * 470296; s8  += s18 * 654183; s9  -= s18 * 997805; s10 += s18 * 136657; s11 -= s18 * 683901; s18 = 0

  carry = (s6 + (1'i64 shl 20)) shr 21; s7 += carry; s6 -= carry shl 21
  carry = (s7 + (1'i64 shl 20)) shr 21; s8 += carry; s7 -= carry shl 21
  carry = (s8 + (1'i64 shl 20)) shr 21; s9 += carry; s8 -= carry shl 21
  carry = (s9 + (1'i64 shl 20)) shr 21; s10 += carry; s9 -= carry shl 21
  carry = (s10 + (1'i64 shl 20)) shr 21; s11 += carry; s10 -= carry shl 21
  carry = (s11 + (1'i64 shl 20)) shr 21; s12 += carry; s11 -= carry shl 21
  carry = (s12 + (1'i64 shl 20)) shr 21; s13 += carry; s12 -= carry shl 21
  carry = (s13 + (1'i64 shl 20)) shr 21; s14 += carry; s13 -= carry shl 21
  carry = (s14 + (1'i64 shl 20)) shr 21; s15 += carry; s14 -= carry shl 21
  carry = (s15 + (1'i64 shl 20)) shr 21; s16 += carry; s15 -= carry shl 21
  carry = (s16 + (1'i64 shl 20)) shr 21; s17 += carry; s16 -= carry shl 21

  s5 += s17 * 666643; s6 += s17 * 470296; s7 += s17 * 654183; s8 -= s17 * 997805; s9 += s17 * 136657; s10 -= s17 * 683901; s17 = 0
  s4 += s16 * 666643; s5 += s16 * 470296; s6 += s16 * 654183; s7 -= s16 * 997805; s8 += s16 * 136657; s9 -= s16 * 683901; s16 = 0
  s3 += s15 * 666643; s4 += s15 * 470296; s5 += s15 * 654183; s6 -= s15 * 997805; s7 += s15 * 136657; s8 -= s15 * 683901; s15 = 0
  s2 += s14 * 666643; s3 += s14 * 470296; s4 += s14 * 654183; s5 -= s14 * 997805; s6 += s14 * 136657; s7 -= s14 * 683901; s14 = 0
  s1 += s13 * 666643; s2 += s13 * 470296; s3 += s13 * 654183; s4 -= s13 * 997805; s5 += s13 * 136657; s6 -= s13 * 683901; s13 = 0
  s0 += s12 * 666643; s1 += s12 * 470296; s2 += s12 * 654183; s3 -= s12 * 997805; s4 += s12 * 136657; s5 -= s12 * 683901; s12 = 0

  carry = (s0 + (1'i64 shl 20)) shr 21; s1 += carry; s0 -= carry shl 21
  carry = (s1 + (1'i64 shl 20)) shr 21; s2 += carry; s1 -= carry shl 21
  carry = (s2 + (1'i64 shl 20)) shr 21; s3 += carry; s2 -= carry shl 21
  carry = (s3 + (1'i64 shl 20)) shr 21; s4 += carry; s3 -= carry shl 21
  carry = (s4 + (1'i64 shl 20)) shr 21; s5 += carry; s4 -= carry shl 21
  carry = (s5 + (1'i64 shl 20)) shr 21; s6 += carry; s5 -= carry shl 21
  carry = (s6 + (1'i64 shl 20)) shr 21; s7 += carry; s6 -= carry shl 21
  carry = (s7 + (1'i64 shl 20)) shr 21; s8 += carry; s7 -= carry shl 21
  carry = (s8 + (1'i64 shl 20)) shr 21; s9 += carry; s8 -= carry shl 21
  carry = (s9 + (1'i64 shl 20)) shr 21; s10 += carry; s9 -= carry shl 21
  carry = (s10 + (1'i64 shl 20)) shr 21; s11 += carry; s10 -= carry shl 21
  carry = (s11 + (1'i64 shl 20)) shr 21; s12 += carry; s11 -= carry shl 21

  s0 += s12 * 666643; s1 += s12 * 470296; s2 += s12 * 654183; s3 -= s12 * 997805; s4 += s12 * 136657; s5 -= s12 * 683901; s12 = 0

  carry = s0 shr 21; s1 += carry; s0 -= carry shl 21
  carry = s1 shr 21; s2 += carry; s1 -= carry shl 21
  carry = s2 shr 21; s3 += carry; s2 -= carry shl 21
  carry = s3 shr 21; s4 += carry; s3 -= carry shl 21
  carry = s4 shr 21; s5 += carry; s4 -= carry shl 21
  carry = s5 shr 21; s6 += carry; s5 -= carry shl 21
  carry = s6 shr 21; s7 += carry; s6 -= carry shl 21
  carry = s7 shr 21; s8 += carry; s7 -= carry shl 21
  carry = s8 shr 21; s9 += carry; s8 -= carry shl 21
  carry = s9 shr 21; s10 += carry; s9 -= carry shl 21
  carry = s10 shr 21; s11 += carry; s10 -= carry shl 21
  carry = s11 shr 21; s12 += carry; s11 -= carry shl 21

  s0 += s12 * 666643; s1 += s12 * 470296; s2 += s12 * 654183; s3 -= s12 * 997805; s4 += s12 * 136657; s5 -= s12 * 683901
  carry = s0 shr 21; s1 += carry; s0 -= carry shl 21
  carry = s1 shr 21; s2 += carry; s1 -= carry shl 21
  carry = s2 shr 21; s3 += carry; s2 -= carry shl 21
  carry = s3 shr 21; s4 += carry; s3 -= carry shl 21
  carry = s4 shr 21; s5 += carry; s4 -= carry shl 21
  carry = s5 shr 21; s6 += carry; s5 -= carry shl 21
  carry = s6 shr 21; s7 += carry; s6 -= carry shl 21
  carry = s7 shr 21; s8 += carry; s7 -= carry shl 21
  carry = s8 shr 21; s9 += carry; s8 -= carry shl 21
  carry = s9 shr 21; s10 += carry; s9 -= carry shl 21
  carry = s10 shr 21; s11 += carry; s10 -= carry shl 21

  s[0]  = uint8(s0 and 0xff); s[1]  = uint8((s0 shr 8) and 0xff); s[2]  = uint8(((s0 shr 16) or (s1 shl 5)) and 0xff)
  s[3]  = uint8((s1 shr 3) and 0xff); s[4]  = uint8((s1 shr 11) and 0xff); s[5]  = uint8(((s1 shr 19) or (s2 shl 2)) and 0xff)
  s[6]  = uint8((s2 shr 6) and 0xff); s[7]  = uint8(((s2 shr 14) or (s3 shl 7)) and 0xff)
  s[8]  = uint8((s3 shr 1) and 0xff); s[9]  = uint8((s3 shr 9) and 0xff); s[10] = uint8(((s3 shr 17) or (s4 shl 4)) and 0xff)
  s[11] = uint8((s4 shr 4) and 0xff); s[12] = uint8((s4 shr 12) and 0xff); s[13] = uint8(((s4 shr 20) or (s5 shl 1)) and 0xff)
  s[14] = uint8((s5 shr 7) and 0xff); s[15] = uint8(((s5 shr 15) or (s6 shl 6)) and 0xff)
  s[16] = uint8((s6 shr 2) and 0xff); s[17] = uint8((s6 shr 10) and 0xff); s[18] = uint8(((s6 shr 18) or (s7 shl 3)) and 0xff)
  s[19] = uint8((s7 shr 5) and 0xff); s[20] = uint8((s7 shr 13) and 0xff)
  s[21] = uint8(s8 and 0xff); s[22] = uint8((s8 shr 8) and 0xff); s[23] = uint8(((s8 shr 16) or (s9 shl 5)) and 0xff)
  s[24] = uint8((s9 shr 3) and 0xff); s[25] = uint8((s9 shr 11) and 0xff); s[26] = uint8(((s9 shr 19) or (s10 shl 2)) and 0xff)
  s[27] = uint8((s10 shr 6) and 0xff); s[28] = uint8(((s10 shr 14) or (s11 shl 7)) and 0xff)
  s[29] = uint8((s11 shr 1) and 0xff); s[30] = uint8((s11 shr 9) and 0xff); s[31] = uint8((s11 shr 17) and 0xff)
