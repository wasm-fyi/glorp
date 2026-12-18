{.push checks: off.}

# Field arithmetic modulo p = 2^255 - 19 using ref10 10-limb signed radix-2^25.5 representation.

type
  Fe* = array[10, int32]

proc fe0*(h: var Fe) {.inline.} =
  for i in 0 ..< 10: h[i] = 0

proc fe1*(h: var Fe) {.inline.} =
  h[0] = 1
  for i in 1 ..< 10: h[i] = 0

proc feCopy*(h: var Fe, f: Fe) {.inline.} =
  for i in 0 ..< 10: h[i] = f[i]

proc feAdd*(h: var Fe, f, g: Fe) {.inline.} =
  for i in 0 ..< 10: h[i] = f[i] + g[i]

proc feSub*(h: var Fe, f, g: Fe) {.inline.} =
  for i in 0 ..< 10: h[i] = f[i] - g[i]

proc feNeg*(h: var Fe, f: Fe) {.inline.} =
  for i in 0 ..< 10: h[i] = -f[i]

proc feCmov*(f: var Fe, g: Fe, b: uint32) {.inline.} =
  let mask = -int32(b)
  for i in 0 ..< 10:
    let x = (f[i] xor g[i]) and mask
    f[i] = f[i] xor x

proc load3(p: openArray[uint8], off: int): int64 {.inline.} =
  int64(p[off]) or (int64(p[off + 1]) shl 8) or (int64(p[off + 2]) shl 16)

proc load4(p: openArray[uint8], off: int): int64 {.inline.} =
  int64(p[off]) or (int64(p[off + 1]) shl 8) or
  (int64(p[off + 2]) shl 16) or (int64(p[off + 3]) shl 24)

proc ashr64(x: int64, s: int): int64 {.inline.} =
  `shr`(x, s)

proc feFromBytes*(h: var Fe, s: openArray[uint8]) =
  var h0 = load4(s, 0)
  var h1 = load3(s, 4) shl 6
  var h2 = load3(s, 7) shl 5
  var h3 = load3(s, 10) shl 3
  var h4 = load3(s, 13) shl 2
  var h5 = load4(s, 16)
  var h6 = load3(s, 20) shl 7
  var h7 = load3(s, 23) shl 5
  var h8 = load3(s, 26) shl 4
  var h9 = (load3(s, 29) and 8388607'i64) shl 2

  var carry0, carry1, carry2, carry3, carry4, carry5, carry6, carry7, carry8, carry9: int64
  carry9 = (h9 + (1'i64 shl 24)) shr 25; h0 += carry9 * 19; h9 -= carry9 shl 25
  carry1 = (h1 + (1'i64 shl 24)) shr 25; h2 += carry1; h1 -= carry1 shl 25
  carry3 = (h3 + (1'i64 shl 24)) shr 25; h4 += carry3; h3 -= carry3 shl 25
  carry5 = (h5 + (1'i64 shl 24)) shr 25; h6 += carry5; h5 -= carry5 shl 25
  carry7 = (h7 + (1'i64 shl 24)) shr 25; h8 += carry7; h7 -= carry7 shl 25

  carry0 = (h0 + (1'i64 shl 25)) shr 26; h1 += carry0; h0 -= carry0 shl 26
  carry2 = (h2 + (1'i64 shl 25)) shr 26; h3 += carry2; h2 -= carry2 shl 26
  carry4 = (h4 + (1'i64 shl 25)) shr 26; h5 += carry4; h4 -= carry4 shl 26
  carry6 = (h6 + (1'i64 shl 25)) shr 26; h7 += carry6; h6 -= carry6 shl 26
  carry8 = (h8 + (1'i64 shl 25)) shr 26; h9 += carry8; h8 -= carry8 shl 26

  h[0] = int32(h0); h[1] = int32(h1); h[2] = int32(h2); h[3] = int32(h3); h[4] = int32(h4)
  h[5] = int32(h5); h[6] = int32(h6); h[7] = int32(h7); h[8] = int32(h8); h[9] = int32(h9)

proc feToBytes*(s: var array[32, uint8], h: Fe) =
  var h0 = h[0]; var h1 = h[1]; var h2 = h[2]; var h3 = h[3]; var h4 = h[4]
  var h5 = h[5]; var h6 = h[6]; var h7 = h[7]; var h8 = h[8]; var h9 = h[9]

  var q = (19 * h9 + (1'i32 shl 24)) shr 25
  q = (h0 + q) shr 26
  q = (h1 + q) shr 25
  q = (h2 + q) shr 26
  q = (h3 + q) shr 25
  q = (h4 + q) shr 26
  q = (h5 + q) shr 25
  q = (h6 + q) shr 26
  q = (h7 + q) shr 25
  q = (h8 + q) shr 26
  q = (h9 + q) shr 25

  h0 += 19 * q
  var c = h0 shr 26; h1 += c; h0 -= c shl 26
  c = h1 shr 25; h2 += c; h1 -= c shl 25
  c = h2 shr 26; h3 += c; h2 -= c shl 26
  c = h3 shr 25; h4 += c; h3 -= c shl 25
  c = h4 shr 26; h5 += c; h4 -= c shl 26
  c = h5 shr 25; h6 += c; h5 -= c shl 25
  c = h6 shr 26; h7 += c; h6 -= c shl 26
  c = h7 shr 25; h8 += c; h7 -= c shl 25
  c = h8 shr 26; h9 += c; h8 -= c shl 26
  c = h9 shr 25; h9 -= c shl 25

  s[0]  = uint8(h0 and 0xff)
  s[1]  = uint8((h0 shr 8) and 0xff)
  s[2]  = uint8((h0 shr 16) and 0xff)
  s[3]  = uint8(((h0 shr 24) or (h1 shl 2)) and 0xff)
  s[4]  = uint8((h1 shr 6) and 0xff)
  s[5]  = uint8((h1 shr 14) and 0xff)
  s[6]  = uint8(((h1 shr 22) or (h2 shl 3)) and 0xff)
  s[7]  = uint8((h2 shr 5) and 0xff)
  s[8]  = uint8((h2 shr 13) and 0xff)
  s[9]  = uint8(((h2 shr 21) or (h3 shl 5)) and 0xff)
  s[10] = uint8((h3 shr 3) and 0xff)
  s[11] = uint8((h3 shr 11) and 0xff)
  s[12] = uint8(((h3 shr 19) or (h4 shl 6)) and 0xff)
  s[13] = uint8((h4 shr 2) and 0xff)
  s[14] = uint8((h4 shr 10) and 0xff)
  s[15] = uint8((h4 shr 18) and 0xff)
  s[16] = uint8(h5 and 0xff)
  s[17] = uint8((h5 shr 8) and 0xff)
  s[18] = uint8((h5 shr 16) and 0xff)
  s[19] = uint8(((h5 shr 24) or (h6 shl 1)) and 0xff)
  s[20] = uint8((h6 shr 7) and 0xff)
  s[21] = uint8((h6 shr 15) and 0xff)
  s[22] = uint8(((h6 shr 23) or (h7 shl 3)) and 0xff)
  s[23] = uint8((h7 shr 5) and 0xff)
  s[24] = uint8((h7 shr 13) and 0xff)
  s[25] = uint8(((h7 shr 21) or (h8 shl 4)) and 0xff)
  s[26] = uint8((h8 shr 4) and 0xff)
  s[27] = uint8((h8 shr 12) and 0xff)
  s[28] = uint8(((h8 shr 20) or (h9 shl 6)) and 0xff)
  s[29] = uint8((h9 shr 2) and 0xff)
  s[30] = uint8((h9 shr 10) and 0xff)
  s[31] = uint8((h9 shr 18) and 0xff)

proc feIsNegative*(f: Fe): int {.inline.} =
  var s: array[32, uint8]
  feToBytes(s, f)
  int(s[0] and 1'u8)

proc feIsNonZero*(f: Fe): int {.inline.} =
  var s: array[32, uint8]
  feToBytes(s, f)
  var d: uint8 = 0
  for i in 0 ..< 32:
    d = d or s[i]
  if d != 0: 1 else: 0

proc feMul*(h: var Fe, f, g: Fe) =
  let f0 = int64(f[0]); let f1 = int64(f[1]); let f2 = int64(f[2]); let f3 = int64(f[3]); let f4 = int64(f[4])
  let f5 = int64(f[5]); let f6 = int64(f[6]); let f7 = int64(f[7]); let f8 = int64(f[8]); let f9 = int64(f[9])
  let g0 = int64(g[0]); let g1 = int64(g[1]); let g2 = int64(g[2]); let g3 = int64(g[3]); let g4 = int64(g[4])
  let g5 = int64(g[5]); let g6 = int64(g[6]); let g7 = int64(g[7]); let g8 = int64(g[8]); let g9 = int64(g[9])

  let f1_2 = 2 * f1; let f3_2 = 2 * f3; let f5_2 = 2 * f5; let f7_2 = 2 * f7; let f9_2 = 2 * f9
  let g1_19 = 19 * g1; let g2_19 = 19 * g2; let g3_19 = 19 * g3; let g4_19 = 19 * g4
  let g5_19 = 19 * g5; let g6_19 = 19 * g6; let g7_19 = 19 * g7; let g8_19 = 19 * g8; let g9_19 = 19 * g9

  var h0 = f0*g0 + f1_2*g9_19 + f2*g8_19 + f3_2*g7_19 + f4*g6_19 + f5_2*g5_19 + f6*g4_19 + f7_2*g3_19 + f8*g2_19 + f9_2*g1_19
  var h1 = f0*g1 + f1*g0 + f2*g9_19 + f3*g8_19 + f4*g7_19 + f5*g6_19 + f6*g5_19 + f7*g4_19 + f8*g3_19 + f9*g2_19
  var h2 = f0*g2 + f1_2*g1 + f2*g0 + f3_2*g9_19 + f4*g8_19 + f5_2*g7_19 + f6*g6_19 + f7_2*g5_19 + f8*g4_19 + f9_2*g3_19
  var h3 = f0*g3 + f1*g2 + f2*g1 + f3*g0 + f4*g9_19 + f5*g8_19 + f6*g7_19 + f7*g6_19 + f8*g5_19 + f9*g4_19
  var h4 = f0*g4 + f1_2*g3 + f2*g2 + f3_2*g1 + f4*g0 + f5_2*g9_19 + f6*g8_19 + f7_2*g7_19 + f8*g6_19 + f9_2*g5_19
  var h5 = f0*g5 + f1*g4 + f2*g3 + f3*g2 + f4*g1 + f5*g0 + f6*g9_19 + f7*g8_19 + f8*g7_19 + f9*g6_19
  var h6 = f0*g6 + f1_2*g5 + f2*g4 + f3_2*g3 + f4*g2 + f5_2*g1 + f6*g0 + f7_2*g9_19 + f8*g8_19 + f9_2*g7_19
  var h7 = f0*g7 + f1*g6 + f2*g5 + f3*g4 + f4*g3 + f5*g2 + f6*g1 + f7*g0 + f8*g9_19 + f9*g8_19
  var h8 = f0*g8 + f1_2*g7 + f2*g6 + f3_2*g5 + f4*g4 + f5_2*g3 + f6*g2 + f7_2*g1 + f8*g0 + f9_2*g9_19
  var h9 = f0*g9 + f1*g8 + f2*g7 + f3*g6 + f4*g5 + f5*g4 + f6*g3 + f7*g2 + f8*g1 + f9*g0

  var c0, c1, c2, c3, c4, c5, c6, c7, c8, c9: int64
  c0 = ashr64(h0 + (1'i64 shl 25), 26); h1 += c0; h0 -= c0 shl 26
  c4 = ashr64(h4 + (1'i64 shl 25), 26); h5 += c4; h4 -= c4 shl 26
  c1 = ashr64(h1 + (1'i64 shl 24), 25); h2 += c1; h1 -= c1 shl 25
  c5 = ashr64(h5 + (1'i64 shl 24), 25); h6 += c5; h5 -= c5 shl 25
  c2 = ashr64(h2 + (1'i64 shl 25), 26); h3 += c2; h2 -= c2 shl 26
  c6 = ashr64(h6 + (1'i64 shl 25), 26); h7 += c6; h6 -= c6 shl 26
  c3 = ashr64(h3 + (1'i64 shl 24), 25); h4 += c3; h3 -= c3 shl 25
  c7 = ashr64(h7 + (1'i64 shl 24), 25); h8 += c7; h7 -= c7 shl 25
  c4 = ashr64(h4 + (1'i64 shl 25), 26); h5 += c4; h4 -= c4 shl 26
  c8 = ashr64(h8 + (1'i64 shl 25), 26); h9 += c8; h8 -= c8 shl 26
  c9 = ashr64(h9 + (1'i64 shl 24), 25); h0 += c9 * 19; h9 -= c9 shl 25
  c0 = ashr64(h0 + (1'i64 shl 25), 26); h1 += c0; h0 -= c0 shl 26

  h[0] = int32(h0); h[1] = int32(h1); h[2] = int32(h2); h[3] = int32(h3); h[4] = int32(h4)
  h[5] = int32(h5); h[6] = int32(h6); h[7] = int32(h7); h[8] = int32(h8); h[9] = int32(h9)

proc feSqCore(h: var Fe, f: Fe, doubleOut: bool) =
  let f0 = int64(f[0]); let f1 = int64(f[1]); let f2 = int64(f[2]); let f3 = int64(f[3]); let f4 = int64(f[4])
  let f5 = int64(f[5]); let f6 = int64(f[6]); let f7 = int64(f[7]); let f8 = int64(f[8]); let f9 = int64(f[9])

  let f0_2 = 2 * f0; let f1_2 = 2 * f1; let f2_2 = 2 * f2; let f3_2 = 2 * f3; let f4_2 = 2 * f4
  let f5_2 = 2 * f5; let f6_2 = 2 * f6; let f7_2 = 2 * f7
  let f5_38 = 38 * f5; let f6_19 = 19 * f6; let f7_38 = 38 * f7; let f8_19 = 19 * f8; let f9_38 = 38 * f9

  var h0 = f0*f0 + f1_2*f9_38 + f2_2*f8_19 + f3_2*f7_38 + f4_2*f6_19 + f5*f5_38
  var h1 = f0_2*f1 + f2*f9_38 + f3_2*f8_19 + f4*f7_38 + f5_2*f6_19
  var h2 = f0_2*f2 + f1_2*f1 + f3_2*f9_38 + f4_2*f8_19 + f5_2*f7_38 + f6*f6_19
  var h3 = f0_2*f3 + f1_2*f2 + f4*f9_38 + f5_2*f8_19 + f6*f7_38
  var h4 = f0_2*f4 + f1_2*f3_2 + f2*f2 + f5_2*f9_38 + f6_2*f8_19 + f7*f7_38
  var h5 = f0_2*f5 + f1_2*f4 + f2_2*f3 + f6*f9_38 + f7_2*f8_19
  var h6 = f0_2*f6 + f1_2*f5_2 + f2_2*f4 + f3_2*f3 + f7_2*f9_38 + f8*f8_19
  var h7 = f0_2*f7 + f1_2*f6 + f2_2*f5 + f3_2*f4 + f8*f9_38
  var h8 = f0_2*f8 + f1_2*f7_2 + f2_2*f6 + f3_2*f5_2 + f4*f4 + f9*f9_38
  var h9 = f0_2*f9 + f1_2*f8 + f2_2*f7 + f3_2*f6 + f4_2*f5

  if doubleOut:
    h0 += h0; h1 += h1; h2 += h2; h3 += h3; h4 += h4
    h5 += h5; h6 += h6; h7 += h7; h8 += h8; h9 += h9

  var c0, c1, c2, c3, c4, c5, c6, c7, c8, c9: int64
  c0 = ashr64(h0 + (1'i64 shl 25), 26); h1 += c0; h0 -= c0 shl 26
  c4 = ashr64(h4 + (1'i64 shl 25), 26); h5 += c4; h4 -= c4 shl 26
  c1 = ashr64(h1 + (1'i64 shl 24), 25); h2 += c1; h1 -= c1 shl 25
  c5 = ashr64(h5 + (1'i64 shl 24), 25); h6 += c5; h5 -= c5 shl 25
  c2 = ashr64(h2 + (1'i64 shl 25), 26); h3 += c2; h2 -= c2 shl 26
  c6 = ashr64(h6 + (1'i64 shl 25), 26); h7 += c6; h6 -= c6 shl 26
  c3 = ashr64(h3 + (1'i64 shl 24), 25); h4 += c3; h3 -= c3 shl 25
  c7 = ashr64(h7 + (1'i64 shl 24), 25); h8 += c7; h7 -= c7 shl 25
  c4 = ashr64(h4 + (1'i64 shl 25), 26); h5 += c4; h4 -= c4 shl 26
  c8 = ashr64(h8 + (1'i64 shl 25), 26); h9 += c8; h8 -= c8 shl 26
  c9 = ashr64(h9 + (1'i64 shl 24), 25); h0 += c9 * 19; h9 -= c9 shl 25
  c0 = ashr64(h0 + (1'i64 shl 25), 26); h1 += c0; h0 -= c0 shl 26

  h[0] = int32(h0); h[1] = int32(h1); h[2] = int32(h2); h[3] = int32(h3); h[4] = int32(h4)
  h[5] = int32(h5); h[6] = int32(h6); h[7] = int32(h7); h[8] = int32(h8); h[9] = int32(h9)

proc feSq*(h: var Fe, f: Fe) {.inline.} =
  feSqCore(h, f, false)

proc feSq2*(h: var Fe, f: Fe) {.inline.} =
  feSqCore(h, f, true)

proc fePow22523*(outFe: var Fe, z: Fe) =
  var t0, t1, t2: Fe
  feSq(t0, z)
  feSq(t1, t0); feSq(t1, t1)
  feMul(t1, z, t1)
  feMul(t0, t0, t1)
  feSq(t0, t0)
  feMul(t0, t1, t0)
  feSq(t1, t0)
  for _ in 1 ..< 5: feSq(t1, t1)
  feMul(t0, t1, t0)
  feSq(t1, t0)
  for _ in 1 ..< 10: feSq(t1, t1)
  feMul(t1, t1, t0)
  feSq(t2, t1)
  for _ in 1 ..< 20: feSq(t2, t2)
  feMul(t1, t2, t1)
  feSq(t1, t1)
  for _ in 1 ..< 10: feSq(t1, t1)
  feMul(t0, t1, t0)
  feSq(t1, t0)
  for _ in 1 ..< 50: feSq(t1, t1)
  feMul(t1, t1, t0)
  feSq(t2, t1)
  for _ in 1 ..< 100: feSq(t2, t2)
  feMul(t1, t2, t1)
  feSq(t1, t1)
  for _ in 1 ..< 50: feSq(t1, t1)
  feMul(t0, t1, t0)
  feSq(t0, t0); feSq(t0, t0)
  feMul(outFe, t0, z)

proc feInvert*(outFe: var Fe, z: Fe) =
  var t0, t1, t2, t3: Fe
  feSq(t0, z)
  feSq(t1, t0); feSq(t1, t1)
  feMul(t1, z, t1)
  feMul(t0, t0, t1)
  feSq(t2, t0)
  feMul(t1, t1, t2)
  feSq(t2, t1)
  for _ in 1 ..< 5: feSq(t2, t2)
  feMul(t1, t2, t1)
  feSq(t2, t1)
  for _ in 1 ..< 10: feSq(t2, t2)
  feMul(t2, t2, t1)
  feSq(t3, t2)
  for _ in 1 ..< 20: feSq(t3, t3)
  feMul(t2, t3, t2)
  feSq(t2, t2)
  for _ in 1 ..< 10: feSq(t2, t2)
  feMul(t1, t2, t1)
  feSq(t2, t1)
  for _ in 1 ..< 50: feSq(t2, t2)
  feMul(t2, t2, t1)
  feSq(t3, t2)
  for _ in 1 ..< 100: feSq(t3, t3)
  feMul(t2, t3, t2)
  feSq(t2, t2)
  for _ in 1 ..< 50: feSq(t2, t2)
  feMul(t1, t2, t1)
  for _ in 0 ..< 5: feSq(t1, t1)
  feMul(outFe, t1, t0)
